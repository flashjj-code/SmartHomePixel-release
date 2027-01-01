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
    fileprivate let target: MijiaCommandTarget
    private let property: MijiaProperty
    private let value: Double
    private var validate: ((MijiaSession) -> Bool)?
    private(set) var didEncode = false
    #if targetEnvironment(simulator)
    var curtainAttempt: MijiaCurtainTrace.Attempt?
    #endif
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
            didEncode = true
            return ["params":item]
        }
        let item: JSON = ["did":target.identity.did, "siid":property.service,
                          "piid":property.field, "value":try property.wireValue(value)]
        didEncode = true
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
    var allowsReadingChange = false
    var allowsMissingSwitch = false
    #if targetEnvironment(simulator)
    var curtainAttempt: MijiaCurtainTrace.Attempt?
    #endif
}

@MainActor final class MijiaCommands {
    nonisolated static func isCurtainLine(_ line: Int) -> Bool { [684, 945, 946].contains(line) }
    func curtainOpenEndpoint(_ d: Device) -> Int? {
        try? vault.curtainDirection(for:d.target.identity)
    }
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
        let viewID = UUID()
        let fields: [MijiaProperty]
        let controls: [MijiaProperty]
        let names: MijiaFeatureNames
        var readings = [Int:Reading]()
        var unavailableReadings = Set<Int>()
        // Optimistic paint and manual answers must not serve as measurements.
        var display = [Int:Double]()
        var quietUntil = [Int:ContinuousClock.Instant]()
        var following: MijiaPrompt?
        var queued: [(MijiaPrompt, ContinuousClock.Instant)] = []
        var keys: [MijiaPrompt] = []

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
        var failure = false
        var checking = false
        var unknownSwitchReads: [Int: UUID] = [:]
        var unknownSwitchTasks: [Int: Task<Void, Never>] = [:]
        var unknownSwitchWaiting = Set<Int>()

        func cancelUnknownSwitchRead(_ line: Int) {
            unknownSwitchReads[line] = nil
            unknownSwitchWaiting.remove(line)
            unknownSwitchTasks.removeValue(forKey: line)?.cancel()
        }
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
            if let position {
                if let target = shownCurtainTarget, target != position { return "\(position)% → \(target)%" }
                return "\(position)%"
            }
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
            return quick?.readable == true ? "—" : nil
        }
        var position: Int?
        var curtainTarget: Int?
        var curtainRunning: Int?
        var curtainMotorActive = false
        var requestedPosition: Int?
        var curtainTask: Task<Void, Never>?
        var curtainReceiptID: UUID?
        var isPositionCurtain: Bool { field(946) != nil }
        var shownCurtainTarget: Int? {
            if let following, following.property.line == 946 { return Int(following.value) }
            if let requestedPosition { return requestedPosition }
            if curtainRunning == 1 || curtainRunning == 2 { return curtainTarget }
            return position
        }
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
    private struct Launch {
        let task: Task<Void, Never>
        let delivery: MijiaDelivery
        let record: MijiaPending
        let device: Device
    }
    private var launches = [UUID: Launch]()
    private struct DeferredWrite {
        let launch: Launch
        var crossedRenewal: Bool
        var receipt: (result: MijiaWriteResult, isolation: MijiaFailure?, scope: MijiaControl.RequestScope?)?
        var curtain: CurtainSettlement?
        var curtainDisplay: (motor: Bool, target: Int?)?
    }
    private var deferredWrites = [UUID: DeferredWrite]()
    private var verifyingWrites = [UUID: DeferredWrite]()
    private var reading = Set<UUID>()
    private var curtainReading: UUID?
    private var generation = UUID()
    struct StatusKey: Hashable, Codable {
        let identity: MijiaIdentity
        let spec: String
        let field: Int
    }
    struct StoredReading: Codable, Equatable {
        let value: Double
        let when: Date
    }

    private var cachedReadings = [StatusKey: StoredReading]()
    private struct CurtainPresentation {
        let spec: String
        let running: Int?
        let active: Bool
        let target: Int?
        let observedTarget: Int?
    }
    private var backgroundCurtains: [MijiaIdentity: CurtainPresentation] = [:]
    private var cachedRestrictions = [MijiaIdentity: (spec: String, offline: Bool, denied: Set<Int>)]()

    private func rememberRestrictions(_ device: Device) {
        cachedRestrictions[device.target.identity] = (device.target.spec, device.offline, device.denied)
    }
    private var statusValues = [StatusKey: String]()
    var storedSensors: [StatusKey: String] { statusValues }

    func storedReadings() -> [StatusKey: StoredReading] {
        var stored = cachedReadings
        for d in devices.values {
            func save(_ line: Int, _ value: Double, _ time: Date) {
                let key = StatusKey(identity: d.target.identity, spec: d.target.spec, field: line)
                if stored[key]?.value != value { stored[key] = StoredReading(value: value, when: time) }
            }
            for (line, reading) in d.readings {
                save(line, reading.value, Date.now)
            }
            if let position = d.position { save(-4, Double(position), Date.now) }
        }
        return stored
    }

    func cachedDevice(_ row: MijiaDevice) -> Device? {
        guard let (inventory, account) = owner?.statusContext, let identity = inventory.identity(row, account: account),
              let spec = row.specType, MijiaCatalog.hasControls(row),
              !MijiaCommandTarget.splitReadOnly(did: row.id, model: identity.model, parentModel: identity.parentModel) else { return nil }
        let model = Device(MijiaCommandTarget(identity: identity, spec: spec, epoch: generation))
        restoreDevice(model, archive:owner?.readOnlySnapshot?.readings)
        return model
    }

    private func restoreDevice(_ d: Device, archive: [StatusKey:StoredReading]? = nil) {
        if let restrictions = cachedRestrictions[d.target.identity], restrictions.spec == d.target.spec {
            d.offline = restrictions.offline
            d.denied = restrictions.denied
        }
        func stored(_ field: Int) -> Double? {
            let key = StatusKey(identity: d.target.identity, spec: d.target.spec, field: field)
            return (cachedReadings[key] ?? archive?[key])?.value
        }
        let old = clock.now - .seconds(600)
        for p in d.controls where p.readable {
            if let value = stored(p.line), p.accepts(value, forWrite: false) {
                d.readings[p.line] = Reading(value: value, when: old)
            }
        }
        if d.isPositionCurtain, let value = stored(-4), (0...100).contains(value) {
            d.position = Int(exactly: value)
        }
    }
    private var statusErrors = [StatusKey: String]()

    func sensorDetail(_ row: MijiaDevice) -> String? {
        let fields = MijiaStatus.fields(for: row)
        guard !fields.isEmpty else { return nil }
        guard let (inventory, account) = owner?.statusContext,
              let key = inventory.identity(row, account: account),
              let spec = row.specType else { return nil }
        let keys = fields.map { StatusKey(identity: key, spec: spec, field: $0.field) }
        let values = keys.compactMap { statusValues[$0] ?? owner?.readOnlySnapshot?.sensors[$0] }
        return keys.compactMap { statusErrors[$0] }.first ??
            (values.isEmpty ? nil : values.joined(separator: " · "))
    }

    func clearCachedReadings() {
        cachedReadings.removeAll()
        cachedRestrictions.removeAll()
        statusValues.removeAll()
        statusErrors.removeAll()
    }

    private func readRows() async {
        guard transport != nil, let (inventory, session) = owner?.readContext(),
              let account = session["userId"], owner?.commandBackoff == false,
              reading.isEmpty, running.count < 2 else { return }
        let fields = inventory.devices.flatMap { row -> [(StatusKey, MijiaStatus)] in
            guard row.online != false, let identity = inventory.identity(row, account: account),
                  let spec = row.specType else { return [] }
            return MijiaStatus.fields(for: row).map { (StatusKey(identity: identity, spec: spec, field: $0.field), $0) }
        }
        let controls = inventory.devices.flatMap { row -> [(Device, MijiaProperty, Int)] in
            guard let d = devices[row.id], !requiresDedicatedPoll(d), !d.polling, !d.blocked, !d.checking,
                  d.pending == nil || d.unknown else { return [] }
            return d.controls.filter { p in
                p.readable && ![685, 946].contains(p.line) && (d.invalid[p.line] ?? 0) < 2 &&
                    (d.quietUntil[p.line] ?? clock.now) <= clock.now && (d.readDue[p.line] ?? clock.now) <= clock.now
            }.map { (d, $0, d.revision) }
        }
        let regular = controls.filter { !$0.0.split.contains($0.1.line) }
        let isolated = controls.filter { $0.0.split.contains($0.1.line) }
        let requests: [(JSON, (JSON?, Duration) -> Void)] = regular.map { d, p, revision in
            (["did": d.target.identity.did, "siid": p.service, "piid": p.field], { [weak self, weak d] reply, elapsed in
                guard let self, let d, self.valid(d) != nil, revision == d.revision else { return }
                self.applyReading(d, p, reply, elapsed)
            })
        } + fields.map { key, field in
            (["did": key.identity.did, "siid": field.service, "piid": field.field], { [weak self] reply, _ in
                guard let reply, let self, let (latest, _) = self.owner?.readContext(),
                      let row = latest.devices.first(where: { $0.id == key.identity.did }),
                      row.specType == key.spec, latest.identity(row, account: account) == key.identity else { return }
                switch number(reply["code"]) {
                case -704010000: self.statusErrors[key] = "无权限"
                case -704042011, -704090001: self.statusErrors[key] = "离线"
                case 0:
                    self.statusErrors[key] = nil
                    if let value = field.format.display(reply["value"]) { self.statusValues[key] = value }
                default: break
                }
            })
        }
        let batches = stride(from: 0, to: requests.count, by: 24).map { Array(requests.dropFirst($0).prefix(24)) } +
            isolated.map { d, p, revision in
                [(["did": d.target.identity.did, "siid": p.service, "piid": p.field] as JSON, { [weak self, weak d] (reply: JSON?, elapsed: Duration) in
                    guard let self, let d, self.valid(d) != nil, revision == d.revision else { return }
                    self.applyReading(d, p, reply, elapsed)
                })]
            }
        let scope = generation
        let slot = UUID()
        reading.insert(slot)
        defer { reading.remove(slot) }
        for batch in batches {
            guard !Task.isCancelled, scope == generation, owner?.commandBackoff == false else { return }
            let started = clock.now
            let request = owner?.requestScope(session)
            var addresses = Set<[String]>()
            let params = batch.map(\.0).filter { query in
                guard let did = query["did"] as? String, let service = query["siid"] as? Int,
                      let field = query["piid"] as? Int else { return false }
                return addresses.insert([did, String(service), String(field)]).inserted
            }
            do {
                let response = try await controlRead(["params": params], session: session)
                guard !Task.isCancelled, scope == generation,
                      let (latest, current) = owner?.readContext(), current == session, latest.home.id == inventory.home.id,
                      latest.home.owner == inventory.home.owner else { return }
                guard let rows = response as? [JSON] else { throw MijiaFailure.invalid }
                for (query, apply) in batch {
                    guard let did = query["did"] as? String, let service = query["siid"] as? Int,
                          let field = query["piid"] as? Int else { continue }
                    apply(match(rows, did, service, field, allowCache: true), started.duration(to: clock.now))
                }
                changed()
            } catch {
                if receiveReadIsolation(error,from:request) { return }
                if !Task.isCancelled, scope == generation {
                    for (_, apply) in batch { apply(nil, started.duration(to: clock.now)) }
                    owner?.commandFailure(error as? MijiaFailure ?? .unexpectedResponse)
                    changed()
                }
                return
            }
        }
    }

    private var lastTap: (MijiaIdentity,Int,Double,ContinuousClock.Instant)?
    private var tapTime: ContinuousClock.Instant {
        #if !os(iOS)
        if let syntheticTapTime { return syntheticTapTime() }
        #endif
        return clock.now
    }
    // Explicit toggle taps are coalesced even if the first receipt was immediate.
    func tapSwitch(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        if d.value(p) == nil && canChooseUnknownSwitch(d,p,value) {
            refreshUnknownSwitch(d,p)
            return
        }
        guard p.isSwitch, intent(d,p,value) != nil else { return }
        let now = tapTime
        if let (grant,line,previous,when) = lastTap, grant == d.target.identity, line == p.line,
           when.duration(to:now) < .milliseconds(400), !(p.isHeaterPower && value == 0 && previous == 1) { return }
        lastTap = (d.target.identity,p.line,value,now)
        requestValue(d,p,value)
    }

    func canChooseUnknownSwitch(_ d: Device, _ p: MijiaProperty, _ value: Double) -> Bool {
        d.value(p) == nil && p.isSwitch && p.readable &&
            admitted(d,p,value,allowUnknownMode:true,allowMissingSwitch:true) && valid(d) != nil
    }

    func chooseUnknownSwitch(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard canChooseUnknownSwitch(d,p,value),
              var proof = intent(d,p,value,allowMissingSwitch:true) else { return }
        d.cancelUnknownSwitchRead(p.line)
        proof.allowsMissingSwitch = true
        submitIntent(proof,d)
    }

    private func refreshUnknownSwitch(_ d: Device, _ p: MijiaProperty) {
        guard !d.unknownSwitchWaiting.contains(p.line) else { return }
        d.cancelUnknownSwitchRead(p.line)
        let read = UUID()
        d.unknownSwitchReads[p.line] = read
        d.unknownSwitchWaiting.insert(p.line)
        changed()
        let deadline = Task { [weak self, weak d] in
            guard let self else { return }
            do { try await delay(2000) } catch { return }
            guard let d, d.unknownSwitchReads[p.line] == read, valid(d) != nil else { return }
            d.unknownSwitchWaiting.remove(p.line)
            if d.readings[p.line] == nil { notify("没读到状态，长按可开启或关闭") }
        }
        d.unknownSwitchTasks[p.line] = Task { [weak self, weak d] in
            defer { deadline.cancel() }
            guard let self, let d else { return }
            let observed = await readBack(d,p,revision:d.revision,explicitSwitchRead:read)
            guard d.unknownSwitchReads[p.line] == read, valid(d) != nil else { return }
            let timely = d.unknownSwitchWaiting.remove(p.line) != nil
            d.unknownSwitchReads[p.line] = nil
            d.unknownSwitchTasks[p.line] = nil
            if let observed {
                d.readings[p.line] = Reading(value:observed,when:clock.now)
                if timely { announce(d,p.display(observed)) }
            } else if timely && d.readings[p.line] == nil {
                notify("没读到状态，长按可开启或关闭")
            }
            changed()
        }
    }
    #if !os(iOS)
    var timeScale = 1.0
    var syntheticTapTime: (() -> ContinuousClock.Instant)?
    var syntheticDeadline: ((Int) async -> Void)?
    var syntheticDraftDelay: (() async throws -> Void)?
    var syntheticDraftFinished: (() -> Void)?
    var syntheticReceiptSettled: ((Int) -> Void)?
    var syntheticReadIsolationReceived: ((MijiaFailure) -> Void)?
    var syntheticRing: (() async -> Void)?
    var syntheticVerificationStep: ((Int) async -> Void)?
    #endif
    private func duration(_ milliseconds: Int) -> Duration {
        #if !os(iOS)
        return .milliseconds(max(1,Int(Double(milliseconds)*timeScale)))
        #else
        return .milliseconds(milliseconds)
        #endif
    }

    private func delay(_ milliseconds: Int) async throws {
        try await Task.sleep(for: duration(milliseconds))
    }

    init(owner: MijiaControl, api: MijiaAPI, vault: MijiaVault) {
        self.owner = owner
        self.transport = api as? MijiaPropertyTransport
        self.vault = vault
    }

    private func changed() { owner?.commandChanged() }
    private static let noReplyNotice = "没收到回应"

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

    private func receiveReadIsolation(_ error: Error, from request: MijiaControl.RequestScope?) -> Bool {
        if error is CancellationError { return true }
        let failure = error as? MijiaFailure ?? .unexpectedResponse
        switch failure {
        case .auth, .limited, .disconnected: return false
        default:
            owner?.receiveIsolation(failure,from:request)
            #if !os(iOS)
            syntheticReadIsolationReceived?(failure)
            #endif
            return true
        }
    }
    private func locked(_ device: Device) -> Bool {
        device.pending != nil || device.blocked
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
        if let d = devices[key.did], d.target.identity == key {
            d.keys.removeAll()
            for line in Array(d.unknownSwitchReads.keys) { d.cancelUnknownSwitchRead(line) }
        }
    }
    func remove(_ key: MijiaIdentity) {
        discardDraft(for: key)
        cachedReadings = storedReadings()
        if let device = devices[key.did] {
            if let id = device.pending?.id { verifyingWrites[id] = nil }
            if let id = device.curtainReceiptID { verifyingWrites[id] = nil }
            for line in Array(device.unknownSwitchReads.keys) { device.cancelUnknownSwitchRead(line) }
            rememberRestrictions(device)
            device.curtainTask?.cancel()
        }
        devices[key.did] = nil
        changed()
    }
    enum Suspension { case discard, keepReceipts, renewal, background, network }

    func suspend(_ suspension: Suspension = .discard) {
        let renewing = suspension == .renewal
        var discardedBeforeEncoding = renewing && devices.values.contains {
            $0.draft?.risk == .direct || $0.following != nil || !$0.queued.isEmpty || !$0.keys.isEmpty
        }
        if renewing {
            for id in deferredWrites.keys { deferredWrites[id]?.crossedRenewal = true }
        }
        if renewing || suspension == .background || suspension == .network {
            for (id, var verification) in verifyingWrites {
                let device = verification.launch.device
                guard device.pending?.id == id || (device.curtainReceiptID == id && verification.curtain?.waiting == true)
                else { continue }
                verification.crossedRenewal = verification.crossedRenewal || renewing
                if verification.curtain != nil {
                    verification.curtainDisplay = (device.curtainMotorActive, device.requestedPosition)
                }
                deferredWrites[id] = verification
            }
            for (id, launch) in launches {
                if launch.delivery.didEncode {
                    if launch.device.sent == id {
                        let display = Self.isCurtainLine(launch.record.line)
                            ? (launch.device.curtainMotorActive, launch.device.requestedPosition) : nil
                        deferredWrites[id] = DeferredWrite(launch: launch, crossedRenewal: renewing,
                                                           curtainDisplay: display)
                    }
                } else {
                    if renewing { discardedBeforeEncoding = true }
                    if !Self.isCurtainLine(launch.record.line) {
                        discardUnsentOperation(launch.delivery.target, record: launch.record)
                    }
                }
            }
        } else if suspension == .discard {
            for write in deferredWrites.values { write.launch.task.cancel() }
            deferredWrites.removeAll()
        }
        backgroundCurtains.removeAll()
        if suspension == .background {
            for d in devices.values {
                let motion = d.curtainRunning
                let awaitingFirstSample = d.sent == nil && d.curtainMotorActive && d.curtainTask != nil
                guard motion == 1 || motion == 2 || awaitingFirstSample else { continue }
                // An unencoded launch can name a new target while an earlier movement is still observed.
                // Restore that launch's target only through its separate encoded receipt.
                backgroundCurtains[d.target.identity] = CurtainPresentation(spec: d.target.spec, running: motion,
                    active: d.sent == nil && d.curtainMotorActive,
                    target: d.sent == nil ? d.requestedPosition : nil, observedTarget: d.curtainTarget)
            }
        }
        generation = UUID()
        for device in devices.values {
            for line in Array(device.unknownSwitchReads.keys) { device.cancelUnknownSwitchRead(line) }
            rememberRestrictions(device)
            device.draftTask?.cancel()
            device.curtainTask?.cancel()
        }
        pollTask?.cancel()
        pollTask = nil
        noticeTask?.cancel()
        notice = nil
        prompt = nil
        holdStart = nil
        lastTap = nil
        announcement = nil
        cachedReadings = storedReadings()
        devices.removeAll()
        for (id, launch) in launches where deferredWrites[id] == nil { launch.task.cancel() }
        launches.removeAll()
        verifyingWrites.removeAll()
        running.removeAll()
        reading.removeAll()
        curtainReading = nil
        if discardedBeforeEncoding { notify(Self.noReplyNotice) }
        changed()
    }

    func synchronize(inventoryConfirmed: Bool = false) {
        guard transport != nil, let owner else { return }
        var active = Set<String>()
        for row in owner.state.inventory?.devices ?? [] {
            guard let (target,_) = owner.commandContext(row.id) else { continue }
            active.insert(row.id)
            if devices[row.id]?.target != target {
                if let previous = devices[row.id] { remove(previous.target.identity) }
                let d = Device(target)
                restoreDevice(d)
                if let display = backgroundCurtains.removeValue(forKey:target.identity), display.spec == target.spec {
                    d.curtainRunning = display.running
                    d.curtainMotorActive = display.active
                    d.requestedPosition = display.target
                    d.curtainTarget = display.observedTarget
                }
                if target.splitReadOnly && target.identity.model == "zimi.switch.dhkg05" {
                    for item in d.fields where item.readable { d.split.insert(item.line) }
                }
                devices[row.id] = d
            }
        }
        if inventoryConfirmed {
            backgroundCurtains.removeAll()
            for device in devices.values where active.contains(device.target.identity.did) {
                device.offline = false
                device.denied.removeAll()
                cachedRestrictions[device.target.identity] = nil
            }
        }
        for id in Array(devices.keys) where !active.contains(id) {
            if let d = devices[id] { remove(d.target.identity) }
        }
        resumeDeferredWrites(inventoryConfirmed: inventoryConfirmed)
        for d in devices.values where d.curtainMotorActive && d.curtainTask == nil && d.sent == nil {
            trackCurtain(d, openingFrom:nil, afterWrite:true)
        }
        changed()
        pollTask?.cancel()
        let scope = generation
        guard !devices.isEmpty || owner.state.inventory?.devices.contains(where: { !MijiaStatus.fields(for: $0).isEmpty }) == true else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled, let self, self.generation == scope {
                await self.readRows()
                for d in Array(self.devices.values) {
                    if Task.isCancelled || self.generation != scope { return }
                    if d.isPositionCurtain && d.pending == nil && d.curtainTask == nil {
                        _ = await self.readCurtainPosition(d)
                        if d.curtainRunning == 1 || d.curtainRunning == 2 {
                            self.trackCurtain(d, openingFrom: nil)
                        }
                    }
                    if self.requiresDedicatedPoll(d) { await self.read(d) }
                }
                self.owner?.persistSnapshot()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    func open(_ id: String) {
        guard let d = devices[id] else { return }
        if d.isPositionCurtain {
            if d.curtainTask == nil, d.pending == nil { trackCurtain(d, openingFrom: nil, opened: true) }
        } else {
            Task { await read(d, priority: true) }
        }
    }

    // Reads are serial within a device. Only one normal lane may occupy the pool;
    // keep capacity for a command and a verification. Older reads never outrank writes.
    func read(_ d: Device, priority: Bool = false) async {
        guard !d.polling, !d.blocked, !d.checking, d.pending == nil || d.unknown,
              d.unresolved?.isHeaterPower != true,
              transport != nil, let session = valid(d), owner?.commandBackoff == false,
              priority || (reading.isEmpty && running.count + reading.count < 2) else { return }
        let slot = UUID()
        reading.insert(slot)
        d.polling = true
        defer { reading.remove(slot); d.polling = false }
        let revision = d.revision
        let fields = d.controls.filter {
            $0.readable && ![685, 946].contains($0.line) &&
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
                  owner?.commandBackoff == false, priority || running.count + reading.count <= 3,
                  !batch.contains(where:{ (d.readDue[$0.line] ?? started) > started }) else { return }
            var params: [JSON] = batch.map { ["did":d.target.identity.did, "siid":$0.service, "piid":$0.field] }
            if batch[0].isHeater { params.append(["did":d.target.identity.did,"siid":2,"piid":5]) }
            let request = owner?.requestScope(session)
            do {
                let raw = try await controlRead(["params":params,"datasource":2], session:session)
                guard !Task.isCancelled, valid(d) != nil, d.revision == revision else { return }
                guard let rows = raw as? [JSON] else { throw MijiaFailure.invalid }
                let elapsed = started.duration(to:clock.now)
                if elapsed >= .seconds(3) && batch.count > 1 { d.split.formUnion(batch.map(\.line)) }
                for p in batch {
                    applyReading(d, p, match(rows, d.target.identity.did, p.service, p.field), elapsed)
                }
                if batch[0].isHeater { recordStatus(d, rows) }
                changed()
            } catch {
                if receiveReadIsolation(error,from:request) { return }
                if !Task.isCancelled, valid(d) != nil, d.revision == revision {
                    d.unavailableReadings.formUnion(batch.map(\.line))
                    if started.duration(to:clock.now) >= .seconds(3) { d.split.formUnion(batch.map(\.line)) }
                    owner?.commandFailure(error as? MijiaFailure ?? .unexpectedResponse)
                    changed()
                }
                return
            }
        }
    }

    private func requiresDedicatedPoll(_ d: Device) -> Bool {
        d.field(815) != nil || d.fields.contains { $0.isHeater || $0.isAC || $0.modeLine != nil }
    }

    private func applyReading(_ d: Device, _ p: MijiaProperty, _ response: JSON?, _ elapsed: Duration) {
        // An explicit refresh owns this key until a live value arrives or it ends.
        if d.unknownSwitchWaiting.contains(p.line), number(response?["datasource"]) == 3 { return }
        // Keep the old value for display. Safety prerequisites must use a valid
        // receipt from the last attempt as well as a recent observation.
        d.unavailableReadings.insert(p.line)
        guard let row = response else { return }
        observe(d, p, row, elapsed)
        let code = number(row["code"])
        if code == -704010000 { d.denied.insert(p.line) }
        if code == -704042011 || code == -704090001 { d.offline = true }
        guard code == 0, let value = readValue(p, row["value"]) else { return }
        d.unavailableReadings.remove(p.line)
        if number(row["datasource"]) != 3 { d.offline = false }
        d.denied.remove(p.line)
        d.display[p.line] = nil
        d.quietUntil[p.line] = nil
        d.readings[p.line] = Reading(value: value, when: clock.now)
        if d.unknownSwitchWaiting.contains(p.line) {
            d.cancelUnknownSwitchRead(p.line)
            announce(d,p.display(value))
        }
        if d.unknown, let m = d.pending, d.unresolved == p,
           m.temperatureOnly || (!p.oneShot && m.previous != nil && m.previous != m.value && value == m.value) {
            finish(d)
        }
    }

    private struct CurtainSample {
        let current: Int
        let target: Int
        let motion: Int
    }

    private enum CurtainRead {
        case busy, incomplete, sample(CurtainSample)
    }

    private func readCurtainPosition(_ d: Device, priority: Bool = false) async -> CurtainRead {
        guard transport != nil, let session = valid(d), owner?.commandBackoff == false else { return .incomplete }
        guard !d.polling, curtainReading == nil,
              priority || (reading.isEmpty && reading.count + running.count < 2) else { return .busy }
        let slot = UUID()
        curtainReading = slot
        reading.insert(slot)
        defer {
            reading.remove(slot)
            if curtainReading == slot { curtainReading = nil }
        }
        let revision = d.revision
        let did = d.target.identity.did
        let fields = [3, 4, 5]
        let params: [JSON] = fields.map { ["did": did, "siid": 2, "piid": $0] }
        let request = owner?.requestScope(session)
        do {
            let response = try await controlRead(["params": params, "datasource": 2], session: session)
            guard !Task.isCancelled, valid(d) == session, d.revision == revision,
                  let rows = response as? [JSON] else { return .incomplete }
            let values = fields.map { field -> Int? in
                guard let reply = match(rows, did, 2, field), number(reply["code"]) == 0,
                      let value = number(reply["value"]), (0...(field == 5 ? 2 : 100)).contains(value) else { return nil }
                return value
            }
            if let current = values[1] {
                d.position = current
                d.offline = false
            }
            if let target = values[0] {
                d.curtainTarget = target
                d.readings[946] = Reading(value: Double(target), when: clock.now)
            }
            if let motion = values[2] {
                d.curtainRunning = motion
                if motion == 0 && d.pending == nil && d.curtainTask == nil {
                    d.curtainMotorActive = false
                    d.requestedPosition = nil
                }
            }
            changed()
            guard let target = values[0], let current = values[1], let motion = values[2] else { return .incomplete }
            return .sample(CurtainSample(current: current, target: target, motion: motion))
        } catch {
            if receiveReadIsolation(error,from:request) { return .incomplete }
            if !Task.isCancelled, valid(d) == session, d.revision == revision {
                owner?.commandFailure(error as? MijiaFailure ?? .unexpectedResponse)
            }
            return .incomplete
        }
    }

    @MainActor private final class CurtainSettlement {
        var waiting: Bool
        var observedStall = false

        let deadline: ContinuousClock.Instant

        init(waiting: Bool, deadline: ContinuousClock.Instant) {
            self.waiting = waiting
            self.deadline = deadline
        }
    }

    private func trackCurtain(_ d: Device, openingFrom baseline: Int?, afterWrite: Bool = false,
                              opened: Bool = false, unconfirmed: MijiaPending? = nil,
                              resuming: CurtainSettlement? = nil) {
        let revision = d.revision
        d.curtainTask = Task { [weak self, weak d] in
            guard let self, let d else { return }
            var start = baseline
            var sawOpening = false
            var canLearn = afterWrite && baseline != nil
            let settlement = resuming ?? CurtainSettlement(waiting: false, deadline: clock.now)
            let initialPosition = d.position
            let target: Int?
            if let operation = unconfirmed, operation.line == 946 {
                target = Int(operation.value)
            } else if let operation = unconfirmed, let endpoint = curtainOpenEndpoint(d) {
                target = operation.value == 1 ? endpoint : 100 - endpoint
            } else {
                target = nil
            }
            let deadline = Task { [weak self, weak d] in
                guard settlement.waiting, let self else { return }
                do { try await clock.sleep(until: settlement.deadline) } catch { return }
                guard settlement.waiting, let d, d.revision == revision, valid(d) != nil else { return }
                settlement.waiting = false
                d.curtainTask?.cancel()
                d.curtainTask = nil
                d.curtainMotorActive = false
                d.requestedPosition = nil
                notify(settlement.observedStall ? "没成功" : Self.noReplyNotice)
            }
            defer {
                deadline.cancel()
                if d.revision == revision {
                    if let unconfirmed, d.curtainReceiptID == unconfirmed.id {
                        if verifyingWrites[unconfirmed.id]?.launch.device === d {
                            verifyingWrites[unconfirmed.id] = nil
                        }
                        d.curtainReceiptID = nil
                    }
                    d.curtainTask = nil
                    d.curtainMotorActive = false
                    d.requestedPosition = nil
                    changed()
                }
            }
            for attempt in 0..<30 {
                if attempt != 0 || afterWrite {
                    let interval = settlement.waiting && attempt < 3 ? [1200, 1300, 7500][attempt] : 1000
                    do { try await delay(interval) } catch { return }
                }
                guard !Task.isCancelled, d.revision == revision, valid(d) != nil,
                      owner?.commandBackoff == false else { return }
                let sample: CurtainSample
                switch await readCurtainPosition(d, priority: afterWrite || opened) {
                case .busy:
                    continue
                case .incomplete:
                    canLearn = false
                    if !afterWrite { return }
                    continue
                case .sample(let value):
                    sample = value
                }
                guard !Task.isCancelled, d.revision == revision, valid(d) != nil else { return }
                if settlement.waiting, let operation = unconfirmed {
                    let moving = operation.line == 946 ? sample.motion != 0 : sample.motion == Int(operation.value)
                    let approaching = target.map { goal in
                        initialPosition.map { abs(sample.current - goal) < abs($0 - goal) } ?? false
                    } ?? false
                    if moving || approaching || sample.current == target {
                        settlement.waiting = false
                        verifyingWrites[operation.id] = nil
                    } else if attempt >= 2 {
                        settlement.waiting = false
                        verifyingWrites[operation.id] = nil
                        notify("没成功")
                    } else {
                        settlement.observedStall = true
                        continue
                    }
                }
                if sample.motion == 1 { sawOpening = true }
                if sample.motion == 2 { canLearn = false }
                if sample.motion == 0 && (!afterWrite || attempt >= 2 || sawOpening) {
                    if canLearn, sawOpening, let start, start != sample.current,
                       let direction = Self.curtainEndpoint(sample.current) {
                        do { try vault.saveCurtainDirection(direction, for: d.target.identity) }
                        catch { notify("保存失败") }
                    }
                    return
                }
                if start == nil { start = sample.current }
            }
        }
    }

    nonisolated static func curtainEndpoint(_ value: Int) -> Int? {
        if (0...5).contains(value) { return 0 }
        if (95...100).contains(value) { return 100 }
        return nil
    }

    private func readValue(_ property: MijiaProperty, _ raw: Any?) -> Double? {
        if property.isSwitch, let value = number(raw), (0...1).contains(value) { return Double(value) }
        return property.decode(raw)
    }

    private func observe(_ d: Device, _ p: MijiaProperty, _ row: JSON, _ elapsed: Duration) {
        let line = p.line, code = number(row["code"])
        let ok = code == 0 && readValue(p, row["value"]) != nil
        d.invalid[line] = [-704002000,-704220008,-704220043].contains(code ?? 0) ?
            (d.invalid[line] ?? 0) + 1 : 0
        if code == -704083036 {
            d.timeoutCount[line] = 1
            d.readDue[line] = clock.now + .seconds(60)
            d.split.insert(line)
            return
        }
        if ok && d.timeoutCount.removeValue(forKey: line) != nil {
            d.readDue[line] = nil
            d.split.remove(line)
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
    private func match(_ rows: [JSON], _ did: String, _ service: Int, _ field: Int, allowCache: Bool = false) -> JSON? {
        let found = rows.filter { (try? identifier($0["did"])) == did &&
                                  number($0["siid"]) == service && number($0["piid"]) == field }
        guard found.count == 1, let row = found.first else { return nil }
        if let src = row["datasource"], !(0...(allowCache ? 3 : 2)).contains(number(src) ?? -1) { return nil }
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
        guard !d.unavailableReadings.contains(line), let reading = d.readings[line],
              reading.when.duration(to: clock.now) <= .seconds(10) else { return nil }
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
            if value == 0 { return d.readings[815]?.value == 1 }
            return fresh(d,815) != nil && !d.denied.contains(809) && fresh(d,809) == 1
        case 813: return !d.denied.contains(812) && fresh(d,812) == 1
        case 817: return !d.denied.contains(809) && fresh(d,809) == 1
        case 1021: guard fresh(d,1015) == 2 else { return false }
        default: break
        }
        guard let power = d.fields.first(where:{ $0.isPower && $0.readable }),
              power != p, !p.isStop(value), !power.isPlugPower, !power.wall else { return true }
        return d.value(power) != 0
    }

    private func admitted(_ d: Device, _ p: MijiaProperty, _ value: Double, allowUnknownMode: Bool,
                          allowMissingSwitch: Bool = false) -> Bool {
        guard owner?.state.canBrowseRows == true, devices[d.target.identity.did] === d, !d.offline, !d.blocked, !d.denied.contains(p.line),
              p.line != 685, p.accepts(value), d.field(p.line) == p, d.name(p) != nil,
              synthetic || d.target.permits(p,value) else { return false }
        if Self.isCurtainLine(p.line) {
            if p.line == 946 && d.position == nil { return false }
            return true
        }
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
        if p.readable && d.value(p) == nil && !(allowMissingSwitch && p.isSwitch) { return false }
        if let mode = p.modeLine, !(p.isPower && value == 0), fresh(d,mode) == nil {
            guard allowUnknownMode, p.requirement(value,mode:nil,critical:false) == .confirm else { return false }
        }
        return prerequisites(d,p,value)
    }
    private func intent(_ d: Device, _ p: MijiaProperty, _ value: Double, allowMissingSwitch: Bool = false) -> MijiaPrompt? {
        guard admitted(d,p,value,allowUnknownMode:true,allowMissingSwitch:allowMissingSwitch), valid(d) != nil else { return nil }
        let mode = p.modeLine.flatMap { fresh(d,$0) }
        let risk = p.requirement(value,mode:mode,critical:d.critical.contains(p.line))
        let current = d.readings[p.line]?.value
        guard Self.isCurtainLine(p.line) || p.oneShot || current != value || (d.unknown && p.canStopUnknown && value == 0) else { return nil }
        return MijiaPrompt(target:d.target,property:p,value:value,risk:risk,mode:mode,original:current)
    }

    // Two distinct explicit edits keep separate single-target receipts. Nothing
    // survives a changed scope, rejection, timeout, or an authorization prompt.
    private func flushDirectDraft(_ d: Device, before next: MijiaPrompt) -> Bool {
        guard d.pending == nil, let draft = d.draft, draft.line != next.property.line,
              draft.risk == .direct, next.risk == .direct,
              !next.property.isHeaterPower, let p = d.field(draft.line),
              var earlier = intent(d,p,draft.value),
              earlier.mode == draft.mode, earlier.risk == .direct else { return false }
        earlier.allowsReadingChange = !p.isSwitch && !p.isAction && !p.isTime
        guard earlier.allowsReadingChange || earlier.original == draft.original else { return false }
        discardDraft(for:d.target.identity)
        launch(earlier,d)
        if d.sent != nil { d.following = next }
        return true
    }
    func stage(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard var request = intent(d,p,value) else { discardDraft(for: d.target.identity); return }
        request.allowsReadingChange = request.risk == .direct && !p.isSwitch && !p.isAction && !p.isTime
        if flushDirectDraft(d,before:request) { return }
        d.draftTask?.cancel()
        let draft = Draft(line:p.line,value:value,mode:request.mode,original:request.original,risk:request.risk)
        d.draft = draft
        changed()
        d.draftTask = Task { [weak self, weak d] in
            guard let self, let d else { return }
            #if !os(iOS)
            defer { syntheticDraftFinished?() }
            #endif
            do {
                #if !os(iOS)
                if let syntheticDraftDelay { try await syntheticDraftDelay() }
                else { try await delay(request.risk == .direct ? 500 : 800) }
                #else
                try await delay(request.risk == .direct ? 500 : 800)
                #endif
            } catch { return }
            guard d.draft?.id == draft.id else { return }
            d.draft = nil
            if unchanged(request,d) { submitIntent(request,d) }
            changed()
        }
    }

    func tapButton(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        if (1239...1247).contains(p.line), d.target.identity.model == "xiaomi.tv.v1" {
            guard d.keys.count < 5, let proof = intent(d,p,value), proof.risk == .direct else { return }
            if !(1243...1246).contains(p.line) {
                let tail = d.keys.last?.property.line ?? d.pending?.line
                guard tail != p.line else { return }
                if let (grant,line,_,when) = lastTap, grant == d.target.identity, line == p.line,
                   when.duration(to:clock.now) < .milliseconds(400) { return }
            }
            lastTap = (d.target.identity,p.line,value,clock.now)
            if d.pending == nil { launch(proof,d) }
            else { d.keys.append(proof); changed() }
            return
        }
        guard intent(d,p,value) != nil else { return }
        if let (grant,line,previous,when) = lastTap, grant == d.target.identity,
           line == p.line, value == previous, when.duration(to:clock.now) < .milliseconds(400) { return }
        lastTap = (d.target.identity,p.line,value,clock.now)
        requestValue(d,p,value)
    }
    func requestValue(_ d: Device, _ p: MijiaProperty, _ value: Double) {
        guard let request = intent(d,p,value) else { return }
        submitIntent(request,d)
    }
    #if targetEnvironment(simulator)
    func requestValue(_ d: Device, _ p: MijiaProperty, _ value: Double, curtainAttempt: MijiaCurtainTrace.Attempt?) {
        guard var request = intent(d,p,value) else { return }
        request.curtainAttempt = curtainAttempt
        submitIntent(request,d)
    }
    #endif

    private func submitIntent(_ request: MijiaPrompt, _ d: Device) {
        let p = request.property
        if Self.isCurtainLine(p.line), d.sent != nil, !p.isStop(request.value) {
            discardDraft(for: d.target.identity)
            d.following = request
            changed()
            return
        }
        if flushDirectDraft(d,before:request) { return }
        discardDraft(for: d.target.identity)
        if request.risk == .direct { sendOrQueue(request,d) }
        else { prompt = request; changed() }
    }
    func beginHold(_ proof: MijiaPrompt) {
        guard proof.id == prompt?.id, proof.risk == .hold else { return }
        holdStart = (proof.id, clock.now)
    }
    func cancelHold(_ proof: MijiaPrompt) {
        if holdStart?.0 == proof.id { holdStart = nil }
    }
    func cancelPrompt() { holdStart = nil; prompt = nil; changed() }
    func authorize(_ proof: MijiaPrompt) {
        if proof.risk == .hold {
            guard let start = holdStart, start.0 == proof.id else { return }
            holdStart = nil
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
        if unchanged(proof,d) { sendOrQueue(proof,d) }
        changed()
    }
    private func unchanged(_ proof: MijiaPrompt, _ d: Device) -> Bool {
        guard let next = intent(d,proof.property,proof.value,allowMissingSwitch:proof.allowsMissingSwitch) else { return false }
        return next.target == proof.target && next.risk == proof.risk && next.mode == proof.mode &&
            (proof.allowsReadingChange || next.original == proof.original)
    }

    private func sendOrQueue(_ proof: MijiaPrompt, _ d: Device) {
        let p = proof.property
        if p.oneShot && (d.pending?.line == p.line || d.queued.contains { $0.0.property.line == p.line }) { return }
        if p.line == 1232 { d.keys.removeAll() }
        if d.pending == nil || Self.isCurtainLine(p.line) || p.isStop(proof.value) ||
            (p.isHeaterPower && proof.value == 0) {
            launch(proof,d)
            return
        }
        if p.line == 1232 {
            d.queued.insert((proof,.now), at:0)
            changed()
            return
        }
        var queued = proof
        if p.readable && queued.mode == nil { queued.allowsReadingChange = true }
        if let index = d.queued.firstIndex(where: { $0.0.property.line == p.line }) {
            d.queued[index] = (queued,.now)
        } else {
            d.queued.append((queued,.now))
        }
        changed()
    }

    private func sendNext(_ d: Device) {
        guard d.pending == nil, valid(d) != nil else { return }
        if !d.keys.isEmpty {
            let key = d.keys.removeFirst()
            if unchanged(key,d) { launch(key,d) }
            else {
                d.keys.removeAll()
                notify("没成功")
            }
            return
        }
        while !d.queued.isEmpty {
            let (proof, when) = d.queued.removeFirst()
            if when.duration(to:.now) <= .seconds(7.5) && unchanged(proof,d) {
                launch(proof,d)
                return
            }
        }
    }

    private func launch(_ proof: MijiaPrompt, _ d: Device) {
        guard let transport, let session = valid(d), unchanged(proof,d) else { return }
        let p = proof.property, value = proof.value
        d.cancelUnknownSwitchRead(p.line)
        let curtain = Self.isCurtainLine(p.line)
        let stopping = p.isHeaterPower && value == 0
        let original = proof.allowsReadingChange ? d.readings[p.line]?.value : proof.original
        let record = MijiaPending(spec:d.target.spec,line:p.line,value:value,previous:original)
        if curtain || stopping {
            if let id = d.curtainReceiptID {
                verifyingWrites[id] = nil
                d.curtainReceiptID = nil
            }
            d.curtainTask?.cancel()
            d.curtainTask = nil
            if let previous = d.sent {
                launches.removeValue(forKey: previous)?.task.cancel()
                deferredWrites.removeValue(forKey: previous)?.launch.task.cancel()
                running.remove(previous)
            }
            if curtain {
                d.curtainMotorActive = p.line == 945 && value != 0
                if p.line == 946 { d.requestedPosition = Int(value) }
                else if d.curtainMotorActive, let endpoint = curtainOpenEndpoint(d) {
                    d.requestedPosition = value == 1 ? endpoint : 100 - endpoint
                } else { d.requestedPosition = nil }
            }
        }
        d.following = nil
        let token = record.id
        d.pending = record
        d.unknown = false
        d.checking = false
        d.failure = false
        if stopping { d.confirmedOffFailure = false; d.observedOn = false }
        d.slow = false
        d.revision += 1
        d.sent = token
        running.insert(token)
        var request: MijiaControl.RequestScope?
        let delivery = MijiaDelivery(d.target,p,value) { [weak self, weak d] offered in
            guard let self, let d, self.valid(d) == offered, d.sent == token, d.pending == record,
                  self.synthetic || d.target.permits(p,value),
                  !d.blocked, !d.offline,
                  !d.denied.contains(p.line), d.name(p) != nil, d.field(p.line) == p else { return false }
            if p.readable && !curtain && !proof.allowsReadingChange && d.readings[p.line]?.value != proof.original { return false }
            if let modeLine = p.modeLine, self.fresh(d,modeLine) != proof.mode { return false }
            guard self.prerequisites(d,p,value) else { return false }
            request = self.owner?.requestScope(offered)
            return true
        }
        #if targetEnvironment(simulator)
        delivery.curtainAttempt = proof.curtainAttempt
        #endif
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
        let task = Task { [weak self,weak d,record] in
            guard let self else { return }
            guard let d else {
                running.remove(token)
                launches[token] = nil
                return
            }
            let result: MijiaWriteResult
            var accountRejection: MijiaVault.RejectionCandidate?
            var isolation: MijiaFailure?
            do {
                guard let owner else { throw MijiaFailure.unsafe }
                (result, accountRejection) = try await owner.submitAuthorized(delivery, via: transport, session: session,
                                                          did: d.target.identity.did, property: p)
            } catch MijiaFailure.auth { result = .unauthorized }
              catch MijiaFailure.limited { result = .limited }
              catch MijiaFailure.forbidden {
                  result = .denied
                  isolation = .forbidden
              }
              catch MijiaFailure.rejected {
                  result = .failed
                  isolation = .rejected
              }
              catch MijiaFailure.unsafe {
                if !delivery.didEncode && self.valid(d) == nil && !curtain {
                    self.discardUnsentOperation(d.target, record: record)
                }
                result = delivery.didEncode ? .redirected : .failed
                if delivery.didEncode { isolation = .unsafe }
              }
              catch MijiaFailure.disconnected { result = .unknown }
              catch {
                  result = .unknown
                  isolation = error as? MijiaFailure ?? .unexpectedResponse
              }
            let needsIsolation = delivery.didEncode && isolation != nil
            let conflictingRefusal = accountRejection != nil && result == .unknown
            let settlementIsolation = needsIsolation ? isolation : (conflictingRefusal ? .auth : nil)
            let applied = settled(result,d,token,isolation:settlementIsolation,scope:request,
                                  deferResuming:needsIsolation || conflictingRefusal)
            if let accountRejection {
                owner?.receiveAccountRejection(accountRejection)
                if conflictingRefusal && applied { notify(Self.noReplyNotice) }
            }
            if needsIsolation, let isolation {
                owner?.receiveIsolation(isolation,from:request)
                if applied { notify(result == .unknown || result == .redirected ? Self.noReplyNotice : "没成功") }
                resumeDeferredWrites()
            }
            #if !os(iOS)
            syntheticReceiptSettled?(p.line)
            #endif
        }
        launches[token] = Launch(task: task, delivery: delivery, record: record, device: d)
    }

    // A scoped delivery rejected before encoding cannot have reached the
    // transport. Clear only its exact journal entry and preserve any older uncertainty.
    private func discardUnsentOperation(_ target: MijiaCommandTarget, record: MijiaPending) {
        if let current = devices[target.identity.did], current.target == target, current.pending?.id == record.id {
            current.sent = nil
            current.following = nil
            finish(current)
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

    private func resumeDeferredWrites(inventoryConfirmed: Bool = false) {
        for (id, entry) in deferredWrites {
            guard owner?.readContext() != nil else { return }
            let launch = entry.launch
            let target = launch.delivery.target
            let record = launch.record
            guard let d = devices[target.identity.did], d.target.identity == target.identity,
                  d.target.spec == target.spec, valid(d) != nil, !d.blocked,
                  d.sent == nil || d.sent == id,
                  d.pending == nil || d.pending?.id == id else {
                if inventoryConfirmed {
                    deferredWrites.removeValue(forKey:id)?.launch.task.cancel()
                }
                continue
            }
            if d.sent != id, let display = entry.curtainDisplay {
                d.curtainMotorActive = display.motor
                d.requestedPosition = display.target
            }
            d.pending = record
            d.sent = id
            d.unknown = false
            guard let receipt = entry.receipt else { continue }
            deferredWrites.removeValue(forKey:id)
            launches[id] = Launch(task: launch.task, delivery: launch.delivery, record: record, device: d)
            running.insert(id)
            // A previous session cannot change the authorization of the new session.
            let result = entry.crossedRenewal && receipt.result == .unauthorized ? .failed : receipt.result
            let applied = settled(result,d,id,isolation:receipt.isolation,
                                  scope:receipt.scope,resumedAfterRenewal:entry.crossedRenewal,
                                  curtainSettlement:entry.curtain)
            if applied, receipt.isolation != nil {
                notify(result == .unknown || result == .redirected ? Self.noReplyNotice : "没成功")
            }
        }
    }

    @discardableResult
    private func settled(_ received: MijiaWriteResult, _ d: Device, _ id: UUID, isolation: MijiaFailure? = nil,
                         scope: MijiaControl.RequestScope? = nil, resumedAfterRenewal: Bool = false,
                         deferResuming: Bool = false, curtainSettlement: CurtainSettlement? = nil) -> Bool {
        if let entry = deferredWrites[id] {
            if entry.receipt == nil {
                deferredWrites[id]?.receipt = (received, isolation, scope)
                if !deferResuming { resumeDeferredWrites() }
            }
            return false
        }
        guard running.remove(id) != nil else { return false }
        let completedLaunch = launches.removeValue(forKey:id)
        guard valid(d) != nil else {
            if devices[d.target.identity.did] === d && d.sent == id {
                d.sent = nil
                d.following = nil
                d.blocked = true
                if let p = d.pending, Self.isCurtainLine(p.line) {
                    d.pending = nil
                    d.blocked = false
                    d.requestedPosition = nil
                    changed()
                } else { finish(d) }
            }
            return false
        }
        guard d.sent == id, let record = d.pending, record.id == id, let p = d.field(record.line) else { return false }
        let result: MijiaWriteResult
        if [MijiaWriteResult.unauthorized, .denied, .offline].contains(received) &&
            owner?.recognizes(scope) != true {
            result = .failed
        } else {
            result = received
        }
        d.sent = nil
        let hadKeys = !d.keys.isEmpty
        if result != .success && !(p.readable && (result == .accepted || result == .unknown) && isolation == nil) {
            d.keys.removeAll()
        }
        let next = result == .redirected || isolation != nil ? nil : d.following
        d.following = nil
        if Self.isCurtainLine(p.line) {
            d.pending = nil
            d.slow = false
            let pause = p.line == 684 || (p.line == 945 && record.value == 0)
            switch result {
            case .success, .accepted:
                if !d.isPositionCurtain { notify("已发送") }
            case .unknown, .redirected:
                if isolation == nil && (result == .redirected || !d.isPositionCurtain || pause) {
                    notify(Self.noReplyNotice)
                }
            case .failed, .denied, .offline, .unauthorized, .limited:
                if result == .denied { d.denied.insert(p.line) }
                if result == .offline { d.offline = true }
                if result == .unauthorized { owner?.commandFailure(.auth) }
                if result == .limited { owner?.commandFailure(.limited) }
                if isolation == nil { notify("没成功") }
            }
            if let next, unchanged(next, d) {
                launch(next, d)
            } else if d.isPositionCurtain {
                let opening = p.line == 945 && record.value == 1 &&
                              (result == .success || result == .accepted)
                let unconfirmed = isolation == nil && !pause &&
                                  (result == .accepted || result == .unknown)
                if result != .success && !unconfirmed { d.requestedPosition = nil }
                let settlement = unconfirmed ? curtainSettlement ??
                    CurtainSettlement(waiting: true, deadline: clock.now.advanced(by: duration(10500))) : nil
                if let settlement, let completedLaunch {
                    d.curtainReceiptID = id
                    verifyingWrites[id] = DeferredWrite(launch: completedLaunch, crossedRenewal: resumedAfterRenewal,
                        receipt: (result, isolation, scope), curtain: settlement)
                }
                trackCurtain(d, openingFrom: opening ? d.position : nil, afterWrite: true,
                             unconfirmed: unconfirmed ? record : nil, resuming: settlement)
            }
            changed()
            return true
        }
        func verifyWithReceipt(first: Int) {
            if let completedLaunch {
                verifyingWrites[id] = DeferredWrite(launch: completedLaunch, crossedRenewal: resumedAfterRenewal,
                                                    receipt: (result, isolation, scope))
            }
            verify(d,p,record,first:first)
        }
        let close = p.isHeaterPower && record.value == 0
        switch result {
        case .failed, .denied, .offline, .unauthorized, .limited:
            if result == .denied { d.denied.insert(p.line) }
            if result == .offline { d.offline = true }
            d.failure = true
            if close { d.confirmedOffFailure = true }
            finish(d)
            if isolation == nil { notify("没成功") }
            if result == .unauthorized { owner?.commandFailure(.auth) }
            if result == .limited { owner?.commandFailure(.limited) }
        case .success:
            if !p.readable || p.isPulse {
                finish(d)
                if p.feedback == .remote || p.feedback == .media {
                    announce(d,(d.name(p) ?? p.label) + "已发送")
                } else { notify("已发送") }
            } else if p.needsMatch(record.value) || p.line == 1235 || !d.keys.isEmpty {
                verifyWithReceipt(first:800)
            } else {
                announce(d,(p.isPower ? "" : d.name(p) ?? p.label) + (p.isSwitch ? "已" : "") + p.display(record.value))
                d.display[p.line] = record.value
                d.quietUntil[p.line] = quietDeadline()
                d.readings[p.line] = nil
                finish(d)
                if !d.blocked { verify(d,p,record,first:800,quiet:true) }
            }
            if let next { d.queued.append((next,.now)) }
        case .redirected:
            finish(d)
            if isolation == nil { notify(Self.noReplyNotice) }
        case .accepted, .unknown:
            if isolation != nil || (result == .unknown && resumedAfterRenewal) {
                finish(d)
                if isolation == nil { notify(Self.noReplyNotice) }
            } else if p.feedback != .ask {
                finish(d)
                if p.feedback != .remote || hadKeys || (1239...1247).contains(p.line) { notify(Self.noReplyNotice) }
            } else if !p.readable || (p.oneShot && p.line != 1383) {
                finish(d)
                notify(Self.noReplyNotice)
            }
            else { verifyWithReceipt(first:1200) }
        }
        if isolation == nil && result != .unauthorized {
            if d.pending == nil, let next, result != .success, unchanged(next,d) { launch(next,d) }
            sendNext(d)
        }
        changed()
        return true
    }

    private func finish(_ d: Device) {
        if let id = d.pending?.id { verifyingWrites[id] = nil }
        d.pending = nil
        d.unknown = false
        d.checking = false
        d.slow = false
        d.revision += 1
        changed()
    }

    private func readBack(_ d: Device, _ p: MijiaProperty, revision: Int, defaultSource: Bool = false,
                          explicitSwitchRead: UUID? = nil) async -> Double? {
        func current() -> Bool {
            guard !Task.isCancelled else { return false }
            if let explicitSwitchRead { return d.unknownSwitchReads[p.line] == explicitSwitchRead }
            return d.revision == revision
        }
        guard p.readable, transport != nil, let session = valid(d), !d.offline,
              !d.denied.contains(p.line), owner?.commandBackoff == false,
              current() else { return nil }
        if explicitSwitchRead == nil {
            guard d.timeoutCount[p.line] == nil, (d.invalid[p.line] ?? 0) < 2,
                  (d.readDue[p.line].map { clock.now >= $0 } ?? true),
                  running.count + reading.count < 3 else { return nil }
        }
        let slot = UUID()
        reading.insert(slot)
        defer { reading.remove(slot) }
        var params: [JSON] = [["did":d.target.identity.did,"siid":p.service,"piid":p.field]]
        if p.isHeater {
            params.append(["did":d.target.identity.did,"siid":2,"piid":5])
        }
        let request = owner?.requestScope(session)
        do {
            let started = clock.now
            let payload: JSON = defaultSource ? ["params":params] : ["datasource":2,"params":params]
            let result = try await controlRead(payload, session:session)
            guard valid(d) == session, current(), let rows = result as? [JSON] else { return nil }
            if p.isHeater { recordStatus(d,rows) }
            guard let row = match(rows,d.target.identity.did,p.service,p.field) else { return nil }
            observe(d,p,row,started.duration(to:clock.now))
            let code = number(row["code"])
            if code == -704010000 { d.denied.insert(p.line) }
            if code == -704090001 || code == -704042011 { d.offline = true }
            return code == 0 ? p.decode(row["value"]) : nil
        } catch {
            if explicitSwitchRead != nil && !current() { return nil }
            if receiveReadIsolation(error,from:request) { return nil }
            if current(), valid(d) == session {
                owner?.commandFailure(error as? MijiaFailure ?? .unexpectedResponse)
            }
            return nil
        }
    }

    private func controlRead(_ payload: JSON, session: MijiaSession) async throws -> Any {
        guard let owner else { throw MijiaFailure.identity }
        return try await owner.readAuthorized(.properties, payload, session: session)
    }

    @MainActor private final class VerificationEvidence {
        var lastMismatch: Double?
    }

    private func verify(_ d: Device, _ p: MijiaProperty, _ record: MijiaPending,
                        first: Int, quiet: Bool = false) {
        let rev = d.revision
        d.checking = true
        let evidence = VerificationEvidence()
        #if !os(iOS)
        let controlledRead = syntheticVerificationStep != nil
        #else
        let controlledRead = false
        #endif
        if !controlledRead {
            Task { [weak self,weak d] in
                guard let self else { return }
                do { try await delay(10500) } catch { return }
                guard let d, d.checking, d.revision == rev, valid(d) != nil else { return }
                finishUnverified(d, p, quiet: quiet, mismatch: evidence.lastMismatch)
            }
        }
        Task { [weak self, weak d] in
            guard let self, let d else { return }
            let started = clock.now
            let offsets = [first,2500,10000]
            for ms in offsets {
                let spent = started.duration(to:clock.now).components
                let elapsed = Int(spent.seconds) * 1000 + Int(spent.attoseconds / 1_000_000_000_000_000)
                #if !os(iOS)
                let elapsedLogical = Int(Double(elapsed) / timeScale)
                #else
                let elapsedLogical = elapsed
                #endif
                #if !os(iOS)
                if let syntheticVerificationStep { await syntheticVerificationStep(ms) }
                else if ms > elapsedLogical { try? await delay(ms - elapsedLogical) }
                #else
                if ms > elapsedLogical { try? await delay(ms - elapsedLogical) }
                #endif
                guard d.revision == rev, valid(d) != nil else { return }
                var value = await readBack(d,p,revision:rev)
                if value == nil && ms == 10000 {
                    let last = await readBack(d,p,revision:rev,defaultSource:true)
                    if last == record.value { value = last }
                }
                guard d.revision == rev, valid(d) != nil else { return }
                if let value, p.matches(value,target:record.value,previous:record.previous,elapsed:started.duration(to:clock.now)) {
                    d.display[p.line] = nil
                    d.quietUntil[p.line] = nil
                    d.readings[p.line] = Reading(value:value,when:clock.now)
                    if !quiet {
                        announce(d,(p.isPower ? "" : d.name(p) ?? p.label) + (p.isSwitch ? "已" : "") + p.display(value))
                        finish(d)
                        sendNext(d)
                    }
                    else { d.checking = false; changed() }
                    return
                }
                if let value { evidence.lastMismatch = value }
                if ms == 10000, let value {
                    d.display[p.line] = nil
                    d.quietUntil[p.line] = nil
                    d.readings[p.line] = Reading(value:value,when:clock.now)
                    if quiet { d.checking = false; changed() }
                    else {
                        finish(d)
                        d.keys.removeAll()
                        notify("没成功")
                        sendNext(d)
                    }
                    return
                }
            }
            finishUnverified(d, p, quiet: quiet, mismatch: nil)
        }
    }

    private func finishUnverified(_ d: Device, _ p: MijiaProperty, quiet: Bool, mismatch: Double?) {
        if quiet {
            d.checking = false
            d.revision += 1
            changed()
        } else {
            finish(d)
            d.keys.removeAll()
            if let mismatch {
                d.display[p.line] = nil
                d.quietUntil[p.line] = nil
                d.readings[p.line] = Reading(value:mismatch,when:clock.now)
            }
            notify(mismatch == nil ? Self.noReplyNotice : "没成功")
            sendNext(d)
        }
    }

}
