#if !os(iOS)
import Foundation

@MainActor private final class PropertyCloud: MijiaSyntheticSwitchObservation {
    let fields: [MijiaProperty]
    let spec: String
    var samples = [Int:Double]()
    var calls = [(String,Int,Double)]()
    var reads = [Int]()
    var delay: [Int:Int] = [:]
    var pauseOnce = Set<Int>()
    var paused = [Int: CheckedContinuation<Void, Never>]()
    var results = [Int:Int]()
    var missing = Set<Int>()
    var frozen = Set<Int>()
    var unavailable = false
    var proof: Bool?
    var probes = 0
    var useDeviceGate = false
    var rejectedAtBoundary = 0
    var replaysBlocked = 0
    var holdTransport = false
    var transports = 0
    var devices = ["sample"]
    var twoHomes = false
    var countdownDelta = 0
    var source = 2
    var measured: Int?
    var versionOverride: String?
    var room = "7"
    var deny = false
    var requireAuthentication = false
    var split = false
    var gateway: String?
    var missingChannel = false
    var customDevices: [JSON]?
    var homeEnvelope: JSON?
    var deviceEnvelope: JSON?
    var propertyEnvelope: [JSON]?
    var omitReadMetadata = false
    var duplicate = false
    var readCode = [Int:Int]()
    var lateEffects = 0
    init(_ model: String, _ spec: String) {
        self.spec = spec
        self.fields = MijiaCatalog.fields(model:model,spec:spec) + MijiaCatalog.additional(model:model,spec:spec)
        for p in fields where p.readable {
            if p.isTime { samples[p.line] = MijiaPeriod(start:1320,end:420)!.packed; continue }
            samples[p.line] = p.isSwitch ? 1 : p.choices.first.map(Double.init) ?? p.minimum
        }
    }
    func start() async throws -> MijiaTicket { throw MijiaFailure.unsafe }
    func poll(_ url: URL) async throws -> JSON { throw MijiaFailure.unsafe }
    func exchange(_ reply: JSON, base: MijiaSession) async throws -> MijiaSession { throw MijiaFailure.unsafe }
    func renew(_ previous: MijiaSession) async throws -> MijiaSession { previous }
    func observePower() async -> Bool? { probes += 1; return proof }

    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        switch api {
        case .homes:
            if let homeEnvelope { return homeEnvelope }
            let rooms: [JSON] = [["id":"7","name":"甲"],["id":"8","name":"乙"]]
            var homes: [JSON] = [["id":"20","uid":"100","name":"房","roomlist":rooms]]
            if twoHomes { homes.append(["id":"21","uid":"100","name":"乙屋","roomlist":rooms]) }
            return ["homelist":homes]
        case .devices:
            if let deviceEnvelope { return deviceEnvelope }
            if let customDevices { return ["device_info":customDevices] }
            return ["device_info":devices.map { did -> JSON in
                var row: JSON = ["did":did,"isOnline":true,"name":"示例"+did,"room_id":room,"model":fields[0].model,
                 "spec_type":versionOverride ?? spec,"readOnly":deny,"requiresAuthentication":requireAuthentication]
                if did == "other", let gateway {
                    row["model"] = gateway
                    row["spec_type"] = MijiaCatalog.properties.first { $0.model == gateway }!.specs[0]
                }
                if split && did != "other" {
                    row["parent_id"] = "other"
                    if !missingChannel { row["channel_id"] = "1" }
                }
                return row
            }]
        case .properties:
            if let propertyEnvelope { return propertyEnvelope }
            guard let params = payload["params"] as? [JSON] else { throw MijiaFailure.invalid }
            let output: [JSON] = try params.map { input -> JSON in
                var row = input
                row["code"] = 0
                if !omitReadMetadata { row["datasource"] = source }
                row["exe_time"] = measured
                if fields[0].isHeater && number(input["piid"]) == 5 {
                    reads.append(-5)
                    row["value"] = 1
                    return row
                }
                if fields.contains(where:{ [627,685,945].contains($0.line) }),
                   number(input["siid"]) == 2, fields.first(where:{ !$0.isAction && $0.service == 2 && $0.field == number(input["piid"]) }) == nil {
                    row["value"] = 37
                    return row
                }
                guard let p = fields.first(where: { !$0.isAction && $0.service == number(input["siid"]) && $0.field == number(input["piid"]) }),
                      p.readable else { preconditionFailure("GET of undeclared or write-only key") }
                reads.append(p.line)
                row["code"] = readCode[p.line] ?? 0
                if let v = samples[p.line], !missing.contains(p.line) {
                    if [445,480,517,1260,1285].contains(p.line) { row["value"] = Int(v) }
                    else if p.line == 1360 && v == 3 { row["value"] = 3 }
                    else { row["value"] = try p.wireValue(v) }
                }
                return row
            }
            return duplicate ? output + output : output
        }
    }

    func submit(_ request: MijiaDelivery, session: MijiaSession) async throws -> JSON {
        transports += 1
        // This transport deliberately ignores cancellation until it reaches the last gate.
        while holdTransport { await Task.yield() }
        let body: JSON
        do { body = try useDeviceGate ? request.consume(session) : request.consumeSynthetic(session) }
        catch { rejectedAtBoundary += 1; throw error }
        do { _ = try request.consumeSynthetic(session); preconditionFailure("delivery reused") }
        catch { replaysBlocked += 1 }
        if request.isAction {
            guard body.count == 1, var row = body["params"] as? JSON, row.count == 3,
                  let did = row["did"] as? String, devices.contains(did),
                  let p = fields.first(where: { $0.isAction && $0.inputIDs == [] &&
                      $0.service == number(row["siid"]) && $0.field == number(row["aiid"]) }) else {
                throw MijiaFailure.invalid
            }
            calls.append((did,p.line,0))
            if pauseOnce.remove(p.line) != nil {
                await withCheckedContinuation { paused[p.line] = $0 }
            }
            if unavailable { throw MijiaFailure.disconnected }
            row["code"] = results[p.line] ?? 0
            return ["code":0,"result":row]
        }
        if let items = body["params"] as? [JSON], var row = items.first, let wire = row.removeValue(forKey:"value") as? String {
            guard items.count == 1, body.count == 1, row.count == 3, let did = row["did"] as? String,
                  devices.contains(did), let period = MijiaPeriod(reading:wire),
                  let p = fields.first(where:{ $0.isTime && $0.service == number(row["siid"]) && $0.field == number(row["piid"]) }) else {
                throw MijiaFailure.invalid
            }
            calls.append((did,p.line,period.packed))
            samples[p.line] = period.packed
            row["code"] = results[p.line] ?? 0
            return ["code":0,"result":row]
        }
        guard body.count == 1, let params = body["params"] as? [JSON], params.count == 1,
              var row = params.first, row.count == 4, let did = row["did"] as? String, devices.contains(did),
              let p = fields.first(where:{ !$0.isAction && $0.service == number(row["siid"]) && $0.field == number(row["piid"]) }),
              let raw = row.removeValue(forKey:"value") as? NSNumber,
              (String(cString:raw.objCType) == "c") == p.isSwitch, let value = p.decode(raw)
        else { preconditionFailure("unexpected payload") }
        calls.append((did,p.line,value))
        let code = results[p.line] ?? 0
        if pauseOnce.remove(p.line) != nil {
            await withCheckedContinuation { paused[p.line] = $0 }
        }
        if let ms = delay[p.line] { try await Task.sleep(for:.milliseconds(ms)) }
        if unavailable { throw MijiaFailure.disconnected }
        if code == 0 && !frozen.contains(p.line) && p.readable {
            samples[p.line] = p.line == 1383 ? value - Double(countdownDelta) : value
            if p.isHeater { lateEffects += 1 }
        }
        row["code"] = code
        return ["code":0,"result":[row]]
    }
}

@MainActor enum PropertyChecks {
    struct Failure: Error { let message: String }
    typealias Device = MijiaCommands.Device
    private static func check(_ test: Bool, _ message: String) throws {
        if !test { throw Failure(message:message) }
    }
    private static func wait(_ label: String, _ done: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(3)
        while !done() {
            try check(ContinuousClock.now < end, label)
            try await Task.sleep(for:.milliseconds(1))
        }
    }
    private static func fixture(_ line: Int, spec: String? = nil, many: Bool = false, split: Bool = false, gateway: String? = nil)
      async throws -> (MijiaControl,PropertyCloud,Device,TestStorage) {
        let p = (MijiaCatalog.properties + MijiaCatalog.operations).first { $0.line == line }!
        let api = PropertyCloud(p.model,spec ?? p.specs[0])
        if many { api.devices.append("other") }
        api.split = split
        api.gateway = gateway
        let store = TestStorage()
        let vault = MijiaVault(store)
        try vault.logout()
        try vault.save(credentials("100"))
        let c = MijiaControl(api:api,vault:vault)
        c.commands.timeScale = 0.01
        c.attach()
        try await wait("load") { c.state.load == .loaded }
        for did in api.devices where gateway == nil || did != "other" {
            c.beginReview(did)
            guard let request = c.state.review, c.confirm(request,roomID:"7") else { throw Failure(message:"review") }
            c.cancelReview()
        }
        try await wait("read \(line)") {
            api.devices.filter { gateway == nil || $0 != "other" }.allSatisfy { id in
                guard let device = c.commands.devices[id] else { return false }
                return device.readings.count == device.controls.filter(\.readable).count
            }
        }
        return (c,api,c.commands.devices["sample"]!,store)
    }

    private static func tap(_ c: MijiaControl, _ d: Device, _ p: MijiaProperty, _ value: Double) async throws {
        c.commands.requestValue(d,p,value)
        if let prompt = c.commands.prompt {
            if prompt.risk == .hold {
                c.commands.beginHold(prompt)
                c.commands.authorize(prompt)
                try check(d.sent == nil && c.commands.prompt != nil,"hold cannot be skipped")
                c.commands.beginHold(prompt)
                try await Task.sleep(for:.milliseconds(17))
            }
            c.commands.authorize(prompt)
            c.commands.authorize(prompt)
        }
    }

    static func run() async throws {
        try check(MijiaCatalog.properties.count == 355,"property total")
        var versions = Set<String>()
        var covered = Set<Int>()
        var count = 0
        for first in MijiaCatalog.properties {
            for spec in first.specs where versions.insert(first.model + "|" + spec).inserted {
                let (c,api,d,_) = try await fixture(first.line,spec:spec)
                try check(MijiaCatalog.fields(model:first.model,spec:spec+"0").isEmpty,"no version fallback")
                for p in d.fields.sorted(by: { !$0.isPower && $1.isPower }) {
                    try check(!p.accepts(.nan) && !p.accepts(.infinity) && !p.accepts(p.maximum+1000000),
                              "bad domain \(p.line)")
                    let values: [Double]
                    if p.isSwitch { values = [0,1] }
                    else if !p.choices.isEmpty { values = p.choices.map(Double.init) }
                    else { values = [p.minimum,p.maximum] }
                    for value in values { try check(p.accepts(value),"valid domain \(p.line)") }
                    guard let value = values.first(where:{ $0 != api.samples[p.line] }) else {
                        throw Failure(message:"no distinct target \(p.line)")
                    }
                    let restricted = [921,1152,1320,1321,1322].contains(p.line)
                    let prohibited: (Double) -> Bool = { x in
                        restricted || (p.line == 1153 && x == 1) || (p.line == 948 && [2,3,4].contains(x)) || protected(p)
                    }
                    for choice in values {
                        try check(p.permitsDeviceWrite(choice) != prohibited(choice), "device boundary \(p.line)")
                    }
                    api.useDeviceGate = !prohibited(value) && p.allowsControl(value)
                    if p.line == 813 {
                        // K812 just exercised turning the lamp off. Restore a distinct
                        // known starting state for this independent brightness case.
                        api.samples[812] = 1
                        await c.commands.read(d)
                    }
                    if p.line == 1021 {
                        api.samples[1015] = 2
                        await c.commands.read(d)
                    }
                    let prior = api.calls.count
                    try await tap(c,d,p,value)
                    try await wait("write \(p.line) \(spec)") { api.calls.count > prior }
                    try await wait("ack \(p.line)") { d.pending == nil || d.unknown }
                    try check(api.calls.count == prior + 1 && api.calls.last?.1 == p.line &&
                              api.calls.last?.2 == value && !d.unknown && !d.failure,"exact write \(p.line)")
                    try check(api.replaysBlocked == api.calls.count,"single use")
                    if p.readable { try await wait("actual readback \(p.line)") { !d.checking } }
                    covered.insert(p.line)
                    count += 1
                    print("I1_PROPERTY", p.line, spec.split(separator:":")[6], "PASS")
                }
                c.detach()
            }
        }
        try check(versions.count == 72 && covered.count == 355 && count == 518,"coverage totals")
        print("PASS 355 rows, 72 exact profiles, 518 selected property/version pairs")
        try receipts()
        try await plugs()
        try await isolation()
        try await unknownResults()
        try await heater()
        try await adversarial()
        try await physicalGate()
        try await operations()
    }

    private static func receipts() throws {
        let p = MijiaCatalog.properties.first { $0.line == 167 }!
        let good: JSON = ["did":"sample","siid":2,"piid":1,"code":0]
        func parse(_ top: Any, _ rows: [JSON]) -> MijiaWriteResult {
            MijiaWriteResult.parse(["code":top,"result":rows],did:"sample",property:p)
        }
        try check(parse(0,[good]) == .success && parse(1,[good]) == .accepted, "dual response")
        try check(parse("0",[good]) == .unknown && parse(false,[good]) == .unknown &&
                  parse(0,[]) == .unknown && parse(0,[good,good]) == .unknown &&
                  parse(403,[good]) == .unknown,"malformed or contradictory")
        for (key,value) in [("siid",3 as Any),("piid",1.5),("did","other"),("code","0"),("code",-704083036)] {
            var row = good
            row[key] = value
            try check(parse(0,[row]) == .unknown,"mismatched receipt")
        }
        for (n,expected) in [(-704010000,MijiaWriteResult.denied),(-704042011,.offline),
                             (-704040003,.failed), (1,.accepted)] {
            var row = good
            row["code"] = n
            try check(parse(0,[row]) == expected,"classified item")
        }
        let mode = MijiaCatalog.properties.first { $0.line == 1360 }!
        let fan = MijiaCatalog.properties.first { $0.line == 1178 }!
        try check(mode.choices == [0,1,2] && mode.accepts(3,forWrite:false) && !mode.accepts(3) &&
                  !fan.accepts(101) && fan.decode(101) == nil && fan.accepts(100),"unapproved options")
        let ac = MijiaCatalog.properties.first { $0.line == 1163 }!
        try check(ac.accepts(26.5) && !ac.accepts(26.1) && ac.requirement(26,mode:5,critical:false) == .confirm &&
                  ac.requirement(26,mode:2,critical:false) == .direct,"temperature and current mode")
        for wall in MijiaCatalog.properties.filter(\.wall) {
            try check(wall.requirement(1,mode:nil,critical:false) == .direct &&
                wall.requirement(0,mode:nil,critical:true) == .confirm,"marked wall channel")
        }
        try check(!MijiaCatalog.properties.contains { [1190,1181,1183,1184,1201].contains($0.line) }, "scope exclusions")
        print("PASS typed domains, risk directions and strict response correlation")
    }

    private static func plugs() async throws {
        let plugs = MijiaCatalog.properties.filter(\.isPlugPower)
        try check(plugs.count == 7,"seven outlets")
        let pairs = plugs.flatMap { p in p.specs.map { (p,$0) } }
        try check(pairs.count == 11,"all outlet profiles")
        for (p,spec) in pairs {
            let (c,api,d,_) = try await fixture(p.line,spec:spec)
            // Keep the seven-profile interaction regression independent from
            // the stricter physical gate, which is exercised below on denied lines.
            api.useDeviceGate = !protected(p)
            let before = api.reads.count
            c.commands.timeScale = 0.12
            api.frozen.insert(p.line)
            c.commands.requestValue(d,p,0)
            c.commands.requestValue(d,p,0)
            try await wait("old reading") { api.calls.count == 1 && d.checking }
            try await wait("first post-off GET actually returned old state") { api.reads.count > before }
            try check(c.commands.prompt == nil && d.pending != nil && d.readings[p.line]?.value == 1,
                      "off cannot be confirmed by old value")
            api.samples[p.line] = 0
            try await wait("plug matched") { d.pending == nil }
            try check(api.calls.count == 1 && d.value(p) == 0,"off confirmed only by matching read")
            api.frozen.remove(p.line)
            c.commands.requestValue(d,p,1)
            try await wait("plug on") { api.calls.count == 2 && d.pending == nil }
            try check(c.commands.prompt == nil && api.calls.map { $0.2 } == [0,1],"direct absolute targets")
            c.detach()
        }
        print("PASS 7 outlet families (11 profiles), both directions, double tap and delayed matching off")
    }

    private static func isolation() async throws {
        let (c,api,d,store) = try await fixture(1314,many:true)
        let p = d.field(1314)!
        let second = c.commands.devices["other"]!
        api.delay[p.line] = 25
        c.commands.requestValue(d,p,0)
        c.commands.requestValue(d,p,0)
        c.commands.requestValue(second,p,0)
        try await wait("independent devices") { api.calls.count == 2 }
        try check(Set(api.calls.map { $0.0 }).count == 2 && d.sent != nil && second.sent != nil,"one lock per device")
        c.network(available:false,changed:true)
        try await Task.sleep(for:.milliseconds(40))
        try check(c.commands.devices.isEmpty && api.calls.count == 2,"disconnect discards callbacks")
        c.network(available:true,changed:true)
        try await wait("restore pending") { c.commands.devices["sample"] != nil }
        try check(api.calls.count == 2,"no automatic replay")
        c.logout()
        try check(c.commands.devices.isEmpty && c.state.page == .login,"logout clears command surface")
        let (other,cloud,device,_) = try await fixture(1314)
        cloud.holdTransport = true
        other.commands.requestValue(device,p,0)
        try await wait("handoff paused") { cloud.transports == 1 }
        other.logout()
        cloud.holdTransport = false
        try await wait("boundary rejects stale context") { cloud.rejectedAtBoundary == 1 }
        try check(cloud.calls.isEmpty && store.values["active"] == nil,"logout prevents pending send")
        let (ui,cloud2,row,storage) = try await fixture(1314)
        storage.blockedKey = "pending." + row.target.grant.uuidString
        ui.commands.requestValue(row,p,0)
        try check(row.blocked && cloud2.calls.isEmpty,"no send on journal failure")
        ui.detach()
        let (view,changed,target,_) = try await fixture(1314)
        view.commands.stage(target,target.field(1315)!,40)
        view.commands.stage(target,target.field(1315)!,50)
        try await wait("coalesced step") { changed.calls.count == 1 }
        try check(changed.calls[0].2 == 50,"final draft only")
        view.commands.stage(target,target.field(1315)!,60)
        view.commands.discardDraft(for:target.target.identity)
        try await Task.sleep(for:.milliseconds(20))
        try check(changed.calls.count == 1,"no replay of discarded draft")
        changed.room = "8"
        view.refresh()
        try await wait("scope changed") { view.commands.devices["sample"]?.target.source == "8" }
        view.commands.requestValue(target,p,0)
        try check(changed.calls.count == 1,"old room rejected")
        changed.deny = true
        view.refresh()
        try await wait("access removed") { view.commands.devices.isEmpty }
        view.detach()
        print("PASS concurrent devices, logout, scope, stale transport, journal failure, drafts and denial")
    }

    private static func unknownResults() async throws {
        let (c,api,d,_) = try await fixture(167)
        let p = d.field(167)!
        api.frozen.insert(p.line)
        c.commands.requestValue(d,p,0)
        try await wait("old value never confirms power off") { d.unknown }
        try check(api.calls.count == 1 && d.readings[167]?.value == 1,"off still unresolved")
        c.commands.answer(d,id:UUID(),yes:true)
        try check(d.unknown,"wrong answer token")
        c.commands.answer(d,id:d.pending!.id,yes:false)
        try check(d.pending == nil && api.calls.count == 1,"manual answer never resends")
        c.detach()
        let (v,b,row,_) = try await fixture(1314)
        b.results[1314] = -704010000
        v.commands.requestValue(row,row.field(1314)!,0)
        try await wait("denied") { row.denied.contains(1314) }
        try check(!v.commands.available(row,row.field(1314)!,0) && v.state.page == .home,"local denial only")
        v.detach()
        print("PASS mismatch, unknown, user answer, per-key denied")
    }

    private static func adversarial() async throws {
        let (family,api,child,_) = try await fixture(1314,many:true,split:true)
        let lamp = child.field(1314)!
        try check(lamp.decode(1) == nil && lamp.decode(true) == 1,"integer is not a boolean reading")
        api.pauseOnce.insert(lamp.line)
        family.commands.requestValue(child,lamp,0)
        try await wait("child sent") { api.paused[lamp.line] != nil }
        family.commands.requestValue(family.commands.devices["other"]!,lamp,0)
        family.beginReview("sample")
        try check(!family.canRevise(family.state.review!) && api.calls.count == 1,"shared parent lock and revoke block")
        api.paused.removeValue(forKey:lamp.line)?.resume()
        try await wait("child settled") { child.pending == nil && !child.checking }
        family.cancelReview()
        api.missingChannel = true
        family.refresh()
        // A known channel disappearing changes the binding. A new, never-channelled
        // gateway child is a different case, exercised by gatewayChildren().
        try await wait("previous channel identity retired") {
            family.state.load == .loaded && family.commands.devices["sample"] == nil &&
            family.confirmedIdentity(for:"sample") == nil
        }
        family.commands.requestValue(child,lamp,1)
        try check(api.calls.count == 1,"no stale child")
        family.detach()

        let (auth,blocked,d,_) = try await fixture(1314)
        auth.beginReview("sample")
        try check(auth.revise(auth.state.review!),"revocation starts")
        auth.commands.requestValue(d,lamp,0)
        try check(auth.reject(auth.state.review!) && blocked.calls.isEmpty,"revoked means zero calls")
        auth.detach()
        let (gate,cloud,x,_) = try await fixture(1314)
        cloud.requireAuthentication = true
        gate.refresh()
        try await wait("secondary authentication") { gate.state.load == .loaded && gate.commands.devices.isEmpty }
        gate.commands.requestValue(x,lamp,0)
        try check(cloud.calls.isEmpty,"restricted row never dispatched")
        gate.detach()

        let (ac,a,row,_) = try await fixture(1163)
        let temperature = row.field(1163)!
        a.samples[1162] = 5
        await ac.commands.read(row)
        ac.commands.requestValue(row,temperature,23)
        guard let proof = ac.commands.prompt else { throw Failure(message:"heating requires confirmation") }
        a.samples[1162] = 2
        await ac.commands.read(row)
        ac.commands.authorize(proof)
        try check(a.calls.isEmpty,"stale mode confirmation rejected")
        a.missing.insert(1162)
        await ac.commands.read(row)
        try check(!ac.commands.available(row,temperature,24),"missing mode interlock")
        ac.detach()
        let (air,fan,purifier,_) = try await fixture(1360)
        fan.samples[1360] = 3
        await air.commands.read(purifier)
        let mode = purifier.field(1360)!
        try check(purifier.value(mode) == 3 && !mode.choices.contains(3) &&
            !air.commands.available(purifier,mode,3),"None is neither an option nor a checked selection")
        air.detach()
        for key in [394,973] {
            let (ui,probe,unit,_) = try await fixture(key,many:true,split:true)
            let field = unit.field(key)!
            probe.useDeviceGate = true
            try await tap(ui,unit,field,0)
            try await wait("split alias refused") { probe.rejectedAtBoundary == 1 }
            try check(probe.calls.isEmpty && !probe.reads.isEmpty,"split device read only")
            let main = ui.commands.devices["other"]!
            try await tap(ui,main,field,0)
            try await wait("only canonical root") { probe.calls.count == 1 }
            try check(probe.calls[0].0 == "other","no duplicate parent-child execution")
            ui.detach()
        }
        print("PASS parent lock, channel loss, revoke, secondary auth, stale mode, no purifier selection")

        let (fresh,b,y,_) = try await fixture(1314)
        b.frozen.insert(1314)
        fresh.commands.timeScale = 0.25
        fresh.commands.requestValue(y,lamp,0)
        try await wait("quiet window") { y.pending == nil && !y.checking }
        await fresh.commands.read(y)
        try check(y.value(lamp) == 0 && y.readings[1314] == nil,"quiet stale poll rejected")
        fresh.detach()

        let (draft,edits,object,_) = try await fixture(1314)
        draft.commands.stage(object,object.field(1315)!,50)
        draft.commands.requestValue(object,object.field(1316)!,2)
        try await wait("explicit pair of edits") { edits.calls.count == 2 }
        try check(edits.calls.map { $0.1 } == [1315,1316],"two edits, separate single-target payloads")
        draft.detach()
        let (limited,rate,restricted,_) = try await fixture(1314)
        rate.results[1314] = 429
        limited.commands.requestValue(restricted,lamp,0)
        try await wait("backoff") { limited.commandBackoff }
        limited.commands.requestValue(restricted,lamp,0)
        try check(rate.calls.count == 1 && restricted.failure,"429 no replay")
        limited.detach()

        for reason in ["duplicate","cache","offline","missing","accepted"] {
            let (c,m,device,storage) = try await fixture(167)
            let p = device.field(167)!
            if reason == "duplicate" { m.duplicate = true }
            if reason == "cache" { m.source = 3 }
            if reason == "offline" { m.readCode[p.line] = -704090001 }
            if reason == "missing" { m.missing.insert(p.line) }
            if reason == "accepted" { m.results[p.line] = 1 }
            c.commands.requestValue(device,p,0)
            try await wait("bad verification "+reason) { device.unknown }
            try check(device.pending != nil && m.calls.count == 1,"unverified outlet cannot unlock")
            c.detach()
            if reason == "missing" {
                let reopened = MijiaControl(api:m,vault:MijiaVault(storage))
                reopened.attach()
                try await wait("cold lock restored") { reopened.commands.devices["sample"]?.unknown == true }
                let restored = reopened.commands.devices["sample"]!
                try check(reopened.commands.phase(for:restored.target.identity) == .unknown,"unresolved after restart")
                reopened.commands.requestValue(restored,p,1)
                try check(m.calls.count == 1,"restart never writes")
                reopened.detach()
            }
        }
        print("PASS old poll, direct drafts, 429, duplicate/cache/offline/missing/accepted and cold lock")
        let (safe,h,heater,_) = try await fixture(1153)
        h.useDeviceGate = true
        let before = h.reads.count
        safe.commands.requestValue(heater,heater.field(1153)!,0)
        try await wait("ordinary stop") { h.calls.count == 1 && heater.pending == nil }
        try check(h.calls[0].2 == 0 && h.reads.count == before && h.probes == 0,"ordinary heater close no power GET")
        safe.detach()
        print("PASS production consumption of synthetic close only")
        let (taps,tapCloud,light,_) = try await fixture(1314)
        taps.commands.tapSwitch(light,lamp,0)
        try await wait("immediate first response") { light.pending == nil && !light.checking }
        taps.commands.tapSwitch(light,lamp,1)
        try await Task.sleep(for:.milliseconds(20))
        try check(tapCloud.calls.count == 1 && light.value(lamp) == 0,"no second toggle on double tap")
        taps.detach()

        let (guarded,delayed,bound,slot) = try await fixture(1314)
        delayed.holdTransport = true
        guarded.commands.requestValue(bound,lamp,0)
        try await wait("old session queued") { delayed.transports == 1 }
        var newer = credentials("100")
        newer["serviceToken"] = "synthetic-rotation"
        try MijiaVault(slot).save(newer)
        delayed.holdTransport = false
        try await wait("session superseded") { delayed.rejectedAtBoundary == 1 }
        try check(delayed.calls.isEmpty,"same account changed session must not send")
        guarded.detach()
        let (moved,transport,old,accountStore) = try await fixture(1314)
        transport.holdTransport = true
        moved.commands.requestValue(old,lamp,0)
        try await wait("old account queued") { transport.transports == 1 }
        try MijiaVault(accountStore).save(credentials("200"))
        transport.holdTransport = false
        try await wait("different account") { transport.rejectedAtBoundary == 1 }
        try check(transport.calls.isEmpty,"new account blocks old device and request")
        moved.detach()
        let (preflight,blockedPost,late,_) = try await fixture(1314)
        blockedPost.holdTransport = true
        preflight.commands.requestValue(late,lamp,0)
        try await wait("deadline") { late.sent == nil }
        blockedPost.holdTransport = false
        try await wait("deferred cancellation") { blockedPost.rejectedAtBoundary == 1 }
        try check(blockedPost.calls.isEmpty,"a queued delivery that timed out is unusable")
        preflight.detach()

        let (limitedRead,reader,slow,_) = try await fixture(1314)
        reader.measured = 300
        await limitedRead.commands.read(slow)
        await limitedRead.commands.read(slow)
        let slowCount = reader.reads.count
        await limitedRead.commands.read(slow)
        try check(reader.reads.count == slowCount && !slow.readDue.isEmpty,"two slow readings back off")
        limitedRead.detach()
        let (timeout,lateRead,isolated,_) = try await fixture(1314)
        lateRead.readCode[1314] = -704083036
        await timeout.commands.read(isolated)
        let isolatedCount = lateRead.reads.count
        await timeout.commands.read(isolated)
        try check(lateRead.reads.count == isolatedCount &&
                  !timeout.commands.available(isolated,lamp,0),"timeout isolation prevents follow-on writes")
        timeout.detach()
        let (on,network,undecided,_) = try await fixture(1314)
        network.unavailable = true
        network.missing.insert(1315)
        on.commands.requestValue(undecided,undecided.field(1315)!,45)
        try await wait("brightness unknown") { undecided.unknown }
        network.unavailable = false
        on.commands.requestValue(undecided,lamp,0)
        try await wait("independent stop") { network.calls.count == 2 && undecided.unknown }
        try check(undecided.unresolved?.line == 1315 && network.calls.map { $0.1 } == [1315,1314],
                  "a stop does not silently resolve a different unknown operation")
        on.detach()
        print("PASS tap suppression, same-account rotation, switch, late handoff, slow and timeout backoff, independent stop")
    }

    private static func protected(_ p: MijiaProperty) -> Bool {
        [167,179,180,430,432,948,1071,1072,1073,1074,1075,1076,1221].contains(p.line) ||
            (851...878).contains(p.line)
    }

    private static func physicalGate() async throws {
        for model in ["chuangmi.plug.m1","xiaomi.gateway.hub1","lumi.gateway.v3","xiaomi.router.ra69",
                      "xiaomi.router.rn02","xiaomi.router.v2","xiaomi.router.r3p"] {
            try check(!MijiaDevicePolicy.permits(model:model,key:.property(3,1)) &&
                      !MijiaDevicePolicy.permits(model:model,key:.action(2,1)), "whole-unit protection")
        }
        var blocked = 0
        for p in MijiaCatalog.properties.filter(protected) {
            for spec in p.specs {
                let (ui,api,d,_) = try await fixture(p.line,spec:spec)
                api.useDeviceGate = true
                try check(!d.visible(p) && d.value(p) != nil, "read survives hidden control \(p.line)")
                let targets: [Double]
                if p.line == 948 { targets = [0,1,2,3,4,5] }
                else if p.isSwitch { targets = [0,1] }
                else { targets = [p.choices.last.map(Double.init) ?? p.maximum] }
                for value in targets {
                    if api.samples[p.line] == value {
                        api.samples[p.line] = p.isSwitch ? 1-value : p.choices.first(where:{ Double($0) != value }).map(Double.init)
                        await ui.commands.read(d)
                    }
                    let before = api.rejectedAtBoundary
                    try check(!d.target.permits(p,value),"target refused \(p.line)")
                    try await tap(ui,d,p,value)
                    try await wait("blocked send \(p.line)") { api.rejectedAtBoundary == before+1 }
                    try check(api.calls.isEmpty && d.sent == nil,"protected target emitted no requests")
                    blocked += 1
                }
                ui.detach()
            }
        }
        for gateway in ["xiaomi.gateway.hub1","lumi.gateway.v3"] {
            for n in [1314,644] {
                let (ui,api,d,_) = try await fixture(n,many:true,split:true,gateway:gateway)
                api.useDeviceGate = true
                let p = d.field(n)!
                try check(d.visible(p) && d.target.identity.parentModel == gateway, "child exemption")
                try await tap(ui,d,p,0)
                try await wait("child dispatch") { api.calls.count == 1 }
                try check(api.calls[0].0 == "sample" && api.calls[0].1 == n,"child only")
                ui.detach()
            }
        }
        for n in [168,945] {
            let (ui,api,d,_) = try await fixture(n)
            api.useDeviceGate = true
            let p = d.field(n)!
            for value: Double in n == 168 ? [0,1] : [1,0,2] {
                let before = api.calls.count
                ui.commands.requestValue(d,p,value)
                if n == 168 {
                    guard let ask=ui.commands.prompt, ask.risk == .confirm else { throw Failure(message:"USB requires explicit consent") }
                    ui.commands.authorize(ask)
                }
                try await wait("ordinary path \(n)") { api.calls.count == before+1 && d.pending == nil && !d.checking }
                try check(api.calls.last?.2 == value && d.visible(p), "ordinary channel preserved")
            }
            ui.detach()
        }
        print("PASS protection: \(blocked) refusals, zero sends; 2 gateways x 2 child kinds, USB both, curtain open/pause/close")
    }

    // Exercise all fourth-batch rows through an independently enumerated expected set.
    // A refusal is not counted as an implemented command.
    private static func operations() async throws {
        let allowed: Set<Int> = [
            212,390,393,417,418,419,447,449,450,451,452,453,456,457,458,459,462,463,466,
            482,484,485,486,487,488,491,492,494,495,498,500,501,519,520,521,522,524,526,527,530,532,534,
            589,817,827,828,993,995,1018,1019,1045,1099,1100,1111,1112,1113,1191,1202,
            1232,1233,1234,1239,1240,1241,1242,1243,1244,1245,1246,1247,
            1263,1264,1265,1266,1268,1269,1270,1272,1287,1289,1290,1291,1292,1293,
            1296,1297,1300,1302,1303,1305,1306,1361,1379,1380
        ]
        let ops = MijiaCatalog.operations
        try check(ops.count == 234 && ops.filter(\.isAction).count == 157 &&
                  Set(ops.filter(\.offered).map(\.line)) == allowed,"fourth scope")
        var exercised = 0, rejected = 0, parameterized = Set<Int>()
        for p in ops {
            for spec in p.specs {
                let tag = spec.split(separator:":")[6]
                if !allowed.contains(p.line) {
                    let api = PropertyCloud(p.model,spec)
                    api.useDeviceGate = true
                    let identity = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",did:"sample",
                                                model:p.model,parent:nil,parentModel:nil)
                    let t = MijiaCommandTarget(identity:identity,spec:spec,room:"7",source:"7",grant:UUID(),epoch:UUID())
                    if p.inputIDs?.isEmpty == false { parameterized.insert(p.line) }
                    for value in [0.0,1.0] {
                        do {
                            _ = try await api.submit(.adversarial(t,property:p,value:value),session:credentials("100"))
                            throw Failure(message:"forbidden \(p.line)")
                        } catch MijiaFailure.unsafe {}
                    }
                    try check(api.calls.isEmpty && api.rejectedAtBoundary == 2 &&
                              MijiaCatalog.additional(model:p.model,spec:spec).allSatisfy { $0.line != p.line },
                              "must be absent and refused \(p.line)")
                    rejected += 1
                    print("I1_OPERATION",p.line,tag,"DENIED")
                    continue
                }
                let (ui,api,d,_) = try await fixture(p.line,spec:spec)
                api.useDeviceGate = true
                guard d.presented.contains(p), let name = d.name(p) else { throw Failure(message:"not present \(p.line)") }
                ui.beginReview("sample")
                try check(ui.state.review?.page == .controls,"actual card required")
                let target = p.isTime ? MijiaPeriod(start:1230,end:360)!.packed :
                    (p.isRing ? 5 : Double(p.values?.last ?? 0))
                if p.risk != .direct {
                    ui.commands.requestValue(d,p,target)
                    try check(ui.commands.prompt?.risk == p.risk && api.calls.isEmpty,"cancel before dispatch")
                    ui.commands.cancelPrompt()
                }
                try await tap(ui,d,p,target)
                try await wait("operation \(p.line)") { api.calls.count == 1 && d.pending == nil && !d.checking }
                try check(api.replaysBlocked == 1 && api.calls.first?.1 == p.line &&
                          api.calls.first?.2 == target && !d.unknown && !d.failure,"single operation \(p.line)")
                if p.isRing || p.isTime || p.operation == .option {
                    try check(d.readings[p.line]?.value == target,"readback \(p.line)")
                }
                if p.feedback == .remote || p.feedback == .media {
                    try check(ui.commands.notice == nil,"silent success \(name)")
                } else if !p.readable { try check(ui.commands.notice == "已发送","sent only") }
                ui.detach()
                exercised += 1
                print("I1_OPERATION",p.line,tag,"PASS")
            }
        }
        try check(exercised + rejected == 359 && parameterized.count == 19,"fourth expanded")
        print("PASS fourth profiles",exercised,"sent",rejected,"blocked; 19 parameterized rows denied")
        try await actionEffects()
        try await cardRules()
        try await endToEndOperations()
        try await scopeAudit()
        try await splitDenials()
        try await splitBoundaries()
        try await optionalFields()
        try await homeField()
        try await diffuserHandoff()
        try await gatewayChildren()
        try await offStateRules()
    }

    private static func actionEffects() async throws {
        let p = MijiaCatalog.operations.first { $0.line == 1289 }!
        func parse(_ code:Int, _ r:JSON) -> MijiaWriteResult {
            MijiaWriteResult.parse(["code":code,"result":r],did:"sample",property:p)
        }
        let good: JSON = ["did":"sample","siid":p.service,"aiid":p.field,"code":0,"out":[Any]()]
        try check(parse(0,good) == .success && parse(1,good) == .unknown && parse(403,good) == .unknown,"strict action receipt")
        for (key,bad) in [("did","other" as Any),("aiid",0),("siid",999),("piid",1),("out",[1]),("code",1),("code",true)] {
            var row = good; row[key] = bad
            try check(parse(0,row) == .unknown,"bad action receipt \(key)")
        }
        for line in [1289,1239,1379,1296,1232,1099,993,1100,1111] {
            let (ui,api,d,_) = try await fixture(line)
            api.useDeviceGate = true
            api.pauseOnce.insert(line)
            var timer: CheckedContinuation<Void,Never>?
            ui.commands.syntheticDeadline = { _ in await withCheckedContinuation { timer = $0 } }
            let op = d.field(line)!
            try await tap(ui,d,op,0)
            try await wait("paused \(line)") { timer != nil && api.paused[line] != nil }
            ui.beginReview("sample")
            try check(!ui.canRevise(ui.state.review!),"locked in flight")
            ui.commands.requestValue(d,op,0)
            try check(api.calls.count == 1 && d.pending != nil,"duplicate in flight")
            timer?.resume()
            try await wait("watchdog \(line)") { d.sent == nil }
            if [1289,1239,1379,1296].contains(line) {
                try check(!d.unknown && d.pending == nil,"timeout released")
                let feedback = [1239,1379].contains(line) ? nil : "结果未知"
                try check(ui.commands.notice == feedback,"timeout policy")
                ui.commands.syntheticDeadline = nil
                ui.commands.requestValue(d,op,0)
                try await wait("new explicit press") { api.calls.count == 2 && d.sent == nil }
            } else {
                try check(d.unknown && !ui.canRevise(ui.state.review!),"unknown lock")
                if [993,1100,1099,1111].contains(line) {
                    let stop = [993:995,1099:1100,1111:1112][line]
                    try check(d.stopButton?.line == stop,"independent stop for \(line)")
                    if let stop {
                        ui.commands.syntheticDeadline = nil
                        ui.commands.requestValue(d,d.field(stop)!,0)
                        try await wait("stop respected") { api.calls.count == 2 && d.unknown }
                        try check(d.unresolved == op,"stop does not silently resolve previous question")
                    }
                }
                ui.commands.answer(d,id:d.pending!.id,yes:true)
            }
            let count = api.calls.count
            api.paused.removeValue(forKey:line)?.resume()
            try await Task.sleep(for:.milliseconds(20))
            try check(api.calls.count == count && d.pending == nil,"late receipt cannot replay or relock")
            ui.detach()
        }
        print("PASS action echoes, timeout release, silent remote, unknown prompt, stop, revoke and late receipt")
    }

    private static func cardRules() async throws {
        let label = MijiaDeviceName(base:"客厅音箱",suffix:"",full:"客厅音箱",duplicate:false)
        for line in [445,480,517,1260,1285] {
            let (ui,api,d,_) = try await fixture(line)
            api.samples[line] = 0
            await ui.commands.read(d)
            let minimum = [517:5,1260:1][line] ?? 0
            try check(d.rowDetail == (minimum == 0 ? "音量 0%" : nil),"model zero policy \(line)")
            if [517,1260].contains(line) {
                try check(d.readings[line] == nil && !d.field(line)!.accepts(0),"zero display cannot authorize writes")
            }
            api.missing.insert(line)
            await ui.commands.read(d)
            try check(d.rowDetail == nil,"no volume value \(line)")
            api.missing.remove(line)
            for n in [minimum,-1,101] {
                api.samples[line] = Double(n)
                await ui.commands.read(d)
                try check(d.rowDetail == (n == minimum ? "音量 \(minimum)%" : nil),"volume limits \(line)")
                if n != minimum { try check(d.readings[line] == nil,"out of range not trusted") }
            }
            ui.detach()
        }
        for line in [1153,1122] {
            for result in [0,-704040003,-704083036] {
                let (ui,api,d,_) = try await fixture(line)
                let power = d.field(line)!
                api.useDeviceGate = true
                api.pauseOnce.insert(line)
                api.results[line] = result
                var ring: CheckedContinuation<Void,Never>?
                ui.commands.syntheticRing = { await withCheckedContinuation { ring = $0 } }
                ui.commands.timeScale = 1
                try check(d.presented.map(\.line) == [line],"only close")
                ui.commands.tapSwitch(d,power,0)
                ui.commands.tapSwitch(d,power,0)
                try check(!d.slow && d.pending != nil && (line != 1153 || d.heaterDimmed),"immediate feedback")
                try await wait("ring not elapsed") { ring != nil && api.paused[line] != nil }
                try check(!d.slow && api.calls.count == 1 && ui.commands.prompt == nil,"pre-ring once")
                ring?.resume()
                try await wait("one second ring") { d.slow }
                api.paused.removeValue(forKey:line)?.resume()
                try await wait("close settlement") { d.sent == nil }
                try check(api.calls.count == 1 && d.unknown == (result == -704083036),"single stop")
                if d.unknown {
                    ui.commands.answer(d,id:d.pending!.id,yes:false)
                } else {
                    try check(ui.commands.notice == (result == 0 ? "已发送" : "没成功"),"close result")
                }
                try check(!d.heaterDimmed && api.calls.count == 1,"no retry after answering")
                ui.detach()
            }
        }
        let fields = MijiaCatalog.properties + MijiaCatalog.operations
        func item(_ n:Int) -> MijiaProperty { fields.first { $0.line == n }! }
        let question = item(1302).question(device:label,name:"闹钟铃声",value:5)
        try check(question.text == "客厅音箱闹钟铃声换成 5 号了吗？" && question.no == "没换" && question.yes == "换了","ring wording")
        let wall = MijiaDeviceName(base:"墙壁开关",suffix:"",full:"墙壁开关",duplicate:false)
        try check(item(394).question(device:wall,name:item(394).titleLabel,value:1).text == "墙壁开关左键开了吗？" &&
                  !item(394).canStopUnknown,"multi-key question")
        for n in [993,1100] {
            let question = item(n).question(device:label,name:"暂停",value:0)
            try check(question.text.hasSuffix("暂停了吗？") && question.no == "没暂停" && question.yes == "暂停了","pause wording")
        }
        let countdown = item(1383)
        try check(countdown.display(0)=="关" && countdown.display(45)=="1 分钟" && countdown.display(90)=="2 分钟" &&
                  countdown.display(28800)=="480 分钟" && countdown.next(from:2820,direction:1)==3000 &&
                  countdown.next(from:2820,direction:-1)==2400 && !countdown.allowsControl(90),"countdown conversion")
        try check(countdown.matches(597,target:600,previous:1200,elapsed:.milliseconds(2500)) &&
                  !countdown.matches(596,target:600,previous:1200,elapsed:.milliseconds(2500)) &&
                  !countdown.matches(597,target:600,previous:597,elapsed:.seconds(3)) &&
                  !countdown.matches(589,target:600,previous:1200,elapsed:.seconds(40)),"bounded countdown")
        for n in [350,1059,1161,1340] {
            let power=item(n)
            let mode = item(power.modeLine!)
            try check(power.requirement(1,mode:nil,critical:false) == .confirm,"unknown mode")
            for x in mode.choices {
                let risk:MijiaRisk = ["制热","自动"].contains(mode.display(Double(x))) ? .confirm : .direct
                try check(mode.requirement(Double(x),mode:nil,critical:false)==risk &&
                          power.requirement(1,mode:Double(x),critical:false)==risk &&
                          power.requirement(0,mode:Double(x),critical:false) == .direct,"mode policy")
            }
        }
        try check(MijiaPeriod(reading:"22:00:00-07:00:00")?.display=="22:00–07:00" &&
                  MijiaPeriod(reading:"24:00:00-07:00:00")==nil &&
                  MijiaPeriod(reading:"12:33:23-12:34:00")==nil,"period strict parsing")
        print("PASS four speaker variants + reference, heater, humidifier, AC modes, wall, ring, pause, period and timer")
    }

    private static func endToEndOperations() async throws {
        for outcome in ["exact","tick","excess","old"] {
            let (ui,api,d,_) = try await fixture(1383)
            api.useDeviceGate = true
            let timer = d.field(1383)!
            api.samples[1383] = 2820
            await ui.commands.read(d)
            ui.beginReview("sample")
            try check(api.calls.isEmpty && d.value(timer)==2820,"opening a timer sends nothing")
            if outcome == "tick" { api.countdownDelta = 1 }
            if outcome == "excess" { api.countdownDelta = 55 }
            if outcome == "old" { api.frozen.insert(1383) }
            let value = timer.next(from:2820,direction:1)
            try await tap(ui,d,timer,value)
            try await wait("countdown readback \(outcome)") { d.pending == nil || d.unknown }
            try check(api.calls.count == 1 && api.calls[0].2 == 3000 &&
                d.unknown == ["excess","old"].contains(outcome),"bounded countdown \(outcome)")
            ui.detach()
        }
        for (line,detail) in [(627,nil),(684,nil),(945,"37%")] as [(Int,String?)] {
            let (ui,_,d,_) = try await fixture(line)
            try check(d.rowDetail == detail && d.presented.contains(where:{ [628,685,946].contains($0.line) }) == (line==945),
                      "window/canvas positions")
            ui.detach()
        }
        for line in [168,191] {
            let (ui,api,d,_) = try await fixture(line)
            api.useDeviceGate = true
            let port = d.field(line)!
            for value in [0.0,1.0] {
                ui.commands.requestValue(d,port,value)
                guard let prompt = ui.commands.prompt else { throw Failure(message:"USB bypass") }
                try check(prompt.risk == .confirm && prompt.property == port,"both USB directions confirmed")
                ui.commands.authorize(prompt)
                try await wait("USB confirmed") { d.pending == nil && !d.checking }
            }
            let outlet = d.field(line==168 ? 167 : 190)!
            try check(d.visible(outlet) == (line==191) && api.calls.map { $0.2 } == [0,1],"socket grant independent of USB")
            ui.detach()
        }
        for n in [350,1059,1161,1340] {
            let (ui,api,d,_) = try await fixture(n)
            api.useDeviceGate = true
            api.samples[n] = 0
            api.missing.insert(d.field(n)!.modeLine!)
            await ui.commands.read(d)
            ui.commands.requestValue(d,d.field(n)!,1)
            try check(ui.commands.prompt?.risk == .confirm && api.calls.isEmpty,"unknown mode needs confirmation")
            ui.commands.cancelPrompt()
            ui.detach()
        }
        for scope in ["account","renew","logout","house","network","background"] {
            let (ui,api,d,store) = try await fixture(1289)
            api.useDeviceGate = true
            if scope == "house" {
                api.twoHomes = true
                ui.refresh()
                try await wait("second home") { ui.state.homes.count == 2 && ui.state.load == .loaded }
            }
            api.holdTransport = true
            ui.commands.timeScale = 1
            ui.commands.tapButton(d,d.field(1289)!,0)
            try await wait("pending action handoff") { api.transports == 1 }
            switch scope {
            case "account": try MijiaVault(store).save(credentials("200"))
            case "renew":
                var renewed = credentials("100")
                renewed["serviceToken"] = "synthetic-rotation"
                try MijiaVault(store).save(renewed)
            case "logout": ui.logout()
            case "house": ui.select(ui.state.homes.first(where:{ $0.id == "21" })!)
            case "network": ui.network(available:false,changed:true)
            default: ui.foreground(false)
            }
            api.holdTransport = false
            try await wait("stale scope \(scope)") { api.rejectedAtBoundary == 1 }
            if scope == "network" { ui.network(available:true,changed:true) }
            if scope == "background" { ui.foreground(true) }
            try await Task.sleep(for:.milliseconds(40))
            try check(api.calls.isEmpty && api.transports == 1,"scope does not trigger replay")
            ui.detach()
        }
        for line in [1289,1191] {
            let (ui,api,d,store) = try await fixture(line)
            api.useDeviceGate = true
            api.pauseOnce.insert(line)
            try await tap(ui,d,d.field(line)!,0)
            try await wait("pending before restart") { api.paused[line] != nil }
            ui.detach()
            let reopened = MijiaControl(api:api,vault:MijiaVault(store))
            reopened.attach()
            try await wait("reopen without replay") { reopened.commands.devices["sample"] != nil }
            api.paused.removeValue(forKey:line)?.resume()
            try await Task.sleep(for:.milliseconds(20))
            try check(api.calls.count == 1 && reopened.commands.devices["sample"]?.unknown == (line==1191),
                      "restart preserves resets and releases playback without repeating either")
            reopened.detach()
        }
        try check(MijiaCopy.guideSections.map { $0.0 } == ["首次核对","核对错了","重名","结果未知","热水器","插座","网关路由"],"guide sections")
        print("PASS timer wire and drift, window positions, USB both families, AC unknown-mode consent, action scopes, restart and guide")
    }

    private static func scopeAudit() async throws {
        let denied: Set<Int> = [
            167,179,180,213,215,217,253,254,255,256,260,261,262,266,267,268,284,285,320,321,
            375,404,430,432,548,583,587,588,628,630,631,632,685,851,853,856,857,860,861,862,
            867,868,869,870,871,872,874,876,878,921,947,948,949,1035,1071,1072,1073,1074,1075,
            1076,1123,1124,1125,1126,1127,1128,1129,1152,1221,1320,1321,1322,1348
        ]
        let all = MijiaCatalog.properties + MijiaCatalog.operations
        try check(Set(MijiaCatalog.properties.filter { !$0.offered }.map(\.line)) == denied,"prior permission inventory")
        try check(Set(all.map(\.line)).count == 589 && all.filter(\.offered).count == 376, "reviewed controls only")
        var stopped = 0
        for p in MijiaCatalog.properties where denied.contains(p.line) || p.line == 1122 || p.line == 1153 {
            for spec in p.specs {
                let identity = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",did:"sample",
                                            model:p.model,parent:nil,parentModel:nil)
                let t = MijiaCommandTarget(identity:identity,spec:spec,room:"7",source:"7",grant:UUID(),epoch:UUID())
                let api = PropertyCloud(p.model,spec)
                api.useDeviceGate = true
                let values:[Double] = !denied.contains(p.line) ? [1] : p.values?.map(Double.init) ?? [p.minimum,p.maximum]
                for value in values {
                    do {
                        _ = try await api.submit(.adversarial(t,property:p,value:value),session:credentials("100"))
                        throw Failure(message:"denial \(p.line)")
                    } catch MijiaFailure.unsafe {}
                    stopped += 1
                }
                try check(api.calls.isEmpty && api.rejectedAtBoundary == values.count,"forbidden channel emits zero")
            }
        }
        let reset = all.first { $0.line == 1190 }!
        try check(reset.risk == .hold && reset.inputIDs == nil && !reset.offered &&
            reset.confirmationButton(1,hold:true) == "按住重置","K1190 is a hidden hold-only write, not an action")
        let usb = all.first { $0.line == 168 }!
        let name = MijiaDeviceName(base:"插座",suffix:"",full:"插座",duplicate:false)
        try check(usb.title(device:name,name:usb.titleLabel,value:1)=="开启 USB 供电？","USB wording")
        let (tv,api,d,_) = try await fixture(1235)
        api.useDeviceGate = true
        api.unavailable = true
        api.missing.insert(1235)
        tv.commands.requestValue(d,d.field(1235)!,20)
        try await wait("unknown TV volume") { d.unknown }
        tv.commands.requestValue(d,d.field(1232)!,0)
        try check(tv.commands.prompt?.risk == .confirm && api.calls.count == 1,"TV stop must be confirmed")
        tv.commands.cancelPrompt()
        tv.detach()
        print("PASS prior hidden rows, heater and humidifier direction: \(stopped) attempts refused, zero sends; K1190 and TV confirmation")
    }

    // Each row goes through the real inventory parser, first review, a fresh
    // controller with an old receipt, and the same capability consumed by Cloud.
    private static func splitDenials() async throws {
        var leaks = 0
        for (model,line) in [("M11",394),("M60",973),("M26",655),("M27",671)] {
            let p = MijiaCatalog.properties.first { $0.line == line }!
            for form in ["parent","missing","zero","gateway"] {
                let did = "sample.s12"
                let api = PropertyCloud(p.model,p.specs[0])
                api.devices = [did]
                api.useDeviceGate = true
                var child:JSON = ["did":did,"model":p.model,"name":"示例按键","isOnline":true,
                                  "spec_type":p.specs[0]]
                let owner = form == "parent" || form == "gateway" ? "hub" : nil
                let ownerModel = owner == nil ? nil : form == "parent" ? p.model : "lumi.gateway.v3"
                if let owner { child["parent_id"] = owner }
                if form == "zero" { child["parent_id"] = 0 }
                var rows = [child]
                if let owner, let ownerModel {
                    rows.append(["did":owner,"model":ownerModel,"name":"示例主机","isOnline":true])
                }
                api.customDevices = rows
                let store = TestStorage(), vault = MijiaVault(store)
                try vault.logout()
                try vault.save(credentials("100"))
                let first = MijiaControl(api:api,vault:vault)
                first.attach()
                try await wait("split inventory") { first.state.load == .loaded }
                guard let list = first.state.inventory, let item = list.devices.first else {
                    throw Failure(message:"split record disappeared")
                }
                let opens = list.canOpenControls(item)
                first.beginReview(did)
                let reviews = first.state.review != nil
                first.detach()

                let key = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",
                                        did:did,model:p.model,parent:owner,parentModel:ownerModel)
                let grant = UUID()
                try vault.confirmations.replace([key:.init(identity:key,sourceRoom:nil,localRoom:nil,grant:grant)])
                let ui = MijiaControl(api:api,vault:MijiaVault(store))
                ui.attach()
                try await wait("split old grant") { ui.state.load == .loaded }
                ui.beginReview(did)
                let restored = ui.state.review != nil || ui.confirmedIdentity(for:did) != nil ||
                    ui.commandContext(did) != nil || ui.commands.devices[did] != nil
                let target = MijiaCommandTarget(identity:key,spec:p.specs[0],room:nil,source:nil,grant:grant,epoch:UUID())
                let permits = target.permits(p,0)
                do {
                    _ = try await api.submit(.adversarial(target,property:p,value:0),session:credentials("100"))
                } catch MijiaFailure.unsafe {}
                print("SPLIT",model,form,"open",opens,"review",reviews,"restored",restored,
                      "permits",permits,"writes",api.calls.count)
                if opens || reviews || restored || permits || !api.calls.isEmpty || api.rejectedAtBoundary != 1 {
                    leaks += 1
                }
                ui.detach()
            }
        }
        let base = MijiaCatalog.properties.first { $0.line == 809 }!
        for spec in base.specs {
            for main in [0.0,1,nil] as [Double?] {
                for current in [0.0,1,nil] as [Double?] {
                    let (ui,api,d,_) = try await fixture(809,spec:spec)
                    api.useDeviceGate = true
                    api.samples[809] = main
                    api.samples[815] = current
                    await ui.commands.read(d)
                    let target:Double = current == 1 ? 0 : 1
                    let p = d.field(815)!
                    let expected = current != nil && (target == 0 || main == 1)
                    let eligible = ui.commands.selectable(d,p,target)
                    try await tap(ui,d,p,target)
                    try await wait("K815 checked") { d.sent == nil }
                    print("K815",spec.split(separator:":")[6],"main",main ?? -1,"own",current ?? -1,
                          "eligible",eligible,"writes",api.calls.count)
                    if expected != eligible || api.calls.count != (expected ? 1:0) ||
                       api.calls.contains(where:{ $0.1 != 815 || $0.2 != target }) { leaks += 1 }
                    ui.detach()
                }
            }
        }
        try check(leaks == 0,"split or K815 policy violations: \(leaks)")
    }

    private static func splitBoundaries() async throws {
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let media = MijiaCatalog.operations.first { $0.line == 1289 }!
        let hub = "lumi.gateway.v3"
        for did in ["sample.s0","sample.s2","sample.s002","sample.s1234567890123456789012",".s1","sample.s3.s4"] {
            for p in [lamp,media] {
                let api = PropertyCloud(p.model,p.specs[0])
                api.devices = [did]
                let key = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",
                    did:did,model:p.model,parent:nil,parentModel:nil)
                let target = MijiaCommandTarget(identity:key,spec:p.specs[0],room:nil,source:nil,grant:UUID(),epoch:UUID())
                try check(target.splitReadOnly && !target.permits(p,0),"suffix cannot be a write or action")
                for gate in [true,false] {
                    api.useDeviceGate = gate
                    do {
                        _ = try await api.submit(.adversarial(target,property:p,value:0),session:credentials("100"))
                        throw Failure(message:"split bypass")
                    } catch MijiaFailure.unsafe {}
                }
                try check(api.calls.isEmpty && api.rejectedAtBoundary == 2,"even fixture encoding refuses split suffix")
            }
        }
        for did in ["sample","sample.s","sample.S1","sample.s1a","sample.s2.more","samples1","sample.s-1","sample.s+1"] {
            let api = PropertyCloud(lamp.model,lamp.specs[0])
            api.useDeviceGate = true
            api.devices = [did]
            let child: JSON = ["did":did,"name":"灯","model":lamp.model,"spec_type":lamp.specs[0],
                               "isOnline":true,"parent_id":"hub"]
            api.customDevices=[child,["did":"hub","model":hub,"isOnline":true]]
            let store=TestStorage(),vault=MijiaVault(store)
            try vault.logout()
            try vault.save(credentials("100"))
            let ui=MijiaControl(api:api,vault:vault)
            ui.attach()
            try await wait("similar inventory") { ui.state.load == .loaded }
            let list=ui.state.inventory!
            try check(list.canOpenControls(list.devices[0]),"similar, non-matching identifier hidden")
            ui.beginReview(did)
            guard let review=ui.state.review,ui.confirm(review,roomID:nil),
                  let device=ui.commands.devices[did] else {throw Failure(message:"ordinary review")}
            try await wait("ordinary read") { device.readings[lamp.line] != nil }
            ui.commands.requestValue(device,lamp,0)
            try await wait("ordinary write") { device.pending == nil && api.calls.count == 1 }
            try check(api.calls.first?.0 == did,"similar identifier must not be rewritten")
            ui.detach()
        }
        for beforeSend in [true,false] {
            let (ui,api,d,store) = try await fixture(1314)
            api.useDeviceGate = true
            ui.commands.timeScale = 1
            api.holdTransport = beforeSend
            if !beforeSend { api.pauseOnce.insert(1314) }
            ui.commands.requestValue(d,lamp,0)
            try await wait("handoff") { beforeSend ? api.transports == 1 : api.paused[1314] != nil }
            let changed: JSON = ["did":"sample.s12","name":"示例sample","model":lamp.model,
                                 "spec_type":lamp.specs[0],"room_id":"7","isOnline":true]
            api.customDevices = [changed]
            ui.refresh()
            try await wait("late scope") { ui.state.load == .loaded && ui.commands.devices.isEmpty }
            api.holdTransport = false
            if beforeSend { try await wait("pre-send route check") { api.rejectedAtBoundary == 1 } }
            else {
                api.paused.removeValue(forKey:1314)?.resume()
                try await wait("late synthetic effect") { api.samples[1314] == 0 }
            }
            ui.beginReview("sample.s12")
            let ledger = try MijiaVault(store).confirmations.read()
            try check(ui.state.review == nil && ui.commandContext("sample.s12") == nil && ledger.isEmpty &&
                      api.calls.count == (beforeSend ? 0:1) && api.calls.allSatisfy { $0.0 == "sample" } &&
                      ui.commands.notice == nil,"no inheritance, no callback leak or replay")
            ui.detach()
        }
        print("PASS split suffix: 6 patterns x property/action x two gates, 8 near-miss targets, stale handoff and late response")
    }

    private static func homeField() async throws {
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let api = PropertyCloud(lamp.model,lamp.specs[0])
        api.useDeviceGate = true
        let reader = MijiaInventoryReader(api:api,session:credentials("100"))
        let home = try await reader.homes()[0]
        func example(_ id:String, _ field:Any?) -> JSON {
            var row:JSON = ["did":id,"name":"示例"+id,"model":lamp.model,"spec_type":lamp.specs[0],
                           "isOnline":true,"room_id":"7"]
            row["home_id"] = field
            return row
        }
        let good:[(String,Any?)] = [("missing",nil),("null",NSNull()),("empty",""),("same",20),("text","20")]
        let bad:[(String,Any?)] = [("zero",0),("textZero","0"),("negative",-1),("flag",false),("yes",true),
                                  ("decimal",2.5),("spaces"," "),("letters","bad"),("array",[1]),("object",["id":20])]
        let normal = example("sample",20)
        var mismatches = 0
        for (tag,field) in good+bad+[("foreign",21),("foreignText","21")] {
            api.customDevices = [normal,example("peer",field)]
            let actual: String
            do {
                let list = try await reader.devices(in:home)
                try check(list.devices.count==2 && list.canOpenControls(list.devices[0]),"healthy sibling")
                actual = list.canOpenControls(list.devices[1]) ? "open" : "locked"
            } catch MijiaFailure.identity { actual = "foreign" }
              catch MijiaFailure.invalid { actual = "invalid" }
            let expected = tag.hasPrefix("foreign") ? "foreign" : good.contains(where:{ $0.0 == tag }) ? "open":"locked"
            if actual != expected { mismatches += 1 }
            print("HOME",tag,actual,"expected",expected)
        }
        try check(mismatches == 0,"home classifications \(mismatches)")

        let mixed = (good+bad).map { example($0.0,$0.1) } + [example("split.s12",nil)]
        api.devices = mixed.compactMap { $0["did"] as? String }
        api.customDevices = mixed
        let store = TestStorage(), vault = MijiaVault(store)
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:api,vault:vault)
        ui.attach()
        try await wait("mixed homes loaded") { ui.state.load == .loaded }
        for (id,_) in bad + [("split.s12",nil)] {
            ui.beginReview(id)
            try check(ui.state.review == nil && ui.commandContext(id) == nil &&
                      ui.commands.devices[id] == nil && ui.confirmedIdentity(for:id) == nil,"read-only invalid row")
        }
        for (id,_) in good {
            ui.beginReview(id)
            guard let review = ui.state.review,ui.confirm(review,roomID:"7"),
                  let d=ui.commands.devices[id] else { throw Failure(message:"valid home review \(id)") }
            try await wait("fresh home read") { d.readings[1314] != nil }
            let before = api.calls.count
            ui.commands.requestValue(d,lamp,d.value(lamp)==1 ? 0:1)
            try await wait("valid home write \(id)") { api.calls.count==before+1 && d.pending==nil && !d.checking }
            try check(api.calls.last?.0 == id && d.target.identity.home == "20","same target and selected home")
            ui.cancelReview()
        }
        try check(api.calls.count == good.count && api.transports == good.count,"only healthy siblings dispatched")
        ui.detach()

        for (tag,field) in [("zero",0 as Any),("malformed","bad"),("foreign",21)] {
            let (screen,cloud,device,_) = try await fixture(1314)
            screen.commands.timeScale = 1
            cloud.useDeviceGate = true
            cloud.holdTransport = true
            screen.commands.requestValue(device,lamp,0)
            try await wait("old home delivery waiting") { cloud.transports == 1 }
            cloud.customDevices = [example("healthy",nil),example("sample",field)]
            screen.refresh()
            try await wait("home eligibility refreshed") { screen.state.load != .loading }
            cloud.holdTransport = false
            try await wait("stale home denied") { cloud.rejectedAtBoundary == 1 }
            try check(cloud.calls.isEmpty && screen.commandContext("sample")==nil &&
                      screen.state.load == (tag=="foreign" ? .failed:.loaded),"recheck home before encoding")
            if tag != "foreign" {
                let list = screen.state.inventory!
                try check(list.canOpenControls(list.devices[0]) && !list.canOpenControls(list.devices[1]) &&
                          !list.devices[1].confirmed,"isolate old grant from healthy sibling")
            }
            screen.detach()
        }
        print("PASS HOME mixed fixture, five exact sends, split and bad rows locked, three held deliveries rejected")
    }

    private static func optionalFields() async throws {
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let api = PropertyCloud(lamp.model,lamp.specs[0])
        let reader = MijiaInventoryReader(api:api,session:credentials("100"))
        let home:JSON = ["id":20,"uid":100,"name":"屋"]
        let room:JSON = ["id":7,"name":"房间","dids":["sample"]]
        let item:JSON = ["did":"sample","name":"灯","spec_type":lamp.specs[0],"model":lamp.model,"isOnline":true]
        let hub:JSON = ["did":"hub","model":"lumi.gateway.v3","isOnline":true]
        var child=item
        child["parent_id"]="hub"
        func parsed(_ rows:[JSON], _ rooms:[JSON]=[]) async throws -> MijiaInventory {
            var h=home
            h["roomlist"]=rooms
            api.homeEnvelope=["homelist":[h]]
            api.deviceEnvelope=["device_info":rows]
            let homes=try await reader.homes()
            return try await reader.devices(in:homes[0])
        }
        for invalid:JSON in [[:],["homelist":NSNull()],["homelist":[["uid":100]]],
                             ["homelist":[["id":20]]],["homelist":[home],"share_home_list":NSNull()],
                             ["homelist":[home,["id":20,"uid":101]]],
                             ["homelist":[["id":20,"uid":100,"roomlist":[room,room]]]]] {
            api.homeEnvelope=invalid
            do { _ = try await reader.homes(); throw Failure(message:"bad home envelope admitted") }
            catch is MijiaFailure {}
        }
        api.homeEnvelope=["homelist":[home],"has_more":0]
        let homes=try await reader.homes()
        try check(homes.count==1 && homes[0].rooms.isEmpty,"missing rooms and shared list, zero page flag")
        for invalid:JSON in [[:],["device_info":NSNull()],["device_info":0],["device_info":[item],"has_more":1],
                             ["device_info":[item],"has_more":true,"max_did":""],
                             ["device_info":[item],"has_more":true,"max_did":"repeat"],
                             ["device_info":[item],"has_more":NSNull()]] {
            api.deviceEnvelope=invalid
            do { _ = try await reader.devices(in:homes[0]); throw Failure(message:"bad inventory envelope admitted") }
            catch is MijiaFailure {}
        }
        // Preserve the envelope rejection check for malformed required IDs
        // and positive foreign homes. Optional row fields are exercised in homeField().
        for key in ["did","home_id"] {
            let invalid: [Any] = key == "did" ? ["",NSNull(),false] : [21,"21",22]
            for value in invalid {
                var r=item; r[key]=value
                do { _ = try await parsed([r]); throw Failure(message:"invalid route field") }
                catch is MijiaFailure {}
            }
        }
        var duplicate=item; duplicate["parent_id"]="hub"
        do { _ = try await parsed([item,duplicate,hub]); throw Failure(message:"different routes share an ID") }
        catch MijiaFailure.identity {}
        let deduplicated=try await parsed([item,item])
        try check(deduplicated.devices.count==1,"identical row deduplication")
        var conflict=child; conflict["room_id"]=8
        let conflicting=try await parsed([conflict,hub],[room,["id":8,"name":"另一间"]])
        try check(!conflicting.canOpenControls(conflicting.devices[0]),"conflicting room assignment")
        for raw:Any in [NSNull(),"",0,"0"] {
            var r=item; r["parent_id"]=raw; r["room_id"]=raw
            let list=try await parsed([r])
            try check(list.devices[0].parentID==nil && list.devices[0].roomID==nil &&
                      list.canOpenControls(list.devices[0]),"normal root with absent optional metadata")
            r["did"]="other.s11"
            let split=try await parsed([r])
            try check(!split.canOpenControls(split.devices[0]),"optional parent does not unmask suffix")
        }
        for key in ["canControl","readOnly","requiresAuthentication","isOnline"] {
            for raw:Any in [NSNull(),"",0,1] {
                var r=item; r[key]=raw
                let list=try await parsed([r])
                try check(!list.canOpenControls(list.devices[0]),"ill-typed flag \(key)")
            }
        }
        for bad:Any in ["",NSNull(),0] {
            for key in ["name","spec_type","model"] {
                var r=item; r[key]=bad
                let list=try await parsed([r])
                try check(!list.canOpenControls(list.devices[0]),"invalid device metadata")
            }
        }
        // An invalid optional routing value must not poison an unrelated row.
        let validPeer:JSON = ["did":"peer","name":"另一盏灯","isOnline":true,
                         "model":lamp.model,"spec_type":lamp.specs[0],"parent_id":"hub"]
        for (field,bad) in [("channel_id","" as Any),("channel_id",false),("parent_id",false),
                            ("did",0),("did","0")] {
            var corrupt = child
            corrupt[field]=bad
            let list=try await parsed([corrupt,validPeer,hub])
            try check(!list.canOpenControls(list.devices[0]) && list.identity(list.devices[0],account:"100") == nil &&
                      list.canOpenControls(list.devices[1]),"invalid route isolated")
        }
        var unknown=child
        unknown["channel_id"]=NSNull()
        unknown["channel_name"]=" "
        unknown["button_name"]=0
        let unlabelled=try await parsed([unknown,hub],[room])
        try check(unlabelled.devices[0].part==nil && unlabelled.devices[0].channelID==nil &&
                  unlabelled.devices[0].roomID=="7" && unlabelled.canOpenControls(unlabelled.devices[0]),"room membership fallback")
        unknown["channel_name"]="甲"
        unknown["button_name"]="乙"
        unknown["channel_id"]=0
        var peer=unknown; peer["did"]="peer";peer["channel_id"]="0"
        let twins=try await parsed([unknown,peer,hub])
        try check(twins.devices[0].part==nil && twins.devices[0].channelID=="0" &&
                  !twins.canOpenControls(twins.devices[0]) && !twins.canOpenControls(twins.devices[1]),"ambiguous labels and duplicate zero channel")
        let wrongHome:JSON = ["id":21,"uid":100]
        api.homeEnvelope=["homelist":[wrongHome]]
        api.deviceEnvelope=["device_info":[["did":"sample","home_id":21]]]
        do { _ = try await reader.devices(in:homes[0]); throw Failure(message:"home mismatch") }
        catch MijiaFailure.identity {}
        let (ui,cloud,d,_) = try await fixture(809)
        let on:JSON=["did":"sample","siid":2,"piid":2,"code":0,"value":true]
        let own:JSON=["did":"sample","siid":4,"piid":1,"code":0,"value":false]
        let option=d.field(815)!
        for key in ["did","siid","piid","code","value","datasource","exe_time"] {
            for raw:Any? in [nil,NSNull(),"",0] {
                var r=on
                r[key]=raw
                cloud.propertyEnvelope=[r,own]
                await ui.commands.read(d)
                let valid = key=="exe_time" || (key=="datasource" && (raw==nil || number(raw)==0)) ||
                    (key=="code" && number(raw)==0)
                try check(ui.commands.selectable(d,option,1)==valid,"read field \(key) eligibility")
            }
        }
        cloud.propertyEnvelope=[on,on,own]
        await ui.commands.read(d)
        try check(!ui.commands.selectable(d,option,1) && cloud.calls.isEmpty,"ambiguous main reading")
        ui.detach()
        print("PASS optional fields: real envelope parsing, duplicate rows, rooms, split flags, channel zero, read metadata")
    }

    private static func diffuserHandoff() async throws {
        let base=MijiaCatalog.properties.first { $0.line == 809 }!
        for spec in base.specs {
            for change in ["off","missing","stale","denied","self","refusal","disable"] {
                let (ui,api,d,_) = try await fixture(809,spec:spec)
                api.useDeviceGate = true
                ui.commands.timeScale = 1
                let item = d.field(815)!
                let target:Double = change == "disable" ? 0 : 1
                api.samples[809] = 1
                api.samples[815] = 1-target
                await ui.commands.read(d)
                api.holdTransport = true
                ui.commands.tapSwitch(d,item,target)
                try await wait("pending K815") { api.transports == 1 }
                switch change {
                case "off": d.readings[809] = .init(value:0,when:.now)
                case "stale": d.readings[809] = .init(value:1,when:.now - .seconds(15))
                case "denied": d.denied.insert(809)
                case "self": d.readings[815] = nil
                case "refusal": api.results[815] = -704040003
                default: d.readings[809] = nil
                }
                api.holdTransport = false
                try await wait("K815 settled") { d.sent == nil }
                let delivered = ["refusal","disable"].contains(change)
                try check(api.calls.count == (delivered ? 1:0) && api.rejectedAtBoundary == (delivered ? 0:1) &&
                          api.calls.allSatisfy { $0.1 == 815 && $0.2 == target },"K815 revalidation")
                if change == "refusal" {
                    try check(ui.commands.notice == "没成功" && d.value(item) == 0,"no optimistic residue")
                }
                ui.detach()
            }
        }
        print("PASS K815 14 handoffs: main, self, lost permission, expiry, rejection and independent disable")
    }

    private static func gatewayChildren() async throws {
        for hub in ["xiaomi.gateway.hub1","lumi.gateway.v3"] {
            for n in [1314,644,945,190] {
                let p = MijiaCatalog.properties.first { $0.line == n }!
                let api = PropertyCloud(p.model,p.specs[0])
                api.useDeviceGate = true
                api.omitReadMetadata = true
                let store = TestStorage()
                let vault = MijiaVault(store)
                try vault.logout()
                try vault.save(credentials("100"))
                let parent: JSON = ["did":"hub","model":hub,"isOnline":true]
                let child: JSON = ["did":"sample","model":p.model,"name":"示例设备","isOnline":true,
                                   "spec_type":p.specs[0],"parent_id":"hub"]
                api.customDevices = [child,parent]
                let ui = MijiaControl(api:api,vault:vault)
                ui.attach()
                try await wait("gateway inventory") { ui.state.load == .loaded }
                let list = ui.state.inventory!
                let row = list.devices[0]
                try check(row.channelID == nil && list.canOpenControls(row) && !list.canOpenControls(list.devices[1]),
                          "parent not a control target")
                ui.beginReview(row.id)
                guard let card = ui.state.review, card.page == .first, ui.confirm(card,roomID:nil) else {
                    throw Failure(message:"child review without an optional route label")
                }
                try await wait("child controls") { ui.commands.devices["sample"].map { !$0.polling && $0.readings.count > 0 } == true }
                let d = ui.commands.devices["sample"]!
                try check(d.target.identity.parent == "hub" && d.target.identity.channel == nil &&
                          d.target.identity.parentModel == hub && d.visible(p),"scoped child")
                let to: Double = n == 945 ? 1 : 0
                try await tap(ui,d,p,to)
                try await wait("child write") { api.calls.count == 1 && d.pending == nil }
                try check(api.calls[0].0 == "sample" && api.calls[0].1 == n && api.calls[0].2 == to,
                          "correct endpoint and value")
                ui.detach()
                let next = MijiaControl(api:api,vault:MijiaVault(store))
                next.attach()
                try await wait("no-channel grant restored") { next.commands.devices["sample"] != nil }
                try check(next.commands.devices["sample"]?.target.grant == d.target.grant &&
                          next.commands.devices["sample"]?.target.epoch != d.target.epoch &&
                          api.calls.count == 1, "restored exact scope, no replay")
                next.detach()
                print("PASS child",hub,n,"no channel, exact target, restart")
            }
        }

        let p = MijiaCatalog.properties.first { $0.line == 1314 }!
        let api = PropertyCloud(p.model,p.specs[0])
        api.useDeviceGate = true
        let parent: JSON = ["did":"hub","model":"xiaomi.gateway.hub1","isOnline":true]
        let row: JSON = ["did":"sample","model":p.model,"name":"灯","isOnline":true,"spec_type":p.specs[0],
                         "room_id":"7","parent_id":"hub"]
        let store=TestStorage(), other = "neighbor"
        let vault=MijiaVault(store)
        try vault.logout()
        try vault.save(credentials("100"))
        api.customDevices = [row,parent]
        let ui = MijiaControl(api:api,vault:vault)
        ui.attach()
        try await wait("initial inventory") { ui.state.load == .loaded }
        func replace(_ rows: [JSON]) async throws {
            api.customDevices = rows
            ui.refresh()
            try await wait("replace inventory") { ui.state.load != .loading }
        }
        func verify() async throws -> Device {
            ui.beginReview("sample")
            guard let card = ui.state.review, card.page == .first, ui.confirm(card,roomID:"7") else {
                throw Failure(message:"review target")
            }
            ui.cancelReview()
            try await wait("initial read") { ui.commands.devices["sample"]?.readings[1314] != nil }
            return ui.commands.devices["sample"]!
        }
        let bound = try await verify()
        api.holdTransport = true
        ui.commands.requestValue(bound,p,0)
        try await wait("consumption pending") { api.transports == 1 }
        var restricted = parent
        restricted["readOnly"] = true
        try await replace([row,restricted])
        api.holdTransport = false
        try await wait("stale grant blocked") { api.rejectedAtBoundary == 1 }
        try check(api.calls.isEmpty && ui.commandContext("sample") == nil,"no write through newly restricted hub")
        for key in ["isOnline","readOnly","canControl","requiresAuthentication","model","absent"] {
            var hub = parent
            if key == "model" { hub[key] = nil }
            else { hub[key] = key == "readOnly" || key == "requiresAuthentication" }
            try await replace(key == "absent" ? [row] : [row,hub])
            guard let list=ui.state.inventory else { throw Failure(message:"missing blocked list") }
            try check(!list.canOpenControls(list.devices[0]) && ui.commandContext("sample") == nil,
                      "missing/offline/restricted parent \(key)")
        }
        try await replace([row,parent])
        let rechecked = try await verify()
        var sibling = row
        sibling["did"] = other
        try await replace([row,sibling,parent])
        ui.beginReview(other)
        try check(ui.state.review?.page == .conflict && ui.confirmedIdentity(for:other) == nil,"duplicate name not identity")
        ui.cancelReview()
        try check(ui.commandContext("sample")?.0.grant == rechecked.target.grant && ui.commandContext(other) == nil,
                  "same-name sibling cannot reuse grant")
        api.pauseOnce.insert(1314)
        ui.commands.requestValue(rechecked,p,0)
        try await wait("old reply suspended") { api.paused[1314] != nil }
        var moved = row, second = parent
        moved["parent_id"] = "next"
        second["did"] = "next"
        try await replace([moved,second])
        try check(ui.commandContext("sample") == nil && ui.confirmedIdentity(for:"sample") == nil,"new parent needs review")
        let newGrant = try await verify()
        try check(newGrant.target.grant != rechecked.target.grant,"new grant after move")
        api.paused.removeValue(forKey:1314)?.resume()
        try await Task.sleep(for:.milliseconds(30))
        try check(api.calls.count==1 && newGrant.value(p)==1 && newGrant.pending==nil,"late result dropped")
        var identified = moved
        identified["channel_id"]="port"
        try await replace([identified,second])
        try check(ui.commandContext("sample") == nil,"known channel cannot inherit unknown grant")
        _ = try await verify()
        var collision=identified
        collision["did"]=other
        try await replace([identified,collision,second])
        try check(ui.commandContext("sample")==nil && !ui.state.inventory!.canOpenControls(ui.state.inventory!.devices[0]),
                  "known channel collision")
        for key in ["model","name","isOnline","spec_type","did"] {
            var invalid = row
            invalid[key] = nil
            try await replace([invalid,parent])
            try check(ui.commandContext("sample") == nil,"missing required \(key)")
            if key == "did" { try check(ui.state.load == .failed,"cannot invent an ID") }
            else { try check(!ui.state.inventory!.canOpenControls(ui.state.inventory!.devices[0]),"no partial identity") }
        }
        for n in [394,973,1314] {
            let item=MijiaCatalog.properties.first { $0.line == n }!
            var split=row, hub=parent
            split["model"]=item.model
            split["spec_type"]=item.specs[0]
            if n==1314 { hub["model"]=item.model }
            try await replace([split,hub])
            try check(!ui.state.inventory!.canOpenControls(ui.state.inventory!.devices[0]),"read-only split \(n)")
        }
        ui.detach()
        print("PASS gateway negative routes, missing fields, same name, known collisions, parent change, late send/reply")
    }

    private static func offStateRules() async throws {
        for (power,version,lines) in [(644,0,[645,646]),(957,0,[958]),(957,1,[958,961])] {
            let spec = MijiaCatalog.properties.first { $0.line == power }!.specs[version]
            let (ui,api,d,_) = try await fixture(power,spec:spec)
            try check((d.field(961) != nil) == (power == 957 && version == 1),"indicator exact version")
            api.useDeviceGate = true
            api.samples[power] = 0
            await ui.commands.read(d)
            for n in lines {
                guard let p = d.field(n) else { throw Failure(message:"missing wall setting \(n)") }
                let target:Double = p.isSwitch ? 0 : 1
                let prior = api.calls.count
                try check(ui.commands.selectable(d,p,target),"wall off access \(n)")
                try await tap(ui,d,p,target)
                try await wait("wall setting \(n)") { api.calls.count == prior+1 && d.pending == nil && !d.checking }
                try check(api.calls.last?.1 == n && api.samples[power] == 0,"no wall power")
            }
            print("PASS wall off",power,version+1,lines)
            ui.detach()
        }
        let base = MijiaCatalog.properties.first { $0.line == 809 }!
        for spec in base.specs {
            let (ui,api,d,_) = try await fixture(809,spec:spec)
            api.useDeviceGate=true
            let all = [810,811,812,813,815,816,817,818].compactMap { d.field($0) }
            try check(all.count == (spec==base.specs.first ? 7:8) && d.field(814)==nil,"M48 version")
            var decisions=0, sent=0
            for main in [0.0,1,nil] as [Double?] {
                for light in [0.0,1,nil] as [Double?] {
                    for p in all {
                        api.samples[809]=main
                        api.samples[812]=light
                        await ui.commands.read(d)
                        let target: Double = p.isAction ? 0 : p.isSwitch ? (api.samples[p.line] == 1 ? 0:1) :
                            (api.samples[p.line] == p.maximum ? p.minimum:p.maximum)
                        let permitted = (p.line == 817 || (p.line == 815 && target == 1)) ? main == 1 :
                            (p.line == 813 ? light == 1 : (p.line != 812 || light != nil))
                        try check(ui.commands.selectable(d,p,target)==permitted,"M48 eligibility \(p.line)")
                        let before=api.calls.count
                        try await tap(ui,d,p,target)
                        if permitted {
                            try await wait("M48 send \(p.line)") { api.calls.count == before+1 && d.pending == nil && !d.checking }
                            try check(api.calls.last?.1 == p.line && api.calls.last?.2 == target,"M48 target")
                            sent += 1
                        }
                        try check(api.calls.count == before + (permitted ? 1 : 0) && api.samples[809] == main,"M48 no start")
                        decisions += 1
                    }
                }
            }
            api.samples[809]=1
            api.samples[812]=1
            for p in all where p.readable {
                api.missing.insert(p.line)
                await ui.commands.read(d)
                try check(!ui.commands.selectable(d,p,p.minimum),"requires own reading")
                api.missing.remove(p.line)
            }
            api.samples[809]=0
            await ui.commands.read(d)
            let duration=d.field(810)!, current=d.value(duration)!
            let target = current == 2 ? 6.0 : 2.0
            api.results[810] = -704040003
            let before=api.calls.count
            try await tap(ui,d,duration,target)
            try await wait("rejected") { d.failure && d.pending == nil }
            try check(ui.commands.notice == "没成功" && d.value(duration) == current && api.calls.count == before+1,"refusal rolls back")
            api.holdTransport = true
            try await tap(ui,d,d.field(813)!,api.samples[813] == 1 ? 100:1)
            try await wait("held light") { d.sent != nil }
            try check(!ui.commands.selectable(d,duration,target),"lock during pending")
            d.readings[812] = nil
            api.holdTransport=false
            try await wait("brightness rechecked") { api.rejectedAtBoundary == 1 }
            try check(!api.calls.contains(where:{ $0.1 == 809 }) && api.calls.count == before+1,"no extra writes")
            d.offline=true
            try check(!ui.commands.selectable(d,duration,target),"offline")
            d.offline=false
            d.denied.insert(810)
            try check(!ui.commands.selectable(d,duration,target),"denied")
            d.denied.remove(810)
            d.readings[810] = .init(value:current,when:.now - .seconds(15))
            try check(!ui.commands.selectable(d,duration,target),"stale")
            ui.network(available:false,changed:true)
            try check(!ui.commands.selectable(d,duration,target),"network")
            ui.detach()
            print("PASS M48",spec.split(separator:":")[6],decisions,"matrix",sent,"writes, missing, rollback, pre-send and locks")
        }
    }

    private static func heater() async throws {
        for key in [1152,1153] {
            let (c,api,d,_) = try await fixture(key)
            api.useDeviceGate = true
            try await tap(c,d,d.field(key)!,key == 1152 ? 46 : 1)
            try await wait("heater interlock") { api.rejectedAtBoundary == 1 }
            try check(api.calls.isEmpty,"device boundary must reject both targets")
            c.detach()
        }
        for scenario in ["late","close-last","timeout","failed","unknown","missing","still-on","later-write"] {
            let (c,api,d,_) = try await fixture(1152)
            let heat = d.field(1152)!, power = d.field(1153)!
            c.commands.timeScale = 0.05
            // Advance the temperature watchdog only at the declared event, never
            // by hoping that a busy CI host schedules two intervening taps in time.
            var deadline: CheckedContinuation<Void,Never>?
            c.commands.syntheticDeadline = { line in
                if line == 1152 { await withCheckedContinuation { deadline = $0 } }
                else { try? await Task.sleep(for:.milliseconds(7500)) }
            }
            api.pauseOnce.insert(1152)
            if scenario == "close-last" { api.pauseOnce.insert(1153) }
            if scenario == "failed" { api.results[1153] = -704040003 }
            if scenario == "unknown" { api.results[1153] = -704083036 }
            if scenario == "still-on" { api.proof = true }
            if scenario == "missing" { api.missing.insert(1152) }
            let readCount = api.reads.count
            try await tap(c,d,heat,46)
            try await wait("temperature dispatched") { api.calls.count == 1 && deadline != nil }
            try check(c.commands.available(d,power,0) && !c.commands.available(d,power,1) &&
                      !c.commands.available(d,heat,47),"only close allowed")
            c.commands.requestValue(d,power,0)
            c.commands.requestValue(d,power,0)
            try await wait("close dispatched") { api.calls.count == 2 }
            try check(api.calls.map { $0.1 } == [1152,1153] && api.calls[1].2 == 0 &&
                      api.reads.count == readCount && d.pending?.line == 1153,"priority stop independent of old lock")
            if !["timeout","later-write"].contains(scenario) {
                api.paused.removeValue(forKey:1152)?.resume()
                try await wait("earlier write settled") { api.lateEffects == 1 && d.superseded == nil }
            }
            deadline?.resume()
            deadline = nil
            if scenario == "close-last" {
                try check(api.reads.count == readCount && api.probes == 0 && d.sent != nil,
                          "temperature return must not bypass a still-pending close")
                api.paused.removeValue(forKey:1153)?.resume()
            }
            if scenario == "unknown" {
                try await wait("ask about close first") { d.unknown }
                try check(d.unresolved?.line == 1153 && api.probes == 0,"no premature temperature check")
                c.commands.answer(d,id:d.pending!.id,yes:true)
            }
            try await wait("close and read settled") { api.probes == 1 && (d.pending == nil || d.unknown) }
            try check(api.reads.count == readCount+2 && !api.reads.contains(1153) && api.calls.count == 2,
                      "one 2.5 and 2.2 observation; never GET 2.6")
            try check((scenario == "failed") == d.confirmedOffFailure,"close failure retained")
            try check((scenario == "still-on") == d.observedOn,"independent switch observation only")
            if scenario == "missing" {
                try check(d.unknown && d.unresolved?.line == 1152 && !c.commands.available(d,power,1),
                          "failed latching read remains unknown")
            } else if scenario == "timeout" {
                api.paused.removeValue(forKey:1152)?.resume()
                try await wait("temperature took effect after its timeout") { api.lateEffects == 1 }
                try check(api.samples[1152] == 46 && d.readings[1152]?.value == 30 && api.calls.count == 2,
                          "late physical outcome cannot be inferred from earlier read")
            } else if scenario == "later-write" {
                try await tap(c,d,heat,47)
                try await wait("newer target committed") { d.readings[1152]?.value == 47 }
                api.paused.removeValue(forKey:1152)?.resume()
                try await wait("older target took effect later") { api.lateEffects == 2 }
                try check(api.samples[1152] == 46 && d.readings[1152]?.value == 47 && api.calls.count == 3,
                          "newer state not overwritten by late callback")
            } else {
                try check(d.readings[1152]?.value == 46,"read follows the two settlements")
            }
            print("PASS heater",scenario)
            c.detach()
        }
    }
}
#endif
