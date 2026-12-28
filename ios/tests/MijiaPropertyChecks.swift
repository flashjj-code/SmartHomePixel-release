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
    var source = 2
    var measured: Int?
    var versionOverride: String?
    var room = "7"
    var deny = false
    var requireAuthentication = false
    var split = false
    var gateway: String?
    var missingChannel = false
    var duplicate = false
    var readCode = [Int:Int]()
    var lateEffects = 0
    init(_ model: String, _ spec: String) {
        self.spec = spec
        self.fields = MijiaCatalog.fields(model:model,spec:spec)
        for p in fields where p.readable {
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
            let rooms: [JSON] = [["id":"7","name":"甲"],["id":"8","name":"乙"]]
            return ["homelist":[["id":"20","uid":"100","name":"房","roomlist":rooms]]]
        case .devices:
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
            guard let params = payload["params"] as? [JSON] else { throw MijiaFailure.invalid }
            let output: [JSON] = try params.map { input -> JSON in
                var row = input
                row["code"] = 0
                row["datasource"] = source
                row["exe_time"] = measured
                if fields[0].isHeater && number(input["piid"]) == 5 {
                    reads.append(-5)
                    row["value"] = 1
                    return row
                }
                guard let p = fields.first(where: { $0.service == number(input["siid"]) && $0.field == number(input["piid"]) }),
                      p.readable else { preconditionFailure("GET of undeclared or write-only key") }
                reads.append(p.line)
                row["code"] = readCode[p.line] ?? 0
                if let v = samples[p.line], !missing.contains(p.line) {
                    if p.line == 1360 && v == 3 { row["value"] = 3 }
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
        guard body.count == 1, let params = body["params"] as? [JSON], params.count == 1,
              var row = params.first, row.count == 4, let did = row["did"] as? String, devices.contains(did),
              let p = fields.first(where:{ $0.service == number(row["siid"]) && $0.field == number(row["piid"]) }),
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
            samples[p.line] = value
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
        let p = MijiaCatalog.properties.first { $0.line == line }!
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
                return device.readings.count == device.fields.filter(\.readable).count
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
                    api.useDeviceGate = !prohibited(value)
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
        try await wait("missing channel") { family.state.load == .loaded && family.commands.devices["sample"] == nil }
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
        fresh.commands.timeScale = 0.05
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
