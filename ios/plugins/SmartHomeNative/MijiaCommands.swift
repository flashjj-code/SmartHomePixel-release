import Foundation

@MainActor protocol MijiaPropertyTransport: MijiaAPI {
    func submit(_ delivery: MijiaDelivery, session: MijiaSession) async throws -> JSON
}
#if !os(iOS) || targetEnvironment(simulator)
@MainActor protocol MijiaSyntheticTransport: MijiaPropertyTransport {}
// Optional independent oracle in isolated tests only. Never mapped to a MIoT property.
@MainActor protocol MijiaSyntheticSwitchObservation: MijiaSyntheticTransport {
    func observePower() async -> Bool?
}
#endif

struct MijiaCommandTarget: Equatable {
    let identity: MijiaIdentity
    let spec: String
    let room: String?
    let source: String?
    let grant: UUID
    let epoch: UUID
    var lane: String { identity.parent ?? identity.did }
    // A split record is not an alias for every key on its parent. Without
    // a proven mapping use only the authoritative parent for duplicate controls.
    var splitReadOnly: Bool {
        Self.splitReadOnly(did:identity.did, model:identity.model, parentModel:identity.parentModel)
    }
    // Negative evidence only. Never interpret a suffix as an address, parent
    // or channel number. The wire target is always the unmodified child DID.
    static func canAddress(_ did: String) -> Bool {
        !did.isEmpty && did != "0" && did.range(of: "[.]s[0-9]+$", options: .regularExpression) == nil
    }
    static func splitReadOnly(did: String, model: String, parentModel: String?) -> Bool {
        guard canAddress(did) else { return true }
        return parentModel != nil && (parentModel == model || model == "zimi.switch.dhkg05" ||
            model == "xiaomi.controller.86v1")
    }
    func permits(_ property: MijiaProperty, _ value: Double) -> Bool {
        !splitReadOnly && identity.model == property.model && property.specs.contains(spec) &&
            MijiaDevicePolicy.permits(model:identity.model,key:property.key) &&
            property.allowsControl(value) && property.permitsDeviceWrite(value)
    }
}

// A write can only be minted by the scheduler. Neither arbitrary paths nor arbitrary
// dictionaries are accepted from controls. A consumed capability cannot be reused.
@MainActor final class MijiaDelivery {
    private let target: MijiaCommandTarget
    private let property: MijiaProperty
    private let value: Double
    private var validate: ((MijiaSession) -> Bool)?
    fileprivate init(_ target: MijiaCommandTarget, _ property: MijiaProperty, _ value: Double,
                     validate: @escaping (MijiaSession) -> Bool) {
        self.target = target
        self.property = property
        self.value = value
        self.validate = validate
    }
    var isAction: Bool { property.isAction }
    func consume(_ session: MijiaSession) throws -> JSON {
        guard target.permits(property,value) else { throw MijiaFailure.unsafe }
        return try encode(session)
    }
    #if !os(iOS)
    // Test the real consume() gate independently of UI and scheduler eligibility.
    static func adversarial(_ target: MijiaCommandTarget, property: MijiaProperty, value: Double) -> MijiaDelivery {
        MijiaDelivery(target,property,value) { _ in true }
    }
    #endif
    #if !os(iOS) || targetEnvironment(simulator)
    func consumeSynthetic(_ session: MijiaSession) throws -> JSON { try encode(session) }
    #endif
    private func encode(_ session: MijiaSession) throws -> JSON {
        let check = validate
        validate = nil
        guard MijiaCommandTarget.canAddress(target.identity.did),
              !Task.isCancelled, session["userId"] == target.identity.account,
              property.model == target.identity.model, property.specs.contains(target.spec),
              check?(session) == true else { throw MijiaFailure.unsafe }
        if property.isAction {
            guard property.canSendWithoutParameters, value == 0 else { throw MijiaFailure.unsafe }
            let item: JSON = ["did":target.identity.did, "siid":property.service, "aiid":property.field]
            return ["params":item]
        }
        let item: JSON = ["did":target.identity.did, "siid":property.service,
                          "piid":property.field, "value":try property.wireValue(value)]
        return ["params":[item]]
    }
}

// Persist only the facts needed to ask about an uncertain result. No callable
// object, transport body, account data, ticket or retry is serialized.
struct MijiaPending: Codable, Equatable {
    var id = UUID()
    let spec: String
    let line: Int
    let value: Double
    let previous: Double?
    var temperature: Double?
    var temperatureOnly = false
    var closeFailed = false
    // The earlier unresolved operation cannot be discarded if a protective stop fails.
    var interrupted: [MijiaPending]?
}

struct MijiaPrompt: Identifiable, Equatable {
    let id = UUID()
    let target: MijiaCommandTarget
    let property: MijiaProperty
    let value: Double
    let risk: MijiaRisk
    let mode: Double?
    let original: Double?
}

@MainActor final class MijiaCommands: MijiaReviewOperations {
    private weak var owner: MijiaControl?
    private let transport: MijiaPropertyTransport?
    private let vault: MijiaVault
    private let clock = ContinuousClock()
    private var synthetic: Bool {
        #if !os(iOS) || targetEnvironment(simulator)
        return transport is MijiaSyntheticTransport
        #else
        return false
        #endif
    }
    struct Reading {
        let value: Double
        let when: ContinuousClock.Instant
    }
    struct Draft {
        let id = UUID()
        let line: Int
        let value: Double
        let mode: Double?
        let original: Double?
        let risk: MijiaRisk
    }
    @MainActor final class Device {
        let target: MijiaCommandTarget
        let fields: [MijiaProperty]
        let controls: [MijiaProperty]
        let names: MijiaFeatureNames
        var readings = [Int:Reading]()
        // Optimistic paint and manual answers must not serve as measurements.
        var display = [Int:Double]()
        var quietUntil = [Int:ContinuousClock.Instant]()
        var following: MijiaPrompt?

        var denied = Set<Int>()
        var offline = false
        var blocked = false
        var revision = 0
        var draft: Draft?
        var draftTask: Task<Void,Never>?
        var pending: MijiaPending?
        var unknown = false
        var slow = false
        var sent: UUID?
        var superseded: UUID?
        var settledClose = false
        var failure = false
        var checking = false
        var polling = false
        var readDue = [Int:ContinuousClock.Instant]()
        var invalid = [Int:Int]()
        var slowReads = [Int:Int]()
        var recovery = [Int:Int]()
        var timeoutCount = [Int:Int]()
        var split = Set<Int>()
        var lastStatus: Int?
        var statusRevision = 0
        var observedOn = false
        var confirmedOffFailure = false
        var critical = Set<Int>()
        init(_ target: MijiaCommandTarget) {
            self.target = target
            fields = MijiaCatalog.fields(model: target.identity.model, spec: target.spec)
            controls = fields + MijiaCatalog.additional(model:target.identity.model, spec:target.spec)
            names = MijiaCatalog.names(controls)
        }
        func field(_ line: Int) -> MijiaProperty? { controls.first { $0.line == line } }
        func name(_ p: MijiaProperty) -> String? { names[p.key] }
        func value(_ p: MijiaProperty) -> Double? {
            if draft?.line == p.line { return draft?.value }
            if let m = pending, m.line == p.line && !unknown && p.readable { return m.value }
            return display[p.line] ?? readings[p.line]?.value
        }
        var unresolved: MijiaProperty? {
            guard let pending else { return nil }
            return field(pending.temperatureOnly ? 1152 : pending.line)
        }
        func visible(_ field: MijiaProperty) -> Bool {
            !target.splitReadOnly && field.offered && self.field(field.line) == field && name(field) != nil &&
                MijiaDevicePolicy.permits(model:target.identity.model,key:field.key)
        }
        var allowsEditing: Bool { !presented.isEmpty }
        var header: MijiaProperty? { fields.first { $0.isPower && $0.readable && $0.line != 1092 } }
        var quick: MijiaProperty? { fields.first { $0.quick } }
        var presented: [MijiaProperty] {
            controls.filter(visible).sorted { (MijiaCard.rank[$0.line] ?? Int.max) < (MijiaCard.rank[$1.line] ?? Int.max) }
        }
        var rowDetail: String? {
            if let volume = fields.first(where:{ [445,480,517,1260,1285,1235].contains($0.line) }) {
                return value(volume).map { "音量 " + volume.display($0) }
            }
            if let p = field(1152) { return value(p).map(p.display) }
            if let p = field(1092) { return value(p).map { $0 == 1 ? "已开启" : "已关闭" } }
            if let p = field(1140) { return value(p).map(p.display) }
            if let position { return "\(position)%" }
            if let power = quick, let on = value(power) {
                if on == 0 { return "已关闭" }
                if let brightness = fields.first(where:{ [204,279,315,545,563,1315].contains($0.line) }) {
                    return value(brightness).map(brightness.display)
                }
                if let mode = field(1360), let n = value(mode), mode.choices.contains(Int(n)) { return mode.display(n) }
                if let line = power.modeLine, let mode = field(line), let m = value(mode),
                   let temp = fields.first(where:{ $0.needsMode && !$0.isPower }), let t = value(temp) {
                    return mode.display(m) + " " + temp.display(t)
                }
                return "已开启"
            }
            return nil
        }
        var position: Int?
        var heaterDimmed: Bool { pending?.line == 1153 }
        var stopButton: MijiaProperty? {
            guard let pending, let current = unresolved else { return nil }
            if current.line == 993 { return field(995) }
            guard !current.isStop(pending.value) else { return nil }
            if let stop = field(995) { return stop }
            return presented.first { $0.isStop || $0.movement }
        }
    }

    private(set) var devices = [String:Device]()
    private(set) var prompt: MijiaPrompt?
    private var holdStart: (UUID, ContinuousClock.Instant)?
    private(set) var notice: String?
    private(set) var announcement: String?
    private(set) var announcementID = UUID()
    private func announce(_ d: Device, _ result: String) {
        guard let list = owner?.state.inventory, let row = list.devices.first(where:{ $0.id == d.target.identity.did })
        else { return }
        announcement = list.displayName(row).full + result
        announcementID = UUID()
    }
    private var noticeTask: Task<Void,Never>?
    private var pollTask: Task<Void,Never>?
    private var running = Set<UUID>()
    private var launchTasks = [UUID:Task<Void,Never>]()
    private var reading = Set<UUID>()
    private var generation = UUID()
    private var lastTap: (UUID,Int,Double,ContinuousClock.Instant)?
    // Explicit toggle taps are coalesced even if the first receipt was immediate.
    func tapSwitch(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard p.isSwitch, intent(d,p,value) != nil else { return }
        if let (grant,line,previous,when) = lastTap, grant == d.target.grant, line == p.line,
           when.duration(to:clock.now) < .milliseconds(400), !(p.isHeaterPower && value == 0 && previous == 1) { return }
        lastTap = (d.target.grant,p.line,value,clock.now)
        requestValue(d,p,value)
    }
    #if !os(iOS)
    var timeScale = 1.0
    var syntheticDeadline: ((Int) async -> Void)?
    var syntheticRing: (() async -> Void)?
    #endif
    private func delay(_ milliseconds: Int) async throws {
        #if !os(iOS)
        let wait = max(1,Int(Double(milliseconds)*timeScale))
        #else
        let wait = milliseconds
        #endif
        try await Task.sleep(for: .milliseconds(wait))
    }

    init(owner: MijiaControl, api: MijiaAPI, vault: MijiaVault) {
        self.owner = owner
        self.transport = api as? MijiaPropertyTransport
        self.vault = vault
    }

    private func changed() { owner?.commandChanged() }
    private func notify(_ text: String) {
        noticeTask?.cancel()
        notice = text
        changed()
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(2600)) } catch { return }
            self?.notice = nil
            self?.changed()
        }
    }
    private func valid(_ device: Device) -> Optional<MijiaSession> {
        let id = device.target.identity.did
        guard devices[id] === device, let (target,session) = owner?.commandContext(id),
              target == device.target else { return nil }
        return session
    }
    func phase(for key: MijiaIdentity) -> MijiaOperationPhase {
        guard let d = devices[key.did], d.target.identity == key else {
            guard transport != nil else { return .idle }
            do {
                guard let grant = try vault.confirmations.read()[key]?.grant else { return .idle }
                return try vault.pending(grant) == nil ? .idle : .unknown
            } catch { return .waiting }
        }
        if d.unknown { return .unknown }
        return locked(d) || d.blocked ? .waiting : .idle
    }
    private func locked(_ device: Device) -> Bool {
        devices.values.contains { $0.target.lane == device.target.lane && ($0.pending != nil || $0.blocked) }
    }
    // Siblings may have become offline or currently be absent from the live UI.
    // The durable journal remains authoritative while the grant exists.
    private func clearLane(_ d: Device) throws -> Bool {
        let target = d.target
        for (key, record) in try vault.confirmations.read() where key.account == target.identity.account &&
            key.region == target.identity.region && key.home == target.identity.home &&
            key.owner == target.identity.owner && (key.parent ?? key.did) == target.lane &&
            key != target.identity {
            if let grant = record.grant, try vault.pending(grant) != nil { return false }
        }
        return true
    }
    func discardDraft(for key: MijiaIdentity) {
        guard let d = devices[key.did], d.target.identity == key else { return }
        d.draftTask?.cancel()
        d.draft = nil
        if prompt?.target == d.target { prompt = nil }
        changed()
    }
    func close(_ key: MijiaIdentity) {
        if prompt?.target.identity == key { prompt = nil }
        if let d = devices[key.did], d.draft?.risk != .direct { discardDraft(for: key) }
    }
    func remove(_ key: MijiaIdentity) {
        discardDraft(for: key)
        devices[key.did] = nil
        changed()
    }
    func suspend() {
        generation = UUID()
        for device in devices.values { device.draftTask?.cancel() }
        pollTask?.cancel()
        pollTask = nil
        noticeTask?.cancel()
        notice = nil
        prompt = nil
        lastTap = nil
        announcement = nil
        devices.removeAll()
        for task in launchTasks.values { task.cancel() }
        launchTasks.removeAll()
        running.removeAll()
        reading.removeAll()
        changed()
    }

    func synchronize() {
        guard transport != nil, let owner else { return }
        var active = Set<String>()
        for row in owner.state.inventory?.devices ?? [] where row.confirmed {
            guard let (target,_) = owner.commandContext(row.id) else { continue }
            active.insert(row.id)
            if devices[row.id]?.target != target {
                if let previous = devices[row.id] { remove(previous.target.identity) }
                let d = Device(target)
                if target.splitReadOnly && target.identity.model == "zimi.switch.dhkg05" {
                    for item in d.fields where item.readable { d.split.insert(item.line) }
                }
                devices[row.id] = d
                do {
                    if let record = try vault.pending(target.grant) {
                        d.pending = record
                        d.unknown = true
                        if record.spec != target.spec || d.field(record.line)?.accepts(record.value) != true ||
                            (record.temperatureOnly && record.temperature == nil) { d.blocked = true }
                        d.confirmedOffFailure = record.closeFailed
                        if !d.blocked, let p = d.field(record.line), p.feedback != .ask {
                            finish(d)
                        }
                    }
                } catch { d.blocked = true }
            }
        }
        for id in Array(devices.keys) where !active.contains(id) {
            if let d = devices[id] { remove(d.target.identity) }
        }
        changed()
        pollTask?.cancel()
        let scope = generation
        guard !devices.isEmpty else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled, let self, self.generation == scope {
                for d in Array(self.devices.values) {
                    if Task.isCancelled || self.generation != scope { return }
                    await self.read(d)
                }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    func open(_ id: String) {
        guard let d = devices[id], d.target.identity.model == "viomi.waterheater.u1" else { return }
        Task { await read(d) }
    }

    // Reads are serial within a device. Only one normal lane may occupy the pool;
    // keep capacity for a command and a verification. Older reads never outrank writes.
    func read(_ d: Device) async {
        guard !d.polling, !d.blocked, !d.checking, d.pending == nil || d.unknown,
              d.unresolved?.isHeaterPower != true,
              let transport, let session = valid(d), owner?.commandBackoff == false,
              reading.isEmpty else { return }
        guard running.count + reading.count < 2 else { return }
        let slot = UUID()
        reading.insert(slot)
        d.polling = true
        defer { reading.remove(slot); d.polling = false }
        let revision = d.revision
        let fields = d.controls.filter {
            $0.readable && !d.denied.contains($0.line) &&
            (d.quietUntil[$0.line].map { clock.now >= $0 } ?? true)
        }
        let eligible = fields.filter { (d.invalid[$0.line] ?? 0) < 2 &&
            (d.readDue[$0.line].map { clock.now >= $0 } ?? true) }
        let normal = eligible.filter { !d.split.contains($0.line) }
        let batches = stride(from:0,to:normal.count,by:24).map { Array(normal.dropFirst($0).prefix(24)) } +
            eligible.filter { d.split.contains($0.line) }.map { [$0] }
        for batch in batches {
            let started = clock.now
            guard !Task.isCancelled, valid(d) != nil, d.revision == revision,
                  owner?.commandBackoff == false, running.count + reading.count <= 3,
                  !batch.contains(where:{ (d.readDue[$0.line] ?? started) > started }) else { return }
            var params: [JSON] = batch.map { ["did":d.target.identity.did, "siid":$0.service, "piid":$0.field] }
            let positionKey: Int? = batch.contains { $0.line == 946 } ? 4 : nil
            if let key = positionKey, batch.count < 30 {
                params.append(["did":d.target.identity.did,"siid":2,"piid":key])
            }
            if batch[0].isHeater { params.append(["did":d.target.identity.did,"siid":2,"piid":5]) }
            do {
                let raw = try await transport.read(.properties, ["params":params,"datasource":2], session:session)
                guard !Task.isCancelled, valid(d) != nil, d.revision == revision, let rows = raw as? [JSON] else { return }
                if let key = positionKey {
                    d.position = nil
                    if let row = match(rows,d.target.identity.did,2,key), number(row["code"]) == 0,
                       let n = number(row["value"]), (0...100).contains(n) { d.position = n }
                }
                let elapsed = started.duration(to:clock.now)
                if elapsed >= .seconds(3) && batch.count > 1 { d.split.formUnion(batch.map(\.line)) }
                if batch.first == batches.first?.first { d.offline = false }
                for p in batch {
                    guard let row = match(rows, d.target.identity.did, p.service, p.field) else {
                        d.readings[p.line] = nil
                        continue
                    }
                    observe(d,p,row,elapsed)
                    if d.target.splitReadOnly && d.target.identity.model == "zimi.switch.dhkg05" &&
                        d.timeoutCount[p.line] == nil {
                        d.readDue[p.line] = clock.now + .seconds(60)
                    }
                    let code = number(row["code"])
                    if code == -704010000 { d.denied.insert(p.line) }
                    if code == -704042011 || code == -704090001 { d.offline = true }
                    if code == 0, let value = p.decode(row["value"]) {
                        d.display[p.line] = nil
                        d.quietUntil[p.line] = nil
                        d.readings[p.line] = Reading(value:value,when:clock.now)
                        if d.unknown, let m = d.pending, d.unresolved == p,
                           m.temperatureOnly || (!p.oneShot && m.previous != nil && m.previous != m.value && value == m.value) {
                            finish(d)
                        }
                    } else { d.readings[p.line] = nil }
                }
                if batch[0].isHeater { recordStatus(d, rows) }
                changed()
            } catch {
                if !Task.isCancelled, valid(d) != nil, d.revision == revision {
                    for p in batch { d.readings[p.line] = nil }
                    if started.duration(to:clock.now) >= .seconds(3) { d.split.formUnion(batch.map(\.line)) }
                    if let cause = error as? MijiaFailure { owner?.commandFailure(cause) }
                    changed()
                }
                return
            }
        }
    }

    private func observe(_ d: Device, _ p: MijiaProperty, _ row: JSON, _ elapsed: Duration) {
        let line = p.line, code = number(row["code"])
        let ok = code == 0 && p.decode(row["value"]) != nil
        d.invalid[line] = [-704002000,-704220008,-704220043].contains(code ?? 0) ?
            (d.invalid[line] ?? 0) + 1 : 0
        if code == -704083036 {
            for sibling in devices.values where sibling.target.lane == d.target.lane {
                for field in sibling.fields where field.readable {
                    let n = sibling.timeoutCount[field.line] ?? 0
                    sibling.timeoutCount[field.line] = n + 1
                    sibling.recovery[field.line] = 0
                    sibling.readDue[field.line] = clock.now + .seconds([60,120,300][min(n,2)])
                    sibling.split.insert(field.line)
                    sibling.readings[field.line] = nil
                }
            }
            return
        }
        if let n = d.timeoutCount[line] {
            d.recovery[line] = ok && elapsed < .milliseconds(1500) ? (d.recovery[line] ?? 0) + 1 : 0
            if d.recovery[line] == 3 {
                d.timeoutCount[line] = nil
                d.readDue[line] = nil
                d.split.remove(line)
            } else { d.readDue[line] = clock.now + .seconds([60,120,300][min(n-1,2)]) }
        } else if ok, let ms = number(row["exe_time"]), ms >= 0 {
            d.slowReads[line] = ms >= 250 ? (d.slowReads[line] ?? 0) + 1 : 0
            if d.slowReads[line] == 2 || d.readDue[line] != nil {
                d.recovery[line] = ms < 250 ? (d.recovery[line] ?? 0) + 1 : 0
                d.readDue[line] = d.recovery[line] == 5 ? nil : clock.now + .seconds(30)
            }
        }
    }

    private func recordStatus(_ d: Device, _ rows: [JSON]) {
        guard let row = match(rows,d.target.identity.did,2,5), number(row["code"]) == 0,
              let status = number(row["value"]), (0...2).contains(status) else { d.lastStatus = nil; return }
        d.lastStatus = status // Off/Idle/Busy. Never synthesize a power or flame reading from it.
        d.statusRevision += 1
    }
    private func match(_ rows: [JSON], _ did: String, _ service: Int, _ field: Int) -> JSON? {
        let found = rows.filter { (try? identifier($0["did"])) == did &&
                                  number($0["siid"]) == service && number($0["piid"]) == field }
        guard found.count == 1, let row = found.first else { return nil }
        if let src = row["datasource"], ![0,1,2].contains(number(src) ?? -1) { return nil }
        return row
    }

    private func quietDeadline() -> ContinuousClock.Instant {
        #if !os(iOS)
        return clock.now + .milliseconds(Int(10000 * timeScale))
        #else
        return clock.now + .seconds(10)
        #endif
    }

    private func fresh(_ d: Device, _ line: Int) -> Double? {
        guard let reading = d.readings[line], reading.when.duration(to: clock.now) <= .seconds(10) else { return nil }
        return reading.value
    }
    func available(_ d: Device, _ p: MijiaProperty, _ value: Double) -> Bool {
        admitted(d,p,value,allowUnknownMode:false)
    }
    // A missing mode never grants a direct write. Only the separate confirmation
    // route may proceed and the mode is bound again when consent is consumed.
    func selectable(_ d: Device, _ p: MijiaProperty, _ value: Double) -> Bool {
        admitted(d,p,value,allowUnknownMode:true)
    }
    // Use identical prerequisites while rendering, when confirming, and when
    // consuming the one-shot delivery. This never queues an implicit power-on.
    private func prerequisites(_ d: Device, _ p: MijiaProperty, _ value: Double) -> Bool {
        switch p.line {
        case 810,811,812,816,818: return true
        case 815:
            // Turning this feature off is independent of the main switch.
            return value == 0 || (!d.denied.contains(809) && fresh(d,809) == 1)
        case 813: return !d.denied.contains(812) && fresh(d,812) == 1
        case 817: return !d.denied.contains(809) && fresh(d,809) == 1
        case 1021: guard fresh(d,1015) == 2 else { return false }
        default: break
        }
        guard let power = d.fields.first(where:{ $0.isPower && $0.readable }),
              power != p, !p.isStop(value), !power.isPlugPower, !power.wall else { return true }
        return fresh(d,power.line) == 1
    }

    private func admitted(_ d: Device, _ p: MijiaProperty, _ value: Double, allowUnknownMode: Bool) -> Bool {
        guard owner?.state.canBrowseRows == true, devices[d.target.identity.did] === d, !d.offline, !d.blocked, !d.denied.contains(p.line),
              p.accepts(value), d.field(p.line) == p, d.name(p) != nil,
              synthetic || d.target.permits(p,value), owner?.commandBackoff == false else { return false }
        if d.unknown && p.line == 1232 { return d.unresolved?.line != 1232 }
        if d.unknown && p.isStop(value), let m = d.pending {
            return d.unresolved?.isStop(m.value) == false || (m.line == 993 && p.line == 995)
        }
        if p.canStopUnknown && value == 0 && d.unknown, let m = d.pending {
            return m.line != p.line || m.value != 0 || m.temperatureOnly
        }
        if p.isHeaterPower && value == 0 {
            if let m = d.pending { return m.line == 1152 || (m.line == 1153 && m.value == 1) }
            return !locked(d)
        }
        guard !locked(d) else { return false }
        if d.timeoutCount[p.line] != nil || (d.invalid[p.line] ?? 0) >= 2 { return false }
        if p.readable && fresh(d,p.line) == nil { return false }
        if let mode = p.modeLine, !(p.isPower && value == 0), fresh(d,mode) == nil {
            guard allowUnknownMode, p.requirement(value,mode:nil,critical:false) == .confirm else { return false }
        }
        return prerequisites(d,p,value)
    }
    private func intent(_ d: Device, _ p: MijiaProperty, _ value: Double) -> MijiaPrompt? {
        guard selectable(d,p,value), valid(d) != nil else { return nil }
        let mode = p.modeLine.flatMap { fresh(d,$0) }
        let risk = p.requirement(value,mode:mode,critical:d.critical.contains(p.line))
        let current = fresh(d,p.line)
        guard p.oneShot || current != value || (d.unknown && p.canStopUnknown && value == 0) else { return nil }
        return MijiaPrompt(target:d.target,property:p,value:value,risk:risk,mode:mode,original:current)
    }

    // Two distinct explicit edits keep separate single-target receipts. Nothing
    // survives a changed scope, rejection, timeout, or an authorization prompt.
    private func flushDirectDraft(_ d: Device, before next: MijiaPrompt) -> Bool {
        guard let draft = d.draft, draft.line != next.property.line,
              draft.risk == .direct, next.risk == .direct,
              !next.property.isHeaterPower, let p = d.field(draft.line),
              let earlier = intent(d,p,draft.value), earlier.original == draft.original,
              earlier.mode == draft.mode, earlier.risk == .direct else { return false }
        discardDraft(for:d.target.identity)
        launch(earlier,d)
        if d.sent != nil { d.following = next }
        return true
    }
    func stage(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard let request = intent(d,p,value) else { discardDraft(for: d.target.identity); return }
        if flushDirectDraft(d,before:request) { return }
        d.draftTask?.cancel()
        let draft = Draft(line:p.line,value:value,mode:request.mode,original:request.original,risk:request.risk)
        d.draft = draft
        changed()
        d.draftTask = Task { [weak self, weak d] in
            guard let self, let d else { return }
            do { try await delay(request.risk == .direct ? 500 : 800) } catch { return }
            guard d.draft?.id == draft.id else { return }
            d.draft = nil
            if unchanged(request,d) { requestValue(d,p,value) }
            changed()
        }
    }

    func tapButton(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard intent(d,p,value) != nil else { return }
        if let (grant,line,previous,when) = lastTap, grant == d.target.grant,
           line == p.line, value == previous, when.duration(to:clock.now) < .milliseconds(400) { return }
        lastTap = (d.target.grant,p.line,value,clock.now)
        requestValue(d,p,value)
    }
    func requestValue(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard let request = intent(d,p,value) else { return }
        if flushDirectDraft(d,before:request) { return }
        discardDraft(for: d.target.identity)
        if request.risk == .direct { launch(request,d) }
        else { prompt = request; changed() }
    }
    func beginHold(_ proof: MijiaPrompt) {
        guard proof.id == prompt?.id, proof.risk == .hold else { return }
        holdStart = (proof.id, clock.now)
    }
    func cancelHold() { holdStart = nil }
    func cancelPrompt() { holdStart = nil; prompt = nil; changed() }
    func authorize(_ proof: MijiaPrompt) {
        if proof.risk == .hold {
            defer { holdStart = nil }
            guard let start = holdStart, start.0 == proof.id else { return }
            #if !os(iOS)
            let duration = Duration.milliseconds(Int(1200 * timeScale))
            #else
            let duration = Duration.milliseconds(1200)
            #endif
            guard start.1.duration(to: clock.now) >= duration else { return }
        }
        guard prompt?.id == proof.id, let d = devices[proof.target.identity.did],
              proof == prompt else { return }
        prompt = nil
        if unchanged(proof,d) { launch(proof,d) }
        changed()
    }
    private func unchanged(_ proof: MijiaPrompt, _ d: Device) -> Bool {
        guard let next = intent(d,proof.property,proof.value) else { return false }
        return next.target == proof.target && next.risk == proof.risk && next.mode == proof.mode && next.original == proof.original
    }

    private func launch(_ proof: MijiaPrompt, _ d: Device) {
        guard let transport, let session = valid(d), unchanged(proof,d) else { return }
        let p = proof.property, value = proof.value
        let previous = d.pending
        let stopping = p.isHeaterPower && value == 0
        guard stopping || running.count + reading.count < 3 else { notify("没成功"); return }
        var record = MijiaPending(spec:d.target.spec,line:p.line,value:value,previous:proof.original)
        if d.unknown && !stopping, let previous { record.interrupted = [previous] }
        if stopping {
            record.temperature = previous?.line == 1152 ? previous?.value : previous?.temperature
        }
        do {
            guard try clearLane(d), try vault.pending(d.target.grant) == previous else { throw MijiaFailure.unsafe }
            try vault.savePending(record,for:d.target.grant)
        } catch {
            d.blocked = true
            notify("没成功")
            return
        }
        if stopping { d.superseded = d.sent }
        d.following = nil
        let token = record.id
        d.pending = record
        d.unknown = false
        d.checking = false
        d.failure = false
        if stopping { d.confirmedOffFailure = false; d.observedOn = false }
        d.slow = false
        d.settledClose = false
        d.revision += 1
        d.sent = token
        running.insert(token)
        let delivery = MijiaDelivery(d.target,p,value) { [weak self, weak d] offered in
            guard let self, let d, self.valid(d) == offered, d.sent == token, d.pending == record,
                  (try? self.vault.pending(d.target.grant)) == record, (try? self.clearLane(d)) == true,
                  self.synthetic || d.target.permits(p,value),
                  self.owner?.commandBackoff == false, !d.blocked, !d.offline,
                  !d.denied.contains(p.line), d.name(p) != nil, d.field(p.line) == p else { return false }
            if p.readable && self.fresh(d,p.line) != proof.original { return false }
            if let modeLine = p.modeLine, self.fresh(d,modeLine) != proof.mode { return false }
            return self.prerequisites(d,p,value)
        }
        startRing(d,token)
        changed()
        Task { [weak self,weak d] in
            guard let self, let d else { return }
            #if !os(iOS)
            if let syntheticDeadline { await syntheticDeadline(p.line) }
            else { do { try await delay(7500) } catch { return } }
            #else
            do { try await delay(7500) } catch { return }
            #endif
            settled(.unknown, d, token)
        }
        launchTasks[token] = Task { [weak self,weak d] in
            guard let self else { return }
            guard let d else {
                running.remove(token)
                launchTasks[token] = nil
                return
            }
            let result: MijiaWriteResult
            do {
                let raw = try await transport.submit(delivery,session:session)
                result = MijiaWriteResult.parse(raw,did:d.target.identity.did,property:p)
            } catch MijiaFailure.auth { result = .unauthorized }
              catch MijiaFailure.limited { result = .limited }
              catch MijiaFailure.unsafe { result = .failed }
              catch { result = .unknown }
            settled(result,d,token)
        }
    }

    private func startRing(_ d: Device, _ id: UUID) {
        Task { [weak self,weak d] in
            guard let self else { return }
            #if !os(iOS)
            if let syntheticRing { await syntheticRing() }
            else { do { try await delay(1000) } catch { return } }
            #else
            do { try await delay(1000) } catch { return }
            #endif
            guard let d, d.pending?.id == id, !d.unknown, valid(d) != nil else { return }
            d.slow = true
            announce(d,MijiaCopy.executing)
            changed()
        }
    }

    private func settled(_ result: MijiaWriteResult, _ d: Device, _ id: UUID) {
        guard running.remove(id) != nil else { return }
        launchTasks[id] = nil
        guard valid(d) != nil else {
            if devices[d.target.identity.did] === d && d.sent == id {
                d.sent = nil
                d.following = nil
                d.blocked = true
                markUnknown(d)
            }
            return
        }
        if d.superseded == id {
            // The physical effect is not cancelled. Only the old result is ignored.
            d.superseded = nil
            if d.settledClose { afterClose(d) }
            return
        }
        guard d.sent == id, let record = d.pending, record.id == id, let p = d.field(record.line) else { return }
        d.sent = nil
        let next = d.following
        d.following = nil
        let close = p.isHeaterPower && record.value == 0
        switch result {
        case .failed, .denied, .offline, .unauthorized, .limited:
            if result == .denied { d.denied.insert(p.line) }
            if result == .offline { d.offline = true }
            d.failure = true
            if close { d.confirmedOffFailure = true }
            if close && (record.temperature != nil || d.superseded != nil) {
                d.pending?.closeFailed = true
                do { try vault.savePending(d.pending,for:d.target.grant) } catch { d.blocked = true }
                d.settledClose = true
                afterClose(d)
            } else { finish(d) }
            notify("没成功")
            if result == .unauthorized { owner?.commandFailure(.auth) }
            if result == .limited { owner?.commandFailure(.limited) }
        case .success:
            if close && (record.temperature != nil || d.superseded != nil) {
                d.settledClose = true
                notify("已发送")
                afterClose(d)
            } else if !p.readable || p.isPulse {
                finish(d)
                if p.feedback == .remote || p.feedback == .media {
                    announce(d,(d.name(p) ?? p.label) + "已发送")
                } else { notify("已发送") }
            } else if p.needsMatch(record.value) {
                verify(d,p,record,first:800)
            } else {
                announce(d,(p.isPower ? "" : d.name(p) ?? p.label) + (p.isSwitch ? "已" : "") + p.display(record.value))
                d.display[p.line] = record.value
                d.quietUntil[p.line] = quietDeadline()
                d.readings[p.line] = nil
                finish(d)
                if !d.blocked { verify(d,p,record,first:800,quiet:true) }
            }
            if let next, d.pending == nil, unchanged(next,d) { launch(next,d) }
        case .accepted, .unknown:
            if p.feedback != .ask {
                finish(d)
                if p.feedback != .remote { notify(MijiaCopy.unknown) }
            } else if !p.readable || (p.oneShot && p.line != 1383) { markUnknown(d) }
            else { verify(d,p,record,first:1200) }
        }
        changed()
    }

    private func markUnknown(_ d: Device) {
        d.unknown = true
        announce(d,MijiaCopy.unknown)
        d.slow = false
        d.checking = false
        changed()
    }

    private func finish(_ d: Device) {
        let interrupted = d.pending?.interrupted?.first
        do { try vault.savePending(interrupted,for:d.target.grant) }
        catch { d.blocked = true; markUnknown(d); return }
        d.pending = interrupted
        d.unknown = interrupted != nil
        d.checking = false
        d.slow = false
        d.superseded = nil
        d.settledClose = false
        d.revision += 1
        changed()
    }

    private func readBack(_ d: Device, _ p: MijiaProperty, revision: Int) async -> Double? {
        guard p.readable, let transport, let session = valid(d), !d.offline,
              !d.denied.contains(p.line), owner?.commandBackoff == false,
              d.timeoutCount[p.line] == nil, (d.invalid[p.line] ?? 0) < 2,
              (d.readDue[p.line].map { clock.now >= $0 } ?? true),
              running.count + reading.count < 3 else { return nil }
        let slot = UUID()
        reading.insert(slot)
        defer { reading.remove(slot) }
        var params: [JSON] = [["did":d.target.identity.did,"siid":p.service,"piid":p.field]]
        if p.isHeater {
            params.append(["did":d.target.identity.did,"siid":2,"piid":5])
        }
        do {
            let started = clock.now
            let result = try await transport.read(.properties, ["datasource":2,"params":params], session:session)
            guard valid(d) != nil, d.revision == revision, let rows = result as? [JSON] else { return nil }
            if p.isHeater { recordStatus(d,rows) }
            guard let row = match(rows,d.target.identity.did,p.service,p.field) else { return nil }
            observe(d,p,row,started.duration(to:clock.now))
            let code = number(row["code"])
            if code == -704010000 { d.denied.insert(p.line) }
            if code == -704090001 || code == -704042011 { d.offline = true }
            return code == 0 ? p.decode(row["value"]) : nil
        } catch {
            if valid(d) != nil, d.revision == revision, let cause = error as? MijiaFailure {
                owner?.commandFailure(cause)
            }
            return nil
        }
    }

    private func verify(_ d: Device, _ p: MijiaProperty, _ record: MijiaPending,
                        first: Int, quiet: Bool = false) {
        let rev = d.revision
        d.checking = true
        Task { [weak self, weak d] in
            guard let self, let d else { return }
            let started = clock.now
            let offsets = quiet ? [first,2500] : [first,2500,10000]
            for ms in offsets {
                let spent = started.duration(to:clock.now).components
                let elapsed = Int(spent.seconds) * 1000 + Int(spent.attoseconds / 1_000_000_000_000_000)
                #if !os(iOS)
                let elapsedLogical = Int(Double(elapsed) / timeScale)
                #else
                let elapsedLogical = elapsed
                #endif
                if ms > elapsedLogical { try? await delay(ms - elapsedLogical) }
                guard d.revision == rev, valid(d) != nil else { return }
                let value = await readBack(d,p,revision:rev)
                guard d.revision == rev, valid(d) != nil else { return }
                if let value, p.matches(value,target:record.value,previous:record.previous,elapsed:started.duration(to:clock.now)) {
                    d.display[p.line] = nil
                    d.quietUntil[p.line] = nil
                    d.readings[p.line] = Reading(value:value,when:clock.now)
                    if !quiet {
                        announce(d,(p.isPower ? "" : d.name(p) ?? p.label) + (p.isSwitch ? "已" : "") + p.display(value))
                        finish(d)
                    }
                    else { d.checking = false; changed() }
                    return
                }
                if ms == 10000, let value, !p.needsMatch(record.value) {
                    d.display[p.line] = nil
                    d.readings[p.line] = Reading(value:value,when:clock.now)
                    finish(d)
                    return
                }
            }
            if !quiet { markUnknown(d) }
            else { d.checking = false; changed() }
        }
    }

    // Never GET 2.6. Observe 2.5 independently and re-read 2.2 only after both
    // the superseded write and the explicit close have settled (or timed out).
    private func afterClose(_ d: Device) {
        guard d.superseded == nil, d.settledClose, !d.checking, let record = d.pending,
              let p = d.field(1152) else { return }
        d.checking = true
        d.pending?.temperatureOnly = record.temperature != nil
        do { try vault.savePending(d.pending,for:d.target.grant) }
        catch { d.blocked = true; markUnknown(d); return }
        let revision = d.revision
        Task { [weak self,weak d] in
            guard let self, let d else { return }
            #if !os(iOS) || targetEnvironment(simulator)
            if let oracle = transport as? MijiaSyntheticSwitchObservation {
                let power = await oracle.observePower()
                guard d.revision == revision, d.pending?.id == record.id, valid(d) != nil else { return }
                d.observedOn = power == true
            }
            #endif
            let value = await readBack(d,p,revision:revision)
            guard d.revision == revision, d.pending?.id == record.id, valid(d) != nil else { return }
            d.display[p.line] = nil
            if let value {
                d.readings[p.line] = Reading(value:value,when:clock.now)
                announce(d,p.display(value))
            }
            else { d.readings[p.line] = nil }
            if record.temperature != nil && value == nil { markUnknown(d) }
            else { finish(d) }
        }
    }

    func answer(_ d: Device, id: UUID, yes: Bool) {
        guard d.unknown, let record = d.pending, record.id == id, let p = d.unresolved,
              !d.blocked, valid(d) != nil else { return }
        d.revision += 1
        if p.isHeaterPower && record.value == 0 && !record.temperatureOnly {
            d.unknown = false
            d.settledClose = true
            d.failure = !yes
            d.confirmedOffFailure = !yes
            if record.temperature == nil && d.superseded == nil { finish(d); return }
            startRing(d,record.id)
            afterClose(d)
            return
        }
        // A human answer resolves the lock only. It is not a verified cloud reading.
        d.readings[p.line] = nil
        d.quietUntil[p.line] = nil
        if p.readable {
            d.display[p.line] = yes ? (record.temperatureOnly ? record.temperature : record.value) :
                (record.temperatureOnly ? nil : record.previous)
        }
        finish(d)
    }
}
