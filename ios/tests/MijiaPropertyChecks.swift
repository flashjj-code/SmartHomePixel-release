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
    var curtainMotion = 0
    var curtainPosition = 37
    var sensorReplies: [String: Any] = [:]
    var propertyRequests = [[JSON]]()
    var failPropertyReads = false
    var failInventory = false
    var inventoryFailure: MijiaFailure?
    var inventoryJSON: Data?
    var homesFailure: MijiaFailure?
    var bundleFailure: MijiaFailure?
    var bundleHome: Int?
    var pauseNextBundle = false
    var pausedBundle: CheckedContinuation<Void,Never>?
    var delayedBundleFaults = 0
    var nextDirectFailure: MijiaFailure?
    var pausedDirectFailure: CheckedContinuation<Void,Never>?
    var directFailureReplies = 0
    var inventoryArrival: (() -> Void)?
    var pausedInventoryResponse: CheckedContinuation<Void,Never>?
    var resumedInventoryReplies = 0
    var writeHandedOff: (() -> Void)?
    var holdInventory = false
    var holdHome: Int?
    var authHomeOnce: Int?
    var failHomeDevices: Int?
    var heldRenewal = false
    var heldRenewalAttempt: Int?
    var renewals = 0
    var renewalFailure: MijiaFailure?
    var renewalOutcomes: [MijiaFailure?] = []
    var rejectedInventorySession: MijiaSession?
    var rejectedInventoryReads = 0
    var completedRenewals = 0
    var renewedSession: MijiaSession?
    var writeFailure: MijiaFailure?
    var pauseNextEncoding = false
    var pausedEncoding: CheckedContinuation<Void,Never>?
    var writeReplyFailure: MijiaFailure?
    var resumedWriteReplies = 0
    var failHomeList = false
    var holdHomeList = false
    var pauseNextHomeReply = false
    var pausedHomeReply: CheckedContinuation<Any, Error>?
    var holdBundledRead = false
    var heldBundledReads = 0
    var directReads = 0
    var houseRequests = 0
    var deviceHouseRequests = [Int]()
    var omittedSplitRows = Set<String>()
    var lastInventoryPayload: JSON?
    var homeDevices = [Int: [JSON]]()
    var deviceProperties = [String: [MijiaProperty]]()
    var reversePropertyRows = false
    var integerSwitches = false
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
    func renew(_ previous: MijiaSession) async throws -> MijiaSession {
        renewals += 1
        let attempt = renewals
        while heldRenewal || heldRenewalAttempt == attempt { await Task.yield() }
        completedRenewals += 1
        let failure = attempt <= renewalOutcomes.count ? renewalOutcomes[attempt-1] : renewalFailure
        if let failure { throw failure }
        return renewedSession ?? previous
    }
    func observePower() async -> Bool? { probes += 1; return proof }

    private func properties(for did: String) -> [MijiaProperty] {
        if let explicit = deviceProperties[did] { return explicit }
        let rows = (customDevices ?? []) + homeDevices.values.flatMap { $0 }
        guard let row = rows.first(where: { $0["did"] as? String == did }),
              let model = row["model"] as? String, let spec = row["spec_type"] as? String else { return fields }
        return MijiaCatalog.fields(model:model,spec:spec) + MijiaCatalog.additional(model:model,spec:spec)
    }

    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        switch api {
        case .homes:
            houseRequests += 1
            if pauseNextHomeReply {
                pauseNextHomeReply = false
                return try await withCheckedThrowingContinuation { pausedHomeReply = $0 }
            }
            if session == rejectedInventorySession {
                rejectedInventoryReads += 1
                throw MijiaFailure.auth
            }
            while holdHomeList { await Task.yield() }
            if failHomeList { throw MijiaFailure.disconnected }
            if let homesFailure { throw homesFailure }
            if let homeEnvelope { return homeEnvelope }
            let rooms: [JSON] = [["id":"7","name":"甲"],["id":"8","name":"乙"]]
            var homes: [JSON] = [["id":"20","uid":"100","name":"房","roomlist":rooms]]
            if twoHomes { homes.append(["id":"21","uid":"100","name":"乙屋","roomlist":rooms]) }
            return ["homelist":homes]
        case .devices:
            lastInventoryPayload = payload
            let home = payload["home_id"] as? Int ?? 0
            deviceHouseRequests.append(home)
            if session == rejectedInventorySession {
                rejectedInventoryReads += 1
                throw MijiaFailure.auth
            }
            while holdHome == home { await Task.yield() }
            if authHomeOnce == home {
                authHomeOnce = nil
                throw MijiaFailure.auth
            }
            if failHomeDevices == home { throw MijiaFailure.disconnected }
            if let rows = homeDevices[home] { return ["device_info": rows] }
            while holdInventory { try await Task.sleep(for: .milliseconds(1)) }
            if failInventory { throw MijiaFailure.disconnected }
            if let inventoryFailure { throw inventoryFailure }
            if let inventoryJSON { return try decode(inventoryJSON) }
            if let deviceEnvelope {
                if let arrival = inventoryArrival {
                    inventoryArrival = nil
                    arrival()
                    await withCheckedContinuation { pausedInventoryResponse = $0 }
                    resumedInventoryReplies += 1
                }
                return deviceEnvelope
            }
            if let customDevices {
                let returned = payload["get_split_device"] as? Bool == false
                    ? customDevices.filter { !omittedSplitRows.contains($0["did"] as? String ?? "") }
                    : customDevices
                return ["device_info":returned]
            }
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
            propertyRequests.append(params)
            if payload["datasource"] as? Int == 2 {
                directReads += 1
                if let failure = nextDirectFailure {
                    nextDirectFailure = nil
                    await withCheckedContinuation { pausedDirectFailure = $0 }
                    directFailureReplies += 1
                    throw failure
                }
            }
            else if holdBundledRead {
                heldBundledReads += 1
                while holdBundledRead { try await Task.sleep(for:.milliseconds(1)) }
            }
            if failPropertyReads { throw MijiaFailure.disconnected }
            if payload["datasource"] == nil, let bundleFailure { throw bundleFailure }
            if payload["datasource"] == nil, pauseNextBundle {
                pauseNextBundle = false
                await withCheckedContinuation { pausedBundle = $0 }
                delayedBundleFaults += 1
                throw MijiaFailure.identity
            }
            let output: [JSON] = try params.compactMap { input -> JSON? in
                let fields = properties(for: input["did"] as? String ?? "")
                var row = input
                row["code"] = 0
                if payload["datasource"] == nil, let bundleHome { row["home_id"] = bundleHome }
                if !omitReadMetadata { row["datasource"] = source }
                row["exe_time"] = measured
                if let id = input["did"] as? String, let piid = number(input["piid"]),
                   let value = sensorReplies[id + "." + String(piid)] {
                    row["value"] = value
                    return row
                }
                if fields[0].isHeater && number(input["piid"]) == 5 {
                    reads.append(-5)
                    row["value"] = 1
                    return row
                }
                if fields.contains(where:{ [627,685,945].contains($0.line) }),
                   number(input["siid"]) == 2, fields.first(where:{ !$0.isAction && $0.service == 2 && $0.field == number(input["piid"]) }) == nil {
                    row["value"] = number(input["piid"]) == 5 ? curtainMotion : curtainPosition
                    return row
                }
                guard let p = fields.first(where: { !$0.isAction && $0.service == number(input["siid"]) && $0.field == number(input["piid"]) }),
                      p.readable else { preconditionFailure("GET of undeclared or write-only key: \(input)") }
                reads.append(p.line)
                if missing.contains(p.line) && reversePropertyRows { return nil }
                row["code"] = readCode[p.line] ?? 0
                if let v = samples[p.line], !missing.contains(p.line) {
                    if [445,480,517,1260,1285].contains(p.line) { row["value"] = Int(v) }
                    else if p.line == 1360 && v == 3 { row["value"] = 3 }
                    else if integerSwitches && p.isSwitch { row["value"] = Int(v) }
                    else { row["value"] = try p.wireValue(v) }
                }
                return row
            }
            return duplicate ? output + output : reversePropertyRows ? Array(output.reversed()) : output
        }
    }

    func submit(_ request: MijiaDelivery, session: MijiaSession) async throws -> JSON {
        transports += 1
        if pauseNextEncoding {
            pauseNextEncoding = false
            await withCheckedContinuation { pausedEncoding = $0 }
        }
        // This transport deliberately ignores cancellation until it reaches the last gate.
        while holdTransport { await Task.yield() }
        let body: JSON
        do { body = try useDeviceGate ? request.consume(session) : request.consumeSynthetic(session) }
        catch { rejectedAtBoundary += 1; throw error }
        writeHandedOff?()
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
            if let writeFailure { throw writeFailure }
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
              let p = properties(for:did).first(where:{ !$0.isAction && $0.service == number(row["siid"]) && $0.field == number(row["piid"]) }),
              let raw = row.removeValue(forKey:"value") as? NSNumber,
              (String(cString:raw.objCType) == "c") == p.isSwitch, let value = p.decode(raw)
        else { preconditionFailure("unexpected payload") }
        calls.append((did,p.line,value))
        if let writeFailure { throw writeFailure }
        let code = results[p.line] ?? 0
        if pauseOnce.remove(p.line) != nil {
            await withCheckedContinuation { paused[p.line] = $0 }
            resumedWriteReplies += 1
        }
        if let ms = delay[p.line] { try await Task.sleep(for:.milliseconds(ms)) }
        if let writeReplyFailure { throw writeReplyFailure }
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
    private final class SessionTestClock {
        var now: TimeInterval = 1_893_456_000
        var duration: TimeInterval?
        private var asleep: CheckedContinuation<Void,Never>?

        var timing: MijiaControl.SessionTiming {
            .init(now: { self.now }, sleep: { seconds in
                self.duration = seconds
                await withCheckedContinuation { self.asleep = $0 }
                try Task.checkCancellation()
            })
        }

        func wake() {
            let continuation = asleep
            asleep = nil
            duration = nil
            continuation?.resume()
        }
    }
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
    private static func fixture(_ line: Int, spec: String? = nil, many: Bool = false, split: Bool = false, gateway: String? = nil,
                                session: MijiaSession = credentials("100"),
                                sessionTiming: MijiaControl.SessionTiming = .init())
      async throws -> (MijiaControl,PropertyCloud,Device,TestStorage) {
        let p = (MijiaCatalog.properties + MijiaCatalog.operations).first { $0.line == line }!
        let api = PropertyCloud(p.model,spec ?? p.specs[0])
        if many { api.devices.append("other") }
        api.split = split
        api.gateway = gateway
        if let gateway, let gatewaySpec = MijiaCatalog.properties.first(where: { $0.model == gateway })?.specs.first {
            api.deviceProperties["other"] = MijiaCatalog.fields(model:gateway,spec:gatewaySpec) +
                MijiaCatalog.additional(model:gateway,spec:gatewaySpec)
        }
        let store = TestStorage()
        let vault = MijiaVault(store)
        try vault.logout()
        try vault.save(session)
        let c = MijiaControl(api:api,vault:vault,sessionTiming:sessionTiming)
        c.commands.timeScale = 0.01
        c.attach()
        try await wait("load") { c.state.load == .loaded }
        for did in api.devices where gateway == nil || did != "other" {
            let row = c.state.inventory!.devices.first { $0.id == did }!
            c.beginReview(did)
            try check((c.state.review?.identity.did == did) == c.canOpenControls(row),
                      "direct card capability for \(p.model) \(did)")
            c.cancelReview()
        }
        try await wait("read \(line)") {
            api.devices.filter { gateway == nil || $0 != "other" }.allSatisfy { id in
                guard let device = c.commands.devices[id] else { return false }
                return device.readings.count == device.controls.filter({ $0.readable && $0.line != 685 }).count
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

    static func livingCurtain() async throws {
        let (ui, cloud, d, storage) = try await fixture(945, many: true)
        let motor = d.field(945)!, position = d.field(946)!
        ui.commands.timeScale = 0.05
        cloud.useDeviceGate = true
        try await wait("distinct current and target") { d.position == 37 && d.readings[946]?.value == 0 }
        try check(d.shownCurtainTarget == 37 && d.rowDetail == "37%", "idle target is current position")
        cloud.pauseOnce.insert(946)
        ui.commands.requestValue(d, position, 31)
        try await wait("slider analog release") { cloud.paused[946] != nil }
        try check(cloud.calls.count == 1 && cloud.calls.last?.2 == 31 && d.position == 37, "one raw target write, measured position retained")
        cloud.pauseOnce.insert(945)
        ui.commands.tapButton(d, motor, 0)
        try await wait("pause overtakes slider") { cloud.paused[945] != nil }
        ui.commands.tapButton(d, motor, 1)
        try check(cloud.calls.count == 2 && cloud.calls.last?.1 == 945 && cloud.calls.last?.2 == 0,
                  "pause sends motor only and holds next opening")
        cloud.paused.removeValue(forKey: 946)?.resume()
        cloud.curtainMotion = 1
        cloud.paused.removeValue(forKey: 945)?.resume()
        try await wait("queued opening") { cloud.calls.count == 3 && cloud.calls.last?.2 == 1 && d.curtainRunning == 1 }
        cloud.curtainPosition = 3
        cloud.curtainMotion = 0
        let vault = MijiaVault(storage)
        try await wait("learn raw 0 direction") { (try? vault.curtainDirection(for: d.target.identity)) == 0 }
        let other = ui.commands.devices["other"]!
        let otherDirection = try vault.curtainDirection(for: other.target.identity)
        try check(otherDirection == nil && !d.unknown && d.pending == nil, "learn only the addressed curtain and no result question")
        for value in [0, 3, 97, 100, 50, -1, 101] {
            let expected: Int? = [0, 3].contains(value) ? 0 : [97, 100].contains(value) ? 100 : nil
            try check(MijiaCommands.curtainEndpoint(value) == expected, "endpoint envelope")
        }
        ui.detach()

        let (legacy, legacyCloud, old, _) = try await fixture(684)
        legacyCloud.useDeviceGate = true
        try check(!old.presented.contains { $0.line == 685 } && old.position == nil && !legacyCloud.reads.contains(685), "M28 has no position control")
        for value in [2.0, 0.0, 1.0] {
            let count = legacyCloud.calls.count
            legacy.commands.requestValue(old, old.field(684)!, value)
            try await wait("M28 motor only") { legacyCloud.calls.count == count + 1 && old.pending == nil }
            try check(legacyCloud.calls.last?.1 == 684 && legacyCloud.calls.last?.2 == value, "M28 unchanged wire target")
        }
        legacy.detach()

        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let api = PropertyCloud(lamp.model, lamp.specs[0])
        let spec = "urn:miot-spec-v2:device:occupancy-sensor:0000A0BF:xiaomi-03:3"
        let sensor: JSON = ["did": "sensor", "name": "合成传感器", "model": "xiaomi.sensor_occupy.03",
                            "spec_type": spec, "isOnline": true, "room_id": "7"]
        let light: JSON = ["did": "sample", "name": "合成灯", "model": lamp.model,
                           "spec_type": lamp.specs[0], "isOnline": true, "room_id": "7"]
        api.customDevices = [sensor, light]
        api.sensorReplies = ["sensor.1078": 1]
        api.samples[1315] = 50
        let store = TestStorage()
        let sensorVault = MijiaVault(store)
        try sensorVault.logout()
        try sensorVault.save(credentials("100"))
        let control = MijiaControl(api: api, vault: sensorVault)
        control.attach()
        try await wait("sensor read") { control.state.load == .loaded && control.commands.devices["sample"]?.readings[1314] != nil }
        let row = control.state.inventory!.devices.first { $0.id == "sensor" }!
        control.beginReview(row.id)
        try check(control.commands.sensorDetail(row) == "有人" && control.state.review == nil &&
                  control.commandContext(row.id) == nil && api.calls.isEmpty &&
                  api.propertyRequests.contains { group in group.contains { $0["did"] as? String == "sensor" } &&
                      group.contains { $0["did"] as? String == "sample" } }, "sensor and lamp co-batch, sensor cannot write")
        let device = control.commands.devices["sample"]!
        device.readings[1314] = .init(value: 1, when: .now - .seconds(600))
        api.missing.insert(1314)
        await control.commands.read(device)
        try check(control.commands.selectable(device, lamp, 0) && device.value(lamp) == 1, "missing row keeps a 10-minute-old switch operable")
        api.failPropertyReads = true
        await control.commands.read(device)
        try check(control.commands.selectable(device, lamp, 0) && device.value(lamp) == 1, "failed read keeps last switch state")
        control.persistSnapshot()
        let saved = sensorVault.snapshot(account: "100")!
        control.detach()
        let restarted = MijiaControl(api: api, vault: MijiaVault(store))
        restarted.attach()
        try check(restarted.state.inventory?.devices.count == 2 && restarted.commandContext("sample") == nil,
                  "cold first frame displays old inventory without authorizing writes")
        try await wait("snapshot switch") { restarted.commands.devices["sample"] != nil }
        let restored = restarted.commands.devices["sample"]!
        let brightness = restored.field(1315)!
        try check(restarted.state.inventory?.devices.count == 2 && restarted.commands.sensorDetail(row) == nil &&
                  restored.value(lamp) == nil && restored.value(brightness) == nil &&
                  !restarted.commands.selectable(restored, lamp, 0) &&
                  !restarted.commands.selectable(restored, brightness, 50),
                  "first failed read leaves previously stored sensor, switch and brightness unknown")
        restarted.commands.requestValue(restored, lamp, 0)
        try check(api.transports == 0 && sensorVault.snapshot(account: "100")?.readings == saved.readings &&
                  sensorVault.snapshot(account: "100")?.sensors == saved.sensors,
                  "unknown switch cannot send and restart preserves stored observations")
        api.failPropertyReads = false
        api.missing.remove(lamp.line)
        api.samples[brightness.line] = 50
        restarted.refresh()
        try await wait("current sensor and lamp observations") {
            restarted.commands.sensorDetail(row) == "有人" && restored.value(lamp) == 1 &&
            restored.value(brightness) == 50
        }
        api.failPropertyReads = true
        await restarted.commands.read(restored)
        try check(restored.value(lamp) == 1 && restored.value(brightness) == 50 &&
                  restarted.commands.selectable(restored, lamp, 0),
                  "a later failure in the same run retains current observations")
        restarted.commands.requestValue(restored, lamp, 0)
        try await wait("one write based on current observations") { api.calls.count == 1 }
        restarted.logout()
        try check(store.values["snapshot"] == nil && restarted.state.page == .login, "logout removes snapshot")
        try await panelUpgradeBoundary()
        try await cachedControlBoundary()
        try await recoveredRefreshDoesNotReplay()
        try await expiryWhileIdle()
        try await expiredCardBeforeWatcher()
        try await redirectedWrite()
        try await requestFailureScopes()
        try await optionalInventoryFailure()
        try await diffuserAfterOmission()
        try await malformedInventoryKeepsSafeDisplay()
        try await renewalInterruptsInFlightWrites()
        try await renewedWriteResults()
        try await renewalCurtainSupersession()
        try await renewalInterruption(.background)
        try await renewalInterruption(.redirect)
        try await renewalReceiptFences()
        try await refreshPreservesInteractions()
        try await backgroundWriteReceipts()
        try await backgroundCancelsGestures()
        try await writeRedirectScope()
        try await lateWriteIsolation()
        try await lateReadIsolation()
        try await renewalIsolationReceipt()
        try await foreignOwnershipOrder()
        try await renewalFallbackLoad()
        try await renewalRequiresValidSession()
        try await renewalRecoveryBackoff()
        try await initialRenewalBackoff()
        try await naturalExpiryRecovery()
        try await renewalExtraReceipts()
        try await changedBrightnessDraft()
        try await pollingFailureIsolation()
        try await malformedAndUnknownWire()
        try await writeFailureIsolation()
        try await panelSplitRows()
        try await threeKeyMissingRows()
        try await reviewedControlRecovery()
        print("PASS M58 motor/position separation, priority pause, scoped direction, M28 guard, sensor batching, stale and failed reads, cold restoration")
    }

    // This bypass exists only in the desktop harness. Actual deliveries use the
    // scheduler's live closure, independently exercised with held transports.
    private static func syntheticEncoding(_ target: MijiaCommandTarget, _ property: MijiaProperty,
                                          account: String = "100") throws -> String {
        let body = try MijiaDelivery.adversarial(target,property:property,value:0).consume(credentials(account))
        let row = (body["params"] as? [JSON])?.first
        try check(number(row?["siid"]) == property.service && number(row?["piid"]) == property.field,
                  "exact synthetic encoding address")
        guard let did = row?["did"] as? String else { throw Failure(message:"missing direct encoder DID") }
        return did
    }

    private static func panelUpgradeBoundary() async throws {
        let panel = MijiaCatalog.properties.first { $0.line == 394 }!
        let spec = panel.specs[0]
        let did = "opaque"
        let row: JSON = ["did":did, "model":panel.model, "spec_type":spec, "name":"合成歧义行",
                         "isOnline":true, "room_id":"7", "pid":21]
        for oldRecord in [false, true] {
            let cloud = PropertyCloud(panel.model, spec)
            cloud.useDeviceGate = true
            cloud.devices = [did]
            cloud.customDevices = [row]
            let store = TestStorage()
            let vault = MijiaVault(store)
            try vault.logout()
            try vault.save(credentials("100"))
            let key = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",
                                    did:did,model:panel.model,parent:nil,parentModel:nil)
            if oldRecord { try vault.confirmations.replace([key:.init(identity:key, sourceRoom:"7", localRoom:"8")]) }
            let original = MijiaControl(api:cloud,vault:vault)
            original.attach()
            try await wait("opaque row complete initial list") { original.commands.devices[did]?.readings[394] != nil }
            original.persistSnapshot()
            original.detach()
            let ui = MijiaControl(api:cloud,vault:MijiaVault(store))
            cloud.holdInventory = true
            ui.attach()
            try check(ui.state.inventory?.devices.contains { $0.id == did } == true && ui.commandContext(did) == nil,
                      "cold snapshot displays the opaque device without authorizing it")
            ui.beginReview(did)
            let cachedTarget = MijiaCommandTarget(identity:key,spec:spec,epoch:UUID())
            let coldEncoded = try syntheticEncoding(cachedTarget,panel)
            try check(coldEncoded == did && ui.state.review == nil && cloud.calls.isEmpty,
                      "test-only encoder accepts intact DID; actual cold app creates no delivery")
            cloud.holdInventory = false
            ui.refresh()
            try await wait("opaque full refresh") { ui.state.load == .loaded && ui.commands.devices[did]?.readings[394] != nil }
            let fresh = ui.commands.devices[did]!
            let refreshedEncoded = try syntheticEncoding(fresh.target,panel)
            try check(refreshedEncoded == did, "test-only direct encoder accepts opaque refreshed target")
            ui.beginReview(did)
            try check(ui.state.review?.identity == key, "current list opens the ordinary opaque device card")
            ui.commands.requestValue(fresh,panel,0)
            try await wait("opaque ordinary write") { cloud.calls.count == 1 && fresh.pending == nil }
            try check(cloud.calls[0].0 == did && cloud.calls[0].1 == 394 && store.values["checks.head"] == nil,
                      "full refresh does not consult retired legacy authorization")
            cloud.holdTransport = true
            ui.commands.requestValue(fresh,panel,1)
            try await wait("opaque handoff") { cloud.transports == 2 }
            var changed = row
            changed["spec_type"] = spec + ":00000001"
            cloud.customDevices = [changed]
            ui.refresh()
            try await wait("opaque identity moved") { ui.state.load == .loaded && ui.commandContext(did) == nil }
            cloud.holdTransport = false
            try await wait("opaque encoding refused") { cloud.rejectedAtBoundary == 1 }
            ui.beginReview(did)
            let staleEncoded = try syntheticEncoding(fresh.target,panel)
            try check(staleEncoded == did && ui.state.review == nil && cloud.calls.count == 1,
                      "isolated encoder accepts injected stale target; real delivery was refused")

            ui.detach()

            cloud.customDevices = [row]
            let accountStore = TestStorage()
            let accountVault = MijiaVault(accountStore)
            try accountVault.logout()
            try accountVault.save(credentials("100"))
            let another = MijiaControl(api:cloud,vault:accountVault)
            another.attach()
            try await wait("before account switch") { another.state.load == .loaded && another.commands.devices[did]?.readings[394] != nil }
            let stale = another.commands.devices[did]!
            cloud.holdTransport = true
            another.persistSnapshot()
            let oldValue = stale.value(panel)!
            another.commands.requestValue(stale,panel,1 - oldValue)
            try await wait("held old account transport") { cloud.transports == 3 }
            try accountVault.save(credentials("200"))
            do {
                _ = try syntheticEncoding(stale.target,panel,account:"200")
                throw Failure(message:"synthetic encoder accepted a mismatched account")
            } catch MijiaFailure.unsafe {}
            cloud.holdTransport = false
            try await wait("account switched before encoding") { cloud.rejectedAtBoundary == 2 }
            try check(another.commandContext(did) == nil && cloud.calls.count == 1 && accountStore.values["snapshot"] == nil,
                      "new account rejects old capability and removes old snapshot")
            another.detach()
            print("PASS upgraded opaque old-ledger=\(oldRecord): cold=0, fresh=1, changed-spec=0, switched-account=0, original DID only; injected direct encoding accepted cold/fresh/stale, wrong account rejected")
        }
    }

    private static func cachedControlBoundary() async throws {
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let did = "saved-lamp"
        let row: JSON = ["did":did, "model":lamp.model, "spec_type":lamp.specs[0], "name":"旧快照合成灯",
                         "isOnline":true, "room_id":"7"]
        for variant in ["removed", "rebound", "offline", "denied", "available"] {
            let cloud = PropertyCloud(lamp.model,lamp.specs[0])
            cloud.devices = [did]
            cloud.customDevices = [row]
            cloud.useDeviceGate = true
            let vault = MijiaVault(TestStorage())
            try vault.logout()
            try vault.save(credentials("100"))
            let first = MijiaControl(api:cloud,vault:vault)
            first.attach()
            try await wait("previous state for snapshot") { first.commands.devices[did]?.readings[lamp.line] != nil }
            first.persistSnapshot()
            let oldDevice = first.commands.devices[did]!
            let saved = vault.snapshot(account:"100")!
            first.detach()
            var change = row
            if variant == "rebound" { change["parent_id"] = "new-hub" }
            if variant == "offline" { change["isOnline"] = false }
            if variant == "denied" { change["canControl"] = false }
            cloud.customDevices = variant == "removed" ? [] : [change]
            if variant == "rebound" {
                cloud.customDevices?.append(["did":"new-hub","model":"lumi.gateway.v3","isOnline":true])
            }
            cloud.holdInventory = true
            cloud.failPropertyReads = true
            let ui = MijiaControl(api:cloud,vault:vault)
            ui.attach()
            try check(ui.state.load == .loading && ui.state.inventory == saved.inventories[saved.selected ?? ""] &&
                      ui.commandContext(did) == nil && ui.commands.devices[did] == nil,
                      "stored snapshot is visible without authorizing control")
            ui.beginReview(did)
            ui.commands.requestValue(oldDevice,lamp,0)
            ui.commands.stage(oldDevice,oldDevice.field(1315)!,50)
            ui.persistSnapshot()
            let injected = try syntheticEncoding(oldDevice.target,lamp)
            try check(injected == did && ui.state.review == nil && oldDevice.draft == nil &&
                      oldDevice.following == nil && cloud.transports == 0 && vault.snapshot(account:"100") == saved,
                      "pending cold load cannot queue, reach transport, or overwrite the saved list")

            cloud.failInventory = true
            cloud.holdInventory = false
            try await wait("refresh failed") { ui.state.load == .failed }
            ui.beginReview(did)
            ui.commands.requestValue(oldDevice,lamp,0)
            ui.persistSnapshot()
            try check(ui.state.inventory == saved.inventories[saved.selected ?? ""] && ui.state.review == nil &&
                      ui.commandContext(did) == nil && cloud.transports == 0 && vault.snapshot(account:"100") == saved,
                      "refresh failure keeps visible snapshot read-only and unchanged")

            cloud.failInventory = false
            ui.refresh()
            try await wait("reconciled current inventory") { ui.state.load == .loaded }
            try await Task.sleep(for:.milliseconds(120))
            try check(cloud.transports == 0 && cloud.calls.isEmpty, "recovery never replays an old request")
            ui.beginReview(did)
            if variant == "rebound" {
                let rebound = ui.commands.devices[did]!
                try check(ui.state.review?.identity.parent == "new-hub" && rebound.value(lamp) == nil &&
                          !ui.commands.selectable(rebound,lamp,0), "new route has no inherited readback or toggle admission")
                ui.commands.requestValue(rebound,lamp,0)
            } else if variant == "available" {
                let current = ui.commands.devices[did]!
                cloud.failPropertyReads = false
                await ui.commands.read(current, priority: true)
                try await wait("current observation after restart") { current.value(lamp) == 1 }
                try check(ui.state.review?.identity.did == did && ui.commands.selectable(current,lamp,0),
                          "complete current list enables a legitimate new operation")
                ui.commands.requestValue(current,lamp,0)
                try await wait("one new explicit operation") { cloud.calls.count == 1 }
                try check(cloud.calls[0].0 == did && cloud.calls[0].1 == lamp.line,"new operation uses the verified target")
            } else {
                try check(ui.state.review == nil && ui.commandContext(did) == nil, "offline, denied, or absent has no active target")
            }
            try check(cloud.calls.count == (variant == "available" ? 1 : 0), "only the valid new operation writes")
            ui.detach()
            print("PASS snapshot \(variant): pending-refresh=0, failed-refresh=0, replay=0, new-client-writes=\(cloud.calls.count)")
        }
    }

    private static func renewalInterruptsInFlightWrites() async throws {
        for sent in [false, true] {
            let (ui, cloud, d, store) = try await fixture(1314)
            let lamp = d.field(1314)!
            let vault = MijiaVault(store)
            cloud.useDeviceGate = true
            ui.commands.timeScale = 1
            cloud.holdTransport = !sent
            if sent { cloud.pauseOnce.insert(lamp.line) }
            ui.commands.requestValue(d,lamp,0)
            try await wait("write paused on the requested side of encoding") {
                sent ? cloud.paused[lamp.line] != nil : cloud.transports == 1
            }
            let record = try vault.pending(for: d.target.identity)
            try check(record == nil && d.pending != nil && cloud.calls.count == (sent ? 1 : 0),
                      "pending write is in memory with exact wire count")
            cloud.heldRenewal = true
            cloud.holdInventory = true
            ui.commandFailure(.auth)
            try await wait("renewal entered") { cloud.renewals == 1 }
            let interrupted = try vault.pending(for: d.target.identity)
            try check(interrupted == (sent ? record : nil), "only the unencoded journal is discarded during renewal")
            try check(ui.commands.notice == (sent ? nil : "没收到回应"),
                      "renewal gives the existing notice only when an unencoded write is discarded")
            ui.commands.requestValue(d,lamp,0)
            cloud.holdTransport = false
            if sent { cloud.paused.removeValue(forKey: lamp.line)?.resume() }
            if sent { try await wait("late device effect") { cloud.samples[lamp.line] == 0 } }
            else { try await wait("old deferred delivery rejected") { cloud.rejectedAtBoundary == 1 } }
            cloud.heldRenewal = false
            try await wait("renewal reached the held device inventory") { cloud.deviceHouseRequests.count == 2 }
            try check(ui.state.inventory == nil && ui.commandContext("sample") == nil, "still isolated during the new inventory")
            try check(!sent || ui.commands.notice == nil, "late reply during renewal adds no notice to the new scope")
            cloud.holdInventory = false
            try await wait("new scope established") {
                ui.state.load == .loaded && ui.commands.devices["sample"]?.value(lamp) == (sent ? 0 : 1)
            }
            let fresh = ui.commands.devices["sample"]!
            try check(cloud.calls.count == (sent ? 1 : 0) && cloud.transports == 1 &&
                      fresh.following == nil && fresh.draft == nil, "renewal and late responses never resend an operation")
            if !sent {
                ui.commands.requestValue(fresh,lamp,0)
                try await wait("independent new tap") { cloud.calls.count == 1 }
            }
            ui.detach()
        }
        let (ui, cloud, lamp, _) = try await fixture(1314)
        ui.commands.timeScale = 1
        ui.commands.stage(lamp,lamp.field(1315)!,30)
        try check(lamp.draft != nil && cloud.calls.isEmpty, "direct brightness is staged before transport")
        cloud.heldRenewal = true
        ui.commandFailure(.auth)
        try await wait("renewal after staged brightness") { cloud.renewals == 1 }
        try check(ui.commands.notice == "没收到回应" && cloud.transports == 0,
                  "discarded direct draft receives the same unsent notice")
        cloud.heldRenewal = false
        try await wait("recovery after staged brightness") { ui.state.load == .loaded }
        try await Task.sleep(for:.milliseconds(550))
        try check(cloud.calls.isEmpty && cloud.transports == 0 &&
                  ui.commands.devices["sample"]?.draft == nil, "discarded draft cannot replay")
        ui.detach()
        print("PASS renewal distinguishes encoded and unencoded writes, shows one existing notice and never replays")
    }

    static func renewedWriteResults() async throws {
        for outcome in ["success", "reject", "unknown", "timeout"] {
            for timing in ["during", "after", "other-house", "new-account"] {
                let (ui, cloud, d, store) = try await fixture(1314)
                let lamp = d.field(1314)!
                ui.commands.timeScale = 0.01
                let vault = MijiaVault(store)
                cloud.useDeviceGate = true
                cloud.twoHomes = true
                ui.refresh()
                try await wait("both homes loaded") { ui.state.load == .loaded && ui.state.homes.count == 2 }
                let active = ui.commands.devices["sample"]!
                var timeout: CheckedContinuation<Void,Never>?
                ui.commands.syntheticDeadline = { _ in await withCheckedContinuation { timeout = $0 } }
                cloud.pauseOnce.insert(lamp.line)
                cloud.results[lamp.line] = outcome == "reject" ? -704040003 : nil
                if outcome == "unknown" { cloud.writeReplyFailure = .unsafe }
                if outcome == "timeout" { cloud.writeReplyFailure = .disconnected }
                ui.commands.requestValue(active,lamp,0)
                try await wait("encoded result held") { cloud.paused[lamp.line] != nil && timeout != nil }
                cloud.heldRenewal = true
                ui.commandFailure(.auth)
                try await wait("renewal isolates old scope") { cloud.renewals == 1 }
                try check(ui.state.inventory == nil && ui.commands.notice == nil, "renewal does not report already-sent operations")
                if timing == "during" {
                    cloud.paused.removeValue(forKey:lamp.line)?.resume()
                    try await wait("receipt returns before renewal completes") { cloud.resumedWriteReplies == 1 }
                }
                cloud.heldRenewal = false
                try await wait("restored same home") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
                if timing == "other-house" {
                    ui.select(ui.state.homes.first { $0.id == "21" }!)
                    try await wait("switched before old receipt") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
                }
                if timing != "new-account" { cloud.paused.removeValue(forKey:lamp.line)?.resume() }
                if timing == "new-account" {
                    ui.logout()
                    try vault.save(credentials("200"))
                    let replacement = MijiaControl(api:cloud,vault:vault)
                    replacement.attach()
                    try await wait("another account loads in the same store") {
                        replacement.state.load == .loaded && replacement.commandContext("sample")?.1["userId"] == "200"
                    }
                    cloud.paused.removeValue(forKey:lamp.line)?.resume()
                    try await wait("old receipt returns on another account") { cloud.resumedWriteReplies == 1 }
                    try check(replacement.commands.notice == nil && replacement.commands.devices["sample"]?.pending == nil,
                              "old result cannot be published or persisted under another account")
                    replacement.detach()
                } else if timing == "other-house" {
                    try await Task.sleep(for:.milliseconds(60))
                    try check(ui.commands.notice == nil && ui.commands.devices["sample"]?.pending == nil,
                              "old receipt cannot affect another home with the same DID")
                } else if outcome == "success" {
                    try await wait("renewed success settles journal") { ui.commands.devices["sample"]?.value(lamp) == 0 &&
                        (try? vault.pending(for: active.target.identity)) == nil }
                } else if outcome == "timeout" {
                    try await wait("renewed timeout remains unknown") {
                        ui.commands.devices["sample"]?.pending == nil && ui.commands.notice == "没收到回应"
                    }
                } else {
                    try await wait("renewed receipt reports \(outcome)") {
                        ui.commands.notice == (outcome == "reject" ? "没成功" : "没收到回应")
                    }
                }
                try check(cloud.calls.count == 1 && cloud.transports == 1 && cloud.calls[0].0 == "sample" &&
                          cloud.calls[0].1 == 1314 && cloud.calls[0].2 == 0, "renewal must never repeat the old write")
                print("I1_RENEW_RECEIPT \(outcome) \(timing) writes=1 replay=0 houses=\(cloud.houseRequests) lists=\(cloud.deviceHouseRequests.count)")
                timeout?.resume()
                ui.detach()
            }
        }
        let (ui, cloud, d, _) = try await fixture(168)
        ui.commands.requestValue(d,d.field(168)!,0)
        try check(ui.commands.prompt != nil && cloud.calls.isEmpty, "unconfirmed operation remains a prompt")
        cloud.heldRenewal = true
        ui.commandFailure(.auth)
        try await wait("unconfirmed prompt interrupted") { cloud.renewals == 1 }
        try check(ui.commands.prompt == nil && ui.commands.notice == nil && cloud.transports == 0,
                  "unconfirmed prompt silently closes during renewal")
        cloud.heldRenewal = false
        try await wait("unconfirmed recovery") { ui.state.load == .loaded }
        try check(cloud.calls.isEmpty, "unconfirmed operation cannot replay")
        ui.detach()
        print("PASS renewed receipts: four outcomes in four scopes; one original write and zero replay each")
    }

    @MainActor private final class RenewalReceiptTrace {
        var received = [Int]()
        var notices = [String]()
        var deadlines = [Int:CheckedContinuation<Void,Never>]()
        private var olderDeadlines: [CheckedContinuation<Void,Never>] = []
        private var lastNotice: String?

        init(_ ui: MijiaControl) {
            ui.commands.syntheticDeadline = { [weak self] line in
                guard let self else { return }
                await withCheckedContinuation { continuation in
                    if let older = self.deadlines.updateValue(continuation, forKey:line) {
                        self.olderDeadlines.append(older)
                    }
                }
            }
            ui.commands.syntheticReceiptSettled = { [weak self] in self?.received.append($0) }
            ui.changed = { [weak self, weak ui] _ in
                guard let self, let ui, lastNotice != ui.commands.notice else { return }
                lastNotice = ui.commands.notice
                if let lastNotice { notices.append(lastNotice) }
            }
        }

        func detach(_ ui: MijiaControl, _ cloud: PropertyCloud) {
            ui.detach()
            cloud.heldRenewal = false
            cloud.holdHome = nil
            cloud.pausedEncoding?.resume()
            cloud.pausedEncoding = nil
            cloud.pausedDirectFailure?.resume()
            cloud.pausedDirectFailure = nil
            cloud.pausedInventoryResponse?.resume()
            cloud.pausedInventoryResponse = nil
            for receipt in cloud.paused.values { receipt.resume() }
            cloud.paused.removeAll()
            for deadline in deadlines.values { deadline.resume() }
            deadlines.removeAll()
            for deadline in olderDeadlines { deadline.resume() }
            olderDeadlines.removeAll()
        }
    }

    static func renewalCurtainSupersession() async throws {
        let (ui, cloud, old, store) = try await fixture(945)
        let trace = RenewalReceiptTrace(ui)
        defer { trace.detach(ui,cloud) }
        cloud.useDeviceGate = true
        cloud.pauseOnce.insert(946)
        ui.commands.requestValue(old,old.field(946)!,60)
        try await wait("old curtain write encoded") { cloud.paused[946] != nil && trace.deadlines[946] != nil }
        ui.commandFailure(.auth)
        try await wait("renewed curtain positioned") {
            cloud.renewals == 1 && ui.state.load == .loaded && ui.commands.devices["sample"]?.position != nil
        }
        let current = ui.commands.devices["sample"]!
        try check(current.sent != nil && current.pending?.line == 946, "renewal retains the encoded curtain position")
        ui.commands.requestValue(current,current.field(945)!,0)
        try await wait("new stop completes before old reply") {
            trace.received == [945] && trace.deadlines[945] != nil && current.sent == nil && current.pending == nil
        }
        let afterStop = trace.notices
        cloud.writeReplyFailure = .rejected
        cloud.paused.removeValue(forKey:946)?.resume()
        try await wait("superseded curtain receipt handled") { trace.received == [945,946] }
        let pending = try MijiaVault(store).pending(for: current.target.identity)
        try check(afterStop.isEmpty && trace.notices.isEmpty && ui.state.load == .loaded &&
                  current.sent == nil && current.pending == nil && pending == nil,
                  "old curtain failure must not be reported after the new stop")
        try check(cloud.calls.count == 2 && cloud.transports == 2 && cloud.calls.map(\.0) == ["sample","sample"] &&
                  cloud.calls.map(\.1) == [946,945] && cloud.calls.map(\.2) == [60,0],
                  "only the original drag and explicit stop are transmitted")
        print("PASS renewed curtain: position=60, stop=0, old failure notice=0, pending=0, writes=2, replay=0")
    }

    enum RenewalInterruption: String { case background, redirect }

    static func renewalInterruption(_ interruption: RenewalInterruption) async throws {
        for rejected in [false, true] {
            let (ui, cloud, old, store) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            let vault = MijiaVault(store)
            var renewed = credentials("100")
            renewed["expireTime"] = "4102444801"
            cloud.renewedSession = renewed
            cloud.useDeviceGate = true
            cloud.pauseOnce.insert(1314)
            if rejected { cloud.results[1314] = -704040003 }
            ui.commands.requestValue(old,old.field(1314)!,0)
            try await wait("lamp write held") { cloud.paused[1314] != nil && trace.deadlines[1314] != nil }
            let record = try vault.pending(for: old.target.identity)
            if interruption == .background { cloud.heldRenewal = true }
            else { cloud.inventoryFailure = .unsafe }
            ui.commandFailure(.auth)
            try await wait("interrupted renewal starts") { cloud.renewals == 1 }
            if interruption == .background { ui.foreground(false) }
            else { try await wait("renewed inventory rejects redirect") { ui.state.diagnostic == .unsafe } }
            cloud.paused.removeValue(forKey:1314)?.resume()
            try await wait("reply returns while isolated") { trace.received == [1314] }
            let blockedRecord = try vault.pending(for: old.target.identity)
            try check(ui.state.inventory == nil && ui.commandContext("sample") == nil &&
                      trace.notices.isEmpty && record == nil && blockedRecord == nil &&
                      cloud.calls.count == 1 && cloud.transports == 1,
                      "buffered receipt cannot release isolation, notify, or replay")
            if interruption == .background {
                cloud.heldRenewal = false
                if !rejected {
                    try await wait("exchange completes while still inactive") { (try? vault.isCurrentSession(renewed)) == true }
                    try check(ui.state.inventory == nil && trace.notices.isEmpty &&
                              cloud.houseRequests == 1 && cloud.deviceHouseRequests.count == 1,
                              "successful background exchange waits to refresh until foreground")
                }
                ui.foreground(true)
            } else {
                cloud.inventoryFailure = nil
                ui.refresh()
            }
            try await wait("same-scope receipt settles after effective inventory") {
                ui.state.load == .loaded && ui.commands.devices["sample"]?.pending == nil &&
                (try? vault.pending(for: old.target.identity)) == nil
            }
            let expectedNotices = rejected ? ["没成功"] : []
            let expectedLists = interruption == .background ? 2 : 3
            try check(trace.notices == expectedNotices && ui.commands.devices["sample"]?.unknown == false &&
                      ui.commandContext("sample")?.1 == renewed && cloud.renewals == 1 &&
                      cloud.houseRequests == expectedLists && cloud.deviceHouseRequests.count == expectedLists &&
                      cloud.transports == 1 && cloud.calls.count == 1 && cloud.calls[0].0 == "sample" &&
                      cloud.calls[0].1 == 1314 && cloud.calls[0].2 == 0,
                      "settlement is same-session and never resends the operation")
            print("PASS renewal \(interruption.rawValue) rejected=\(rejected) blockedWrites=0 pending=0 notices=\(trace.notices) houses=\(expectedLists) lists=\(expectedLists) writes=1 replay=0")
        }
    }

    static func renewalReceiptFences() async throws {
        for scope in ["abandoned-home", "old-auth"] {
            let (ui, cloud, original, store) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            let vault = MijiaVault(store)
            var updated = credentials("100")
            updated["expireTime"] = "4102444801"
            cloud.useDeviceGate = true
            cloud.renewedSession = updated
            if scope == "abandoned-home" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("two homes confirmed") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            cloud.pauseOnce.insert(1314)
            if scope == "old-auth" { cloud.writeReplyFailure = .auth }
            else { cloud.results[1314] = -704040003 }
            ui.commands.requestValue(original,original.field(1314)!,0)
            try await wait("original fence write encoded") { cloud.paused[1314] != nil && trace.deadlines[1314] != nil }
            ui.commandFailure(.auth)
            try await wait("fence recovery scope") { ui.state.load == .loaded && ui.commandContext("sample")?.1 == updated }
            if scope == "abandoned-home" {
                let first = ui.state.homes.first { $0.id == "20" }!
                let second = ui.state.homes.first { $0.id == "21" }!
                cloud.holdHome = 21
                ui.select(second)
                try await wait("other home held before validation") { cloud.deviceHouseRequests.last == 21 }
                try check(ui.state.inventory == nil && ui.commandContext("sample") == nil,
                          "house transition has no prior send context")
                ui.select(first)
                cloud.holdHome = nil
                try await wait("first home revalidated independently") {
                    ui.state.load == .loaded && ui.commandContext("sample")?.0.identity.home == "20"
                }
            }
            let oldRecord = try vault.pending(for: original.target.identity)
            cloud.paused.removeValue(forKey:1314)?.resume()
            try await wait("late fence callback returned") { trace.received == [1314] }
            let remaining = try vault.pending(for: original.target.identity)
            let auth = scope == "old-auth"
            let requestCount = scope == "abandoned-home" ? 5 : 2
            try check(trace.notices == (auth ? ["没成功"] : []) &&
                      oldRecord == nil && remaining == nil &&
                      ui.commandContext("sample")?.1 == updated && ui.state.load == .loaded &&
                      cloud.renewals == 1 && cloud.houseRequests == requestCount &&
                      cloud.deviceHouseRequests.count == requestCount && cloud.calls.count == 1 && cloud.transports == 1,
                      "renewal receipt fence: \(scope)")
            print("PASS renewal fence \(scope) renewals=\(cloud.renewals) notices=\(trace.notices) pending=\(remaining != nil) houses=\(requestCount) lists=\(requestCount) writes=1 replay=0")
        }
    }

    static func refreshPreservesInteractions() async throws {
        // Transport maps connection loss, network timeout and HTTP 5xx to .disconnected.
        let cases: [(String,MijiaFailure)] = [
            ("connection",.disconnected), ("timeout",.disconnected),
            ("5xx",.disconnected), ("429",.limited)
        ]
        for (label, failure) in cases {
            for cancel in [false,true] {
                let (ui, cloud, d, _) = try await fixture(1314)
                cloud.useDeviceGate = true
                let brightness = d.field(1315)!
                var draftWake: CheckedContinuation<Void,Never>?
                var draftFinished = false
                ui.commands.syntheticDraftDelay = { await withCheckedContinuation { draftWake = $0 } }
                ui.commands.syntheticDraftFinished = { draftFinished = true }
                defer { ui.detach(); draftWake?.resume() }
                ui.commands.stage(d,brightness,50)
                try await wait("gesture queued") { draftWake != nil }
                cloud.inventoryFailure = failure
                ui.refresh()
                try await wait("temporary refresh failed during drag") { ui.state.load == .failed }
                try check(ui.commands.devices["sample"] === d && d.draft?.value == 50,
                          "temporary refresh failure preserves the original dragging device and draft")
                if cancel { ui.commands.discardDraft(for:d.target.identity) }
                draftWake?.resume()
                draftWake = nil
                try await wait("drag completion or cancellation") { draftFinished && d.draft == nil }
                if !cancel { try await wait("drag sent") { cloud.calls.count == 1 } }
                try check(cloud.transports == (cancel ? 0 : 1) &&
                          cloud.calls.map(\.1) == (cancel ? [] : [1315]) &&
                          cloud.calls.map(\.2) == (cancel ? [] : [50]) &&
                          cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == 2,
                          "continuing sends one target; cancel sends no write")
            }
            for cancel in [false,true] {
                let (ui, cloud, d, _) = try await fixture(248)
                defer { ui.detach() }
                cloud.useDeviceGate = true
                ui.commands.requestValue(d,d.field(248)!,0)
                guard let proof = ui.commands.prompt, proof.risk == .hold else {
                    throw Failure(message:"hold fixture requires a real hold")
                }
                ui.commands.beginHold(proof)
                cloud.homesFailure = failure
                ui.refresh()
                try await wait("temporary refresh failed while holding") { ui.state.load == .failed }
                try check(ui.commands.prompt == proof && ui.commands.devices["sample"] === d,
                          "temporary refresh failure preserves hold authorization")
                if cancel { ui.commands.cancelPrompt() }
                try await Task.sleep(for:.milliseconds(20))
                ui.commands.authorize(proof)
                if !cancel { try await wait("completed hold sends") { cloud.calls.count == 1 } }
                try check(cloud.transports == (cancel ? 0 : 1) &&
                          cloud.calls.map(\.1) == (cancel ? [] : [248]) &&
                          (!cancel || (d.sent == nil && d.pending == nil && ui.commands.prompt == nil)) &&
                          cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == 1,
                          "only a completed current hold can send")
            }
            let (ui, cloud, d, store) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseOnce.insert(1314)
            cloud.results[1314] = -704040003
            ui.commands.requestValue(d,d.field(1314)!,0)
            try await wait("foreground write encoded") { cloud.paused[1314] != nil && trace.deadlines[1314] != nil }
            cloud.inventoryFailure = failure
            ui.refresh()
            try await wait("temporary inventory error with reply held") { ui.state.load == .failed }
            cloud.paused.removeValue(forKey:1314)?.resume()
            try await wait("foreground reply handled") { trace.received == [1314] }
            let pending = try MijiaVault(store).pending(for:d.target.identity)
            try check(trace.notices == ["没成功"] && pending == nil && d.sent == nil &&
                      cloud.calls.count == 1 && cloud.transports == 1 &&
                      cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == 2,
                      "foreground receipt settles normally after temporary failure")
            print("PASS transient \(label) drag=1/0 hold=1/0 reply=1 notice=没成功 pending=0 replay=0")
        }
        let (ui, cloud, d, _) = try await fixture(1314)
        defer { ui.detach() }
        cloud.useDeviceGate = true
        cloud.pauseNextEncoding = true
        ui.commands.stage(d,d.field(1315)!,50)
        try await wait("drag reaches encoding gate") { cloud.pausedEncoding != nil }
        cloud.inventoryFailure = .identity
        ui.refresh()
        try await wait("foreign list hides old scope") { ui.state.diagnostic == .identity }
        let encoding = cloud.pausedEncoding
        cloud.pausedEncoding = nil
        encoding?.resume()
        try await wait("stale drag encoding refused") { cloud.rejectedAtBoundary == 1 }
        try check(ui.state.inventory == nil && ui.commandContext("sample") == nil && cloud.calls.isEmpty,
                  "foreign ownership before encoding cannot send the old drag")
        print("PASS foreign before drag encoding writes=0")
    }

    static func backgroundWriteReceipts() async throws {
        for scope in ["success","reject","new-home","new-account","new-stop"] {
            let (ui, cloud, d, store) = try await fixture(scope == "new-stop" ? 945 : 1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            let vault = MijiaVault(store)
            cloud.useDeviceGate = true
            if scope == "new-home" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("both houses loaded before background") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            let current = ui.commands.devices["sample"]!
            let line = scope == "new-stop" ? 946 : 1314
            cloud.pauseOnce.insert(line)
            if scope != "success" && scope != "new-stop" { cloud.results[line] = -704040003 }
            ui.commands.requestValue(current,current.field(line)!,scope == "new-stop" ? 60 : 0)
            try await wait("background test write encoded") { cloud.paused[line] != nil && trace.deadlines[line] != nil }
            if scope == "new-stop" {
                ui.commands.requestValue(current,current.field(line)!,80)
                try check(current.following?.value == 80 && cloud.calls.count == 1, "new draft queued before background")
            }
            ui.foreground(false)
            try check(ui.commandContext("sample") == nil && trace.notices.isEmpty, "background cannot authorize or report")
            if scope == "success" {
                cloud.paused.removeValue(forKey:line)?.resume()
                try await wait("success reaches backgrounded controller") { trace.received == [line] }
                let pending = try vault.pending(for:d.target.identity)
                try check(pending == nil && trace.notices.isEmpty, "background result waits for a live scope")
            }
            ui.foreground(true)
            try await wait("same home returns") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
            if scope == "new-home" {
                ui.select(ui.state.homes.first { $0.id == "21" }!)
                try await wait("other home active") { ui.state.load == .loaded && ui.commandContext("sample")?.0.identity.home == "21" }
            } else if scope == "new-account" {
                ui.logout()
                try vault.save(credentials("200"))
                let replacement = MijiaControl(api:cloud,vault:vault)
                replacement.attach()
                defer { replacement.detach() }
                try await wait("replacement account active") {
                    replacement.state.load == .loaded && replacement.commandContext("sample")?.1["userId"] == "200"
                }
                cloud.paused.removeValue(forKey:line)?.resume()
                try await wait("old account callback processed") { trace.received == [line] }
                try check(trace.notices.isEmpty && replacement.commands.notice == nil &&
                          replacement.commands.devices["sample"]?.pending == nil && cloud.calls.count == 1 &&
                          cloud.transports == 1, "old background result cannot enter a new account")
                print("PASS background new-account oldNotice=0 pending=0 writes=1 replay=0")
                continue
            } else if scope == "new-stop" {
                let restored = ui.commands.devices["sample"]!
                try check(restored.sent != nil && restored.pending?.line == 946,
                          "background retention tracks the exact outstanding curtain command")
                ui.commands.requestValue(restored,restored.field(945)!,0)
                try await wait("new stop completes first") { trace.received == [945] && restored.pending == nil }
                cloud.writeReplyFailure = .rejected
            }
            cloud.paused.removeValue(forKey:line)?.resume()
            try await wait("background receipt handled") { trace.received == (scope == "new-stop" ? [945,946] : [line]) }
            if scope == "success" {
                try await wait("background success reconciles") { (try? vault.pending(for:d.target.identity)) == nil }
            }
            let active = ui.commands.devices["sample"]
            let normal = scope == "success" || scope == "reject" || scope == "new-stop"
            let count = scope == "new-stop" ? 2 : 1
            try check(active?.pending == nil && active?.sent == nil &&
                      (!normal || (try? vault.pending(for:d.target.identity)) == nil) &&
                      trace.notices == (scope == "reject" ? ["没成功"] : []) &&
                      cloud.calls.count == count && cloud.transports == count,
                      "background receipt scope and settlement: \(scope)")
            print("PASS background \(scope) notices=\(trace.notices) pending=0 writes=\(count) replay=0")
        }
        let (ui, cloud, d, store) = try await fixture(1314)
        let trace = RenewalReceiptTrace(ui)
        defer { trace.detach(ui,cloud) }
        cloud.pauseNextEncoding = true
        ui.commands.requestValue(d,d.field(1314)!,0)
        try await wait("background pre-encoding operation held") { cloud.pausedEncoding != nil }
        ui.foreground(false)
        ui.foreground(true)
        try await wait("background pre-encoding recovery") { ui.state.load == .loaded }
        let encoding = cloud.pausedEncoding
        cloud.pausedEncoding = nil
        encoding?.resume()
        try await wait("old unencoded write rejected") { cloud.rejectedAtBoundary == 1 }
        let pending = try MijiaVault(store).pending(for:d.target.identity)
        try check(pending == nil && cloud.calls.isEmpty && trace.notices.isEmpty,
                  "background discards unsent operation without replay or pending journal")
        print("PASS background unsent pending=0 writes=0 replay=0")
    }

    static func backgroundCancelsGestures() async throws {
        for line in [1315,248,168] {
            let (ui, cloud, d, _) = try await fixture(line)
            defer { ui.detach() }
            let property = d.field(line)!
            var proof: MijiaPrompt?
            var draft: CheckedContinuation<Void,Never>?
            var finished = false
            defer { draft?.resume() }
            if line == 1315 {
                ui.commands.syntheticDraftDelay = { await withCheckedContinuation { draft = $0 } }
                ui.commands.syntheticDraftFinished = { finished = true }
                ui.commands.stage(d,property,50)
                try await wait("background drag is staged") { draft != nil }
            } else {
                ui.commands.requestValue(d,property,0)
                proof = ui.commands.prompt
                try check(proof != nil, "confirmation is pending at background transition")
                if let proof, line == 248 { ui.commands.beginHold(proof) }
            }
            ui.foreground(false)
            ui.foreground(true)
            try await wait("background gesture scope reloads") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
            if let proof { ui.commands.authorize(proof) }
            if line == 1315 {
                draft?.resume()
                draft = nil
                try await wait("discarded drag callback completed") { finished }
            }
            try check(ui.commands.prompt == nil && ui.commands.notice == nil &&
                      ui.commands.devices["sample"]?.pending == nil && cloud.transports == 0,
                      "uncompleted background gestures cancel silently")
            print("PASS background cancellation property=\(line) notice=0 writes=0")
        }
    }

    static func writeRedirectScope() async throws {
        let (ui, cloud, d, _) = try await fixture(1314,many:true)
        let trace = RenewalReceiptTrace(ui)
        defer { trace.detach(ui,cloud) }
        cloud.useDeviceGate = true
        cloud.writeFailure = .unsafe
        ui.commands.requestValue(d,d.field(1314)!,0)
        try await wait("encoded redirect evaluated") { trace.received == [1314] }
        try check(ui.state.inventory == nil && ui.state.diagnostic == .unsafe &&
                  ui.commandContext("sample") == nil && ui.commandContext("other") == nil &&
                  trace.notices == ["没收到回应"] && cloud.calls.count == 1 && cloud.transports == 1,
                  "encoded redirect reports once and isolates the whole inventory")
        trace.deadlines.removeValue(forKey:1314)?.resume()
        cloud.writeFailure = nil
        cloud.inventoryFailure = .disconnected
        ui.refresh()
        try await wait("temporary failure cannot remove redirect isolation") { ui.state.diagnostic == .disconnected }
        try check(ui.commandContext("other") == nil && cloud.calls.count == 1 && trace.notices == ["没收到回应"],
                  "only a complete inventory can restore other controls")
        cloud.inventoryFailure = nil
        ui.refresh()
        try await wait("complete refresh restores other device") {
            ui.state.load == .loaded && ui.commands.devices["other"]?.readings[1314]?.value == 1
        }
        try check(cloud.calls.count == 1 && cloud.transports == 1, "refresh never retries redirected command")
        let other = ui.commands.devices["other"]!
        ui.commands.requestValue(other,other.field(1314)!,0)
        try await wait("other device explicit new write") { cloud.calls.count == 2 }
        try check(cloud.calls.map(\.0) == ["sample","other"],
                  "only the new action writes to the other eligible device")
        print("PASS encoded redirect: notices=1 isolatedWrites=0 initial=1 recoveryNew=1 replay=0")
    }

    static func lateWriteIsolation() async throws {
        for (mode, failure): (String,MijiaFailure) in [
            ("timeout",.unsafe), ("replacement",.forbidden), ("superseded-stop",.unsafe),
            ("new-inventory",.forbidden), ("new-home",.unsafe), ("new-account",.forbidden),
            ("expired-session",.unsafe)
        ] {
            let clock = SessionTestClock()
            var session = credentials("100")
            if mode == "expired-session" { session["expireTime"] = String(Int(clock.now) + 2) }
            let (ui, cloud, d, store) = try await fixture(mode == "superseded-stop" ? 945 : 1314,
                                                       session:session,sessionTiming:mode == "expired-session" ? clock.timing : .init())
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud); clock.wake() }
            cloud.useDeviceGate = true
            if mode == "new-home" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("both homes loaded for stale signal") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            let target = ui.commands.devices["sample"]!
            let line = mode == "superseded-stop" ? 946 : 1314
            cloud.pauseOnce.insert(line)
            ui.commands.requestValue(target,target.field(line)!,mode == "superseded-stop" ? 60 : 0)
            try await wait("request handed off before late response") { cloud.paused[line] != nil && trace.deadlines[line] != nil }
            if mode == "timeout" || mode == "replacement" {
                trace.deadlines.removeValue(forKey:line)?.resume()
                try await wait("local timeout settles before response") { target.sent == nil }
                if mode == "replacement" {
                    cloud.holdHomeList = true
                    ui.foreground(false)
                    ui.foreground(true)
                    try await wait("replacement before complete inventory") {
                        ui.state.load == .loading && ui.commands.devices["sample"] != nil &&
                        ui.commands.devices["sample"] !== d
                    }
                }
            } else if mode == "superseded-stop" {
                ui.commands.requestValue(target,target.field(945)!,0)
                try await wait("new stop supersedes the old position") { trace.received == [945] && target.sent == nil }
            } else if mode == "new-inventory" {
                ui.refresh()
                try await wait("new complete inventory published") { ui.state.load == .loaded && cloud.deviceHouseRequests.count == 2 }
            } else if mode == "new-home" {
                ui.select(ui.state.homes.first { $0.id == "21" }!)
                try await wait("new home published") { ui.state.load == .loaded && ui.commandContext("sample")?.0.identity.home == "21" }
            } else if mode == "expired-session" {
                try await wait("expiry clock is armed") { clock.duration == 2 }
                clock.now += 2
            } else {
                ui.logout()
                let vault = MijiaVault(store)
                try vault.save(credentials("200"))
                let replacement = MijiaControl(api:cloud,vault:vault)
                replacement.attach()
                defer { replacement.detach() }
                try await wait("new account published") { replacement.commandContext("sample")?.1["userId"] == "200" }
                cloud.writeReplyFailure = failure
                cloud.paused.removeValue(forKey:line)?.resume()
                try await wait("old account error returned") { trace.received == [line] }
                try check(replacement.state.diagnostic == nil && replacement.commandContext("sample") != nil &&
                          trace.notices.isEmpty && cloud.calls.count == 1, "old account error cannot isolate the new account")
                print("PASS late write new-account isolated=false writes=1")
                continue
            }
            let previousNotices = trace.notices
            cloud.writeReplyFailure = failure
            cloud.paused.removeValue(forKey:line)?.resume()
            try await wait("late write error returned") { trace.received.last == line }
            cloud.holdHomeList = false
            let isolate = ["timeout","replacement","superseded-stop"].contains(mode)
            let expired = mode == "expired-session"
            try check((ui.state.inventory == nil) == isolate && (ui.commandContext("sample") == nil) == (isolate || expired) &&
                      (isolate ? ui.state.diagnostic == failure && trace.notices == previousNotices : ui.state.load == .loaded) &&
                      (!expired || (ui.state.diagnostic == nil && trace.notices.isEmpty)) &&
                      (mode != "new-inventory" || !target.denied.contains(line)) &&
                      cloud.calls.count == (mode == "superseded-stop" ? 2 : 1),
                      "late write isolation follows request scope: \(mode)")
            print("PASS late write \(mode) isolated=\(isolate) writes=\(cloud.calls.count) priorNotice=\(previousNotices.count) finalNotice=\(trace.notices.count)")
        }
    }

    static func lateReadIsolation() async throws {
        for (mode, failure): (String,MijiaFailure) in [
            ("direct",.forbidden), ("curtain",.unsafe), ("readback",.forbidden), ("new-list",.unsafe)
        ] {
            let (ui, cloud, d, _) = try await fixture(mode == "curtain" ? 945 : 1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            var observedFailure: MijiaFailure?
            ui.commands.syntheticReadIsolationReceived = { observedFailure = $0 }
            if mode == "curtain" { try await wait("initial curtain read done") { d.curtainTask == nil } }
            cloud.nextDirectFailure = failure
            var readTask: Task<Void,Never>?
            if mode == "curtain" {
                ui.commands.open("sample")
            } else if mode == "readback" {
                ui.commands.requestValue(d,d.field(1315)!,45)
            } else {
                readTask = Task { await ui.commands.read(d,priority:true) }
            }
            try await wait("in-flight read failure is held") { cloud.pausedDirectFailure != nil }
            if mode == "new-list" {
                ui.refresh()
                try await wait("later complete inventory accepted") { ui.state.load == .loaded && cloud.deviceHouseRequests.count == 2 }
            } else {
                let line = mode == "curtain" ? 945 : 1315
                ui.commands.requestValue(d,d.field(line)!,mode == "curtain" ? 0 : 55)
                let count = mode == "readback" ? 2 : 1
                try await wait("new action completes before read failure") { trace.received.count == count }
            }
            cloud.pausedDirectFailure?.resume()
            cloud.pausedDirectFailure = nil
            if let readTask { await readTask.value }
            try await wait("held read fault processed in command layer") {
                cloud.directFailureReplies == 1 && observedFailure == failure
            }
            let isolate = mode != "new-list"
            let writes = mode == "readback" ? 2 : mode == "new-list" ? 0 : 1
            try check((ui.commandContext("sample") == nil) == isolate &&
                      (ui.state.inventory == nil) == isolate && (!isolate || ui.state.diagnostic == failure) &&
                      cloud.calls.count == writes, "read isolation survives value revision only for current scope: \(mode)")
            print("PASS late read \(mode) isolated=\(isolate) writes=\(writes)")
        }
    }

    static func renewalIsolationReceipt() async throws {
        for (failure, notice): (MijiaFailure,String) in [(.unsafe,"没收到回应"),(.forbidden,"没成功")] {
            let (ui, cloud, d, _) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseOnce.insert(1314)
            ui.commands.requestValue(d,d.field(1314)!,0)
            try await wait("original write encoded before renewal") { cloud.paused[1314] != nil }
            cloud.heldRenewal = true
            ui.commandFailure(.auth)
            try await wait("exchange is held") { cloud.renewals == 1 }
            cloud.writeReplyFailure = failure
            cloud.paused.removeValue(forKey:1314)?.resume()
            try await wait("isolation response arrives during exchange") { trace.received == [1314] }
            try check(ui.state.inventory == nil && ui.state.diagnostic == failure &&
                      ui.commandContext("sample") == nil && trace.notices.isEmpty &&
                      cloud.calls.count == 1 && cloud.deviceHouseRequests.count == 1,
                      "renewal records an in-scope isolation signal without enabling stale controls")
            cloud.heldRenewal = false
            try await wait("renewal completes with full inventory") { ui.state.load == .loaded && trace.notices == [notice] }
            try check(cloud.renewals == 1 && cloud.deviceHouseRequests.count == 2 && cloud.calls.count == 1,
                      "new complete inventory supersedes isolation evidence without replay")
            print("PASS renewal \(failure.rawValue) signal recorded in isolation, full reload=1, notices=1 writes=1")
        }
    }

    static func foreignOwnershipOrder() async throws {
        for handoffFirst in [false,true] {
            let (ui, cloud, d, _) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseNextEncoding = true
            cloud.pauseOnce.insert(1315)
            var events = [String]()
            var blockedAtConfirmation = false
            var validAtArrival = false
            cloud.writeHandedOff = { events.append("handed-off") }
            cloud.deviceEnvelope = ["device_info":[["did":"sample","home_id":21]]]
            cloud.inventoryArrival = {
                events.append("arrived")
                validAtArrival = ui.commandContext("sample") != nil
            }
            ui.syntheticOwnershipRejected = {
                events.append("confirmed-foreign")
                blockedAtConfirmation = ui.commandContext("sample") == nil && ui.state.inventory != nil
                if blockedAtConfirmation { events.append("send-blocked-before-hide") }
                if !handoffFirst {
                    cloud.pausedEncoding?.resume()
                    cloud.pausedEncoding = nil
                }
            }
            ui.commands.stage(d,d.field(1315)!,50)
            try await wait("drag awaiting delivery") { cloud.pausedEncoding != nil }
            ui.refresh()
            try await wait("foreign response received but not validated") { cloud.pausedInventoryResponse != nil }
            if handoffFirst {
                cloud.pausedEncoding?.resume()
                cloud.pausedEncoding = nil
                try await wait("writing before ownership was assessed") { cloud.paused[1315] != nil }
            }
            cloud.pausedInventoryResponse?.resume()
            cloud.pausedInventoryResponse = nil
            try await wait("foreign scope hidden") { ui.state.diagnostic == .identity && ui.state.inventory == nil }
            events.append("hidden")
            if handoffFirst {
                cloud.paused.removeValue(forKey:1315)?.resume()
                try await wait("already transmitted response returns") { trace.received == [1315] }
            } else {
                try await wait("no post-confirmation handoff") { cloud.rejectedAtBoundary == 1 }
            }
            let expected = handoffFirst
                ? ["arrived","handed-off","confirmed-foreign","send-blocked-before-hide","hidden"]
                : ["arrived","confirmed-foreign","send-blocked-before-hide","hidden"]
            try check(validAtArrival && blockedAtConfirmation && events == expected &&
                      cloud.calls.count == (handoffFirst ? 1 : 0) && ui.commandContext("sample") == nil,
                      "foreign ownership order: no network handoff after confirmation")
            print("PASS ownership order \(events.joined(separator:",")) writes=\(cloud.calls.count)")
        }
    }

    static func renewalFallbackLoad() async throws {
        for mode in ["retry","again-background","switch","logout","success","retry-fails"] {
            let (ui, cloud, d, _) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            if mode == "switch" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("second home available") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            let initialHomes = cloud.houseRequests
            let initialLists = cloud.deviceHouseRequests.count
            var updated = credentials("100")
            updated["expireTime"] = "4102444801"
            cloud.renewedSession = updated
            cloud.heldRenewal = true
            if mode != "success" { cloud.renewalOutcomes = [.disconnected,nil] }
            ui.commandFailure(.auth)
            try await wait("exchange held before lifecycle change") { cloud.renewals == 1 }
            ui.foreground(false)
            ui.foreground(true)
            ui.refresh()
            ui.refresh()
            ui.commands.requestValue(d,d.field(1314)!,0)
            try check(ui.commandContext("sample") == nil && cloud.houseRequests == initialHomes &&
                      cloud.deviceHouseRequests.count == initialLists && cloud.calls.isEmpty,
                      "foreground and redundant refreshes wait for the held exchange")
            if mode == "again-background" { ui.foreground(false) }
            if mode == "retry-fails" { cloud.inventoryFailure = .disconnected }
            if mode == "switch" {
                ui.select(ui.state.homes.first { $0.id == "21" }!)
                try await wait("explicit new home succeeds") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
            }
            if mode == "logout" { ui.logout() }
            cloud.heldRenewal = false
            try await wait("held exchange finishes") { cloud.completedRenewals >= 1 }
            if mode == "logout" {
                try check(ui.state.page == .login && ui.commandContext("sample") == nil &&
                          cloud.houseRequests == initialHomes && cloud.deviceHouseRequests.count == initialLists &&
                          cloud.renewals == 1 && cloud.transports == 0 && trace.notices.isEmpty,
                          "logout cancels the deferred load and its old callback")
                print("PASS deferred foreground logout homesAdded=0 listsAdded=0 renewals=1 writes=0 replay=0")
                continue
            }
            if mode == "again-background" {
                try await wait("failed exchange stays isolated inactive") { ui.state.diagnostic == .disconnected }
                try check(ui.state.inventory == nil && cloud.houseRequests == initialHomes &&
                          cloud.deviceHouseRequests.count == initialLists && ui.commandContext("sample") == nil,
                          "a second background cancels deferred foreground loading")
                ui.foreground(true)
            }
            if mode == "retry-fails" {
                try await wait("single fallback also fails") { ui.state.load == .failed && cloud.deviceHouseRequests.count == initialLists+1 }
                try check(ui.state.inventory == nil && ui.commandContext("sample") == nil,
                          "a failed fallback remains isolated")
            } else {
                try await wait("one valid list admitted") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
                let expected = mode == "switch" ? credentials("100") : updated
                try check(ui.commandContext("sample")?.1 == expected &&
                          ui.state.inventory?.home.id == (mode == "switch" ? "21" : "20"),
                          "fallback or success admits only its intended home and session")
            }
            let exchanges = mode == "switch" || mode == "success" ? 1 : 2
            try check(cloud.houseRequests == initialHomes+1 && cloud.deviceHouseRequests.count == initialLists+1 &&
                      cloud.renewals == exchanges && cloud.calls.isEmpty && cloud.transports == 0 && trace.notices.isEmpty,
                      "one coalesced load, with bounded renewal and zero writes")
            print("PASS deferred foreground \(mode) homesAdded=1 listsAdded=1 renewals=\(exchanges) writes=0 replay=0")
        }
    }

    static func naturalExpiryRecovery() async throws {
        for mode in ["natural","expired-background","rejected-background","expired-twice"] {
            let wall = SessionTestClock()
            var timing = wall.timing
            var now = ContinuousClock.now + .seconds(10)
            var sleeper: CheckedContinuation<Void,Never>?
            var delay: Duration?
            timing.retryNow = { now }
            timing.retrySleep = { duration in
                delay = duration
                await withCheckedContinuation { sleeper = $0 }
                try Task.checkCancellation()
            }
            let wake = {
                let previous = sleeper
                sleeper = nil
                delay = nil
                previous?.resume()
            }
            var session = credentials("100")
            if mode == "natural" { session["expireTime"] = String(Int(wall.now) + 1) }
            let (ui, cloud, d, _) = try await fixture(1314,session:session,sessionTiming:timing)
            defer { ui.detach(); cloud.heldRenewal = false; wake(); wall.wake() }
            if mode == "natural" {
                cloud.renewedSession = credentials("100")
                try await wait("natural expiry watcher armed") { wall.duration == 1 }
                ui.commandFailure(.limited)
                ui.commandFailure(.limited)
                wall.now += 1
                wall.wake()
                try await wait("natural expiry registers deferred recovery") { delay == .seconds(2) || ui.state.load == .failed }
                try check(delay == .seconds(2), "natural expiry waits and resumes without a 401")
            } else {
                cloud.heldRenewal = true
                if mode != "rejected-background" {
                    var short = credentials("100")
                    short["expireTime"] = String(Int(wall.now)+1)
                    cloud.renewedSession = short
                }
                ui.commandFailure(.auth)
                wall.wake()
                try await wait("first exchange started") { cloud.renewals == 1 }
                ui.foreground(false)
                ui.foreground(true)
                ui.commandFailure(.limited)
                ui.commandFailure(.limited)
                cloud.heldRenewal = false
                try await wait("renewed credential waits for loading") { delay == .seconds(2) }
                ui.foreground(false)
                if mode != "rejected-background" {
                    wall.now += 2
                    cloud.renewedSession = credentials("100")
                    if mode == "expired-twice" {
                        cloud.renewedSession?["expireTime"] = String(Int(wall.now)+1)
                        cloud.holdHomeList = true
                    }
                } else { cloud.homesFailure = .auth }
            }
            ui.commands.requestValue(d,d.field(1314)!,0)
            try check(ui.commandContext("sample") == nil && cloud.houseRequests == 1 &&
                      cloud.deviceHouseRequests.count == 1 && cloud.transports == 0,
                      "no read or control before expiry recovery is allowed")
            now += .seconds(2)
            wake()
            if mode != "natural" {
                try await wait("inactive task has actually departed") { !ui.syntheticRenewalInProgress }
                try check(cloud.houseRequests == 1 && cloud.renewals == 1, "inactive recovery sends nothing")
                ui.foreground(true)
            }
            if mode == "expired-twice" {
                defer { cloud.holdHomeList = false }
                try await wait("replacement published but inventory held") {
                    cloud.renewals == 2 && cloud.houseRequests == 2 && wall.duration == 1
                }
                wall.now += 1
                wall.wake()
                try await wait("second natural expiry stops automatic recovery") { ui.state.load == .failed }
                try check(ui.state.page == .home && ui.commandContext("sample") == nil && cloud.renewals == 2 &&
                          cloud.deviceHouseRequests.count == 1 && cloud.transports == 0,
                          "second expiry neither loops nor authorizes old content")
                print("PASS natural expiry repeated renewals=2 homesAdded=1 listsAdded=0 writes=0 replay=0")
                continue
            }
            let rejected = mode == "rejected-background"
            try await wait("expiry recovery outcome: \(mode)") {
                rejected ? ui.state.page == .expired : ui.state.load == .loaded && ui.commandContext("sample") != nil
            }
            let renewals = mode == "expired-background" ? 2 : 1
            try check(cloud.renewals == renewals && cloud.houseRequests == 2 &&
                      cloud.deviceHouseRequests.count == (rejected ? 1 : 2) && cloud.calls.isEmpty &&
                      cloud.transports == 0, "expiry recovery stays bounded: \(mode)")
            print("PASS natural expiry \(mode) renewals=\(renewals) homesAdded=1 listsAdded=\(rejected ? 0 : 1) writes=0 replay=0")
        }
    }

    static func initialRenewalBackoff() async throws {
        for command in [true,false] {
            var now = ContinuousClock.now + .seconds(10)
            var sleeper: CheckedContinuation<Void,Never>?
            var delay: Duration?
            let (ui, cloud, d, _) = try await fixture(1314,sessionTiming:.init(retryNow:{now},retrySleep:{ duration in
                delay = duration
                await withCheckedContinuation { sleeper = $0 }
                try Task.checkCancellation()
            }))
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud); sleeper?.resume() }
            if command {
                cloud.pauseOnce.insert(1314)
                cloud.writeReplyFailure = .auth
                ui.commands.requestValue(d,d.field(1314)!,0)
                try await wait("command awaits 401") { cloud.paused[1314] != nil && trace.deadlines[1314] != nil }
            } else {
                cloud.holdHomeList = true
                cloud.homesFailure = .auth
                ui.refresh()
                try await wait("list awaits 401") { cloud.houseRequests == 2 }
            }
            let homes = cloud.houseRequests
            ui.commandFailure(.limited)
            if command { cloud.paused.removeValue(forKey:1314)?.resume() }
            else { cloud.holdHomeList = false }
            try await wait("401 recovery scheduled") { sleeper != nil || cloud.renewals > 0 }
            cloud.homesFailure = nil
            let label = command ? "command" : "list"
            try check(delay == .seconds(1) && cloud.renewals == 0 &&
                      ui.state.inventory == nil && ui.commandContext("sample") == nil,
                      "first renewal waits after 401: \(label)")
            ui.commandFailure(.limited)
            ui.refresh()
            ui.commandFailure(.auth)
            ui.network(available:false,changed:true)
            ui.network(available:true,changed:true)
            now += .seconds(1)
            let first = sleeper
            sleeper = nil
            first?.resume()
            try await wait("initial recovery respects extension") { sleeper != nil && delay == .seconds(1) }
            try check(cloud.renewals == 0 && cloud.houseRequests == homes && cloud.deviceHouseRequests.count == 1,
                      "old deadline sends no request")
            now += .seconds(1)
            let second = sleeper
            sleeper = nil
            second?.resume()
            try await wait("first renewal loads once") { ui.state.load == .loaded && cloud.deviceHouseRequests.count == 2 }
            try check(cloud.renewals == 1 && cloud.houseRequests == homes+1 &&
                      cloud.transports == (command ? 1 : 0) && cloud.calls.count == (command ? 1 : 0),
                      "valid renewal does not replay the old 401 operation")
            print("PASS initial 401 \(label) early=0 renewals=1 homesAdded=1 listsAdded=1 originalWrites=\(cloud.calls.count) replay=0")
        }
    }

    static func renewalRecoveryBackoff() async throws {
        for mode in ["extension","already-renewed","expired-new","retry-then-extension","retry-limited","retry-offline","logout","switch","inactive"] {
            var wall = Date().timeIntervalSince1970
            var now = ContinuousClock.now + .seconds(10)
            var sleeper: CheckedContinuation<Void,Never>?
            var delay: Duration?
            let timing = MijiaControl.SessionTiming(now:{wall},retryNow:{now},retrySleep:{ duration in
                delay = duration
                await withCheckedContinuation { sleeper = $0 }
                try Task.checkCancellation()
            })
            let (ui, cloud, d, _) = try await fixture(1314,sessionTiming:timing)
            let wake = {
                let previous = sleeper
                sleeper = nil
                delay = nil
                previous?.resume()
            }
            defer { ui.detach(); cloud.heldRenewal = false; wake() }
            if mode == "switch" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("both homes ready") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            let homes = cloud.houseRequests
            let lists = cloud.deviceHouseRequests.count
            var updated = credentials("100")
            updated["expireTime"] = "4102444801"
            if mode == "expired-new" { updated["expireTime"] = String(Int(wall)+2) }
            cloud.renewedSession = updated
            cloud.heldRenewal = true
            switch mode {
            case "already-renewed", "expired-new": break
            case "retry-limited": cloud.renewalOutcomes = [.disconnected,.limited]
            case "retry-offline": cloud.renewalOutcomes = [.disconnected,.disconnected]
            default: cloud.renewalOutcomes = [.disconnected,nil]
            }
            ui.commandFailure(.auth)
            try await wait("exchange held") { cloud.renewals == 1 }
            ui.foreground(false)
            ui.foreground(true)
            ui.commandFailure(.limited)
            cloud.heldRenewal = false
            try await wait("recovery waits for 429 before any request: \(mode)") { sleeper != nil || cloud.renewals > 1 || ui.state.load == .failed }
            try check(delay == .seconds(1) && cloud.renewals == 1 &&
                      cloud.houseRequests == homes && cloud.deviceHouseRequests.count == lists &&
                      ui.commandContext("sample") == nil, "429 recovery must wait: \(mode)")
            ui.refresh()
            if mode != "retry-then-extension" {
                ui.network(available:false,changed:true)
                ui.network(available:true,changed:true)
            }
            ui.refresh()
            ui.commands.requestValue(d,d.field(1314)!,0)
            try check(cloud.renewals == 1 && cloud.houseRequests == homes && cloud.transports == 0,
                      "manual refresh and reconnect merge without sending before deadline")
            if ["logout","switch","inactive"].contains(mode) {
                if mode == "logout" { ui.logout() }
                else if mode == "switch" {
                    ui.select(ui.state.homes.first { $0.id == "21" }!)
                    ui.refresh()
                    try check(!ui.syntheticRenewalInProgress && cloud.renewals == 1,
                              "new home load respects active backoff")
                }
                else { ui.foreground(false) }
                now += .seconds(1)
                wake()
                if mode == "inactive" {
                    try await wait("inactive recovery actually wakes and exits") { !ui.syntheticRenewalInProgress }
                }
                try check(cloud.renewals == 1 && cloud.houseRequests == homes && cloud.calls.isEmpty &&
                          (mode == "logout" ? ui.state.page == .login : ui.commandContext("sample") == nil),
                          "scope change cancels the deferred recovery")
                print("PASS deferred 429 \(mode) renewals=1 homesAdded=0 listsAdded=0 writes=0 replay=0")
                continue
            }
            if mode == "extension" {
                ui.commandFailure(.limited)
                now += .seconds(1)
                wake()
                try await wait("extended deadline is honored") { delay == .seconds(1) }
                try check(cloud.renewals == 1 && cloud.houseRequests == homes && cloud.transports == 0,
                          "extension allows zero early requests")
            }
            if mode == "retry-then-extension" { cloud.heldRenewal = true }
            if mode == "expired-new" {
                wall += 3
                updated["expireTime"] = "4102444801"
                cloud.renewedSession = updated
            }
            now += .seconds(1)
            wake()
            if mode == "retry-then-extension" {
                try await wait("retry started under the old deadline") { cloud.renewals == 2 }
                ui.commandFailure(.limited)
                cloud.heldRenewal = false
                try await wait("retried recovery waits before loading") { delay == .seconds(2) }
                try check(cloud.houseRequests == homes, "retry response does not bypass a new list deadline")
                now += .seconds(2)
                wake()
            }
            let success = ["extension","already-renewed","expired-new","retry-then-extension"].contains(mode)
            let exchanges = mode == "already-renewed" ? 1 : 2
            try await wait("deferred recovery finishes") {
                ui.state.load == (success ? .loaded : .failed) && sleeper == nil &&
                cloud.completedRenewals == exchanges &&
                (success || ui.state.diagnostic == (mode == "retry-limited" ? .limited : .disconnected))
            }
            let added = success ? 1 : 0
            if mode == "retry-limited" {
                ui.refresh()
                try check(!ui.syntheticRenewalInProgress && cloud.renewals == 2,
                          "manual refresh after repeated 429 respects the new backoff")
            }
            try check(cloud.renewals == exchanges && cloud.houseRequests == homes+added &&
                      cloud.deviceHouseRequests.count == lists+added && cloud.transports == 0 &&
                      (success ? ui.commandContext("sample")?.1 == updated : ui.commandContext("sample") == nil),
                      "deferred recovery is bounded and never replays a write: \(mode)")
            print("PASS deferred 429 \(mode) renewals=\(exchanges) homesAdded=\(added) listsAdded=\(added) writes=0 replay=0")
        }
    }

    static func renewalRequiresValidSession() async throws {
        for trigger in ["401","expiry"] {
            for lifecycle in ["foreground","reconnect"] {
                for outcome in ["success","disconnected","forbidden","rejected"] {
                    let clock = SessionTestClock()
                    var original = credentials("100")
                    if trigger == "expiry" { original["expireTime"] = String(Int(clock.now) + 2) }
                    let (ui, cloud, d, store) = try await fixture(1314,session:original,
                                                                 sessionTiming:trigger == "expiry" ? clock.timing : .init())
                    let trace = RenewalReceiptTrace(ui)
                    defer { trace.detach(ui,cloud); clock.wake() }
                    let vault = MijiaVault(store)
                    var updated = credentials("100")
                    updated["expireTime"] = "4102444801"
                    cloud.renewedSession = updated
                    cloud.rejectedInventorySession = original
                    cloud.heldRenewal = true
                    switch outcome {
                    case "disconnected": cloud.renewalFailure = .disconnected
                    case "forbidden": cloud.renewalOutcomes = [.disconnected,.forbidden]
                    case "rejected": cloud.renewalOutcomes = [.disconnected,.rejected]
                    default: cloud.renewalOutcomes = [.disconnected,nil]
                    }
                    if trigger == "401" { ui.refresh() }
                    else {
                        try await wait("local expiry watcher armed") { clock.duration == 2 }
                        clock.now += 2
                        clock.wake()
                    }
                    try await wait("first exchange held") { cloud.renewals == 1 }
                    let initialHomes = cloud.houseRequests
                    let initialLists = cloud.deviceHouseRequests.count
                    let rejectedReads = trigger == "401" ? 1 : 0
                    if lifecycle == "foreground" { ui.foreground(false); ui.foreground(true) }
                    else { ui.network(available:false,changed:true); ui.network(available:true,changed:true) }
                    ui.refresh()
                    ui.refresh()
                    ui.commands.requestValue(d,d.field(1314)!,0)
                    try check(ui.state.inventory == nil && ui.commandContext("sample") == nil && cloud.houseRequests == initialHomes &&
                              cloud.deviceHouseRequests.count == initialLists && cloud.transports == 0,
                              "held renewal does not load with the old session")
                    cloud.heldRenewal = false
                    switch outcome {
                    case "success":
                        try await wait("valid session restores controls: \(trigger) \(lifecycle)") {
                            ui.state.load == .loaded && ui.commandContext("sample")?.1 == updated
                        }
                    case "disconnected":
                        try await wait("two transport failures stop automatically: \(trigger) \(lifecycle)") {
                            cloud.completedRenewals == 2 && ui.state.load == .failed
                        }
                        let stored = try vault.isCurrentSession(original)
                        try check(ui.state.page == .home && stored && ui.state.inventory == nil &&
                                  ui.commandContext("sample") == nil && cloud.houseRequests == initialHomes &&
                                  cloud.deviceHouseRequests.count == initialLists && cloud.renewals == 2,
                                  "network failure keeps login, isolates controls and does not start a loop")
                        cloud.renewalFailure = nil
                        ui.refresh()
                        try await wait("manual retry obtains a valid session") {
                            ui.state.load == .loaded && ui.commandContext("sample")?.1 == updated
                        }
                    default:
                        try await wait("explicitly rejected credential requires login") { ui.state.page == .expired }
                        try check(ui.state.inventory == nil && ui.commandContext("sample") == nil,
                                  "explicit renewal rejection remains the login path")
                    }
                    let loaded = ["forbidden","rejected"].contains(outcome) ? 0 : 1
                    let exchanges = outcome == "disconnected" ? 3 : 2
                    try check(cloud.renewals == exchanges && cloud.houseRequests == initialHomes+loaded &&
                              cloud.deviceHouseRequests.count == initialLists+loaded &&
                              cloud.rejectedInventoryReads == rejectedReads && cloud.calls.isEmpty &&
                              cloud.transports == 0 && trace.notices.isEmpty,
                              "valid-session recovery counts: \(trigger) \(lifecycle) \(outcome)")
                    if outcome == "success" {
                        try await wait("valid readings allow a fresh user action") {
                            ui.commands.devices["sample"]?.readings[1314]?.value == 1
                        }
                        let current = ui.commands.devices["sample"]!
                        ui.commands.requestValue(current,current.field(1314)!,0)
                        try await wait("new explicit write completes once") { trace.received == [1314] }
                        try check(cloud.calls.count == 1 && cloud.transports == 1 &&
                                  cloud.calls[0].0 == "sample" && cloud.calls[0].1 == 1314 && cloud.calls[0].2 == 0,
                                  "only a new action writes to the validated target")
                    }
                    print("PASS valid renewal \(trigger) \(lifecycle) \(outcome) renewals=\(exchanges) homesAdded=\(loaded) listsAdded=\(loaded) oldInventoryDenied=\(rejectedReads) recoveryWrites=0 freshWrites=\(cloud.calls.count) replay=0")
                }
            }
        }
    }

    static func renewalExtraReceipts() async throws {
        for mode in ["403","reconnect","revoked"] {
            for outcome in mode == "revoked" ? ["reject"] : ["success","reject","unknown"] {
                let (ui, cloud, d, store) = try await fixture(1314)
                let trace = RenewalReceiptTrace(ui)
                defer { trace.detach(ui,cloud) }
                let vault = MijiaVault(store)
                cloud.useDeviceGate = true
                cloud.pauseOnce.insert(1314)
                if outcome == "reject" { cloud.results[1314] = -704040003 }
                if outcome == "unknown" { cloud.writeReplyFailure = .disconnected }
                ui.commands.requestValue(d,d.field(1314)!,0)
                try await wait("receipt recovery test write held") { cloud.paused[1314] != nil }
                if mode == "reconnect" { cloud.heldRenewal = true }
                else { cloud.inventoryFailure = .forbidden }
                ui.commandFailure(.auth)
                try await wait("receipt recovery renewal starts") { cloud.renewals == 1 }
                if mode == "reconnect" { ui.network(available:false,changed:true) }
                else { try await wait("403 inventory is hidden") { ui.state.diagnostic == .forbidden } }
                cloud.paused.removeValue(forKey:1314)?.resume()
                try await wait("result arrives behind isolation") { trace.received == [1314] }
                try check(ui.state.inventory == nil && ui.commandContext("sample") == nil &&
                          trace.notices.isEmpty && cloud.calls.count == 1,
                          "the result must not restore scope while isolated")
                if mode == "reconnect" {
                    ui.network(available:true,changed:true)
                    try check(ui.commandContext("sample") == nil && cloud.houseRequests == 1,
                              "reconnect waits for the still-running exchange")
                    cloud.heldRenewal = false
                } else {
                    cloud.inventoryFailure = nil
                    if mode == "revoked" { cloud.deny = true }
                    ui.refresh()
                }
                try await wait("receipt recovery inventory completes") { ui.state.load == .loaded }
                let lists = mode == "reconnect" ? 2 : 3
                if mode == "revoked" {
                    try check(ui.commandContext("sample") == nil && trace.notices.isEmpty &&
                              ui.commands.devices["sample"] == nil,
                              "revoked route does not present or settle a stale reply")
                } else if outcome == "unknown" {
                    try await wait("unknown receipt follows existing renewal rule") {
                        ui.commands.devices["sample"]?.pending == nil && trace.notices == ["没收到回应"]
                    }
                } else {
                    try await wait("same safe route settles receipt once") {
                        (try? vault.pending(for:d.target.identity)) == nil &&
                        trace.notices == (outcome == "reject" ? ["没成功"] : [])
                    }
                }
                try check(cloud.renewals == 1 && cloud.houseRequests == lists && cloud.deviceHouseRequests.count == lists &&
                          cloud.calls.count == 1 && cloud.transports == 1,
                          "receipt recovery does not resend or make extra inventory requests")
                print("PASS renewal extra \(mode) \(outcome) notices=\(trace.notices) lists=\(lists) writes=1 replay=0")
            }
        }
    }

    static func changedBrightnessDraft() async throws {
        let (ui, cloud, d, _) = try await fixture(1314)
        let brightness = d.field(1315)!
        cloud.useDeviceGate = true
        ui.commands.timeScale = 1
        cloud.samples[1315] = 25
        await ui.commands.read(d)
        cloud.holdTransport = true
        ui.commands.stage(d,brightness,45)
        ui.commands.stage(d,brightness,50)
        cloud.samples[1315] = 40
        await ui.commands.read(d)
        try check(d.readings[1315]?.value == 40 && d.draft?.value == 50, "external value changes while the draft is active")
        try await wait("latest drag reaches its encoding gate") { cloud.transports == 1 }
        d.readings[1315] = .init(value:42,when:.now)
        cloud.holdTransport = false
        try await wait("new absolute drag writes despite external change") { cloud.calls.count == 1 }
        try check(cloud.calls[0].0 == "sample" && cloud.calls[0].1 == 1315 && cloud.calls[0].2 == 50,
                  "only the latest dragged value goes to its exact target")
        ui.detach()
        print("PASS absolute brightness: external reading 40, sends only requested 50")
    }

    static func pollingFailureIsolation() async throws {
        let (ui, cloud, d, _) = try await fixture(1314)
        cloud.useDeviceGate = true
        cloud.bundleFailure = .unsafe
        let before = cloud.propertyRequests.count
        ui.commands.synchronize()
        try await wait("next batched poll reached transport") { cloud.propertyRequests.count > before }
        await Task.yield()
        try check(ui.state.load == .failed && ui.state.inventory == nil && ui.commandContext("sample") == nil,
                  "polling redirect isolates the current scope")
        ui.commands.requestValue(d,d.field(1314)!,0)
        try check(cloud.calls.isEmpty, "isolated polling scope cannot send")
        cloud.bundleFailure = nil
        ui.refresh()
        try await wait("polling isolation recovers through inventory") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
        try check(cloud.calls.isEmpty, "polling recovery never replays")
        let fresh = ui.commands.devices["sample"]!
        ui.commands.requestValue(fresh,d.field(1314)!,0)
        try await wait("fresh click after poll recovery") { cloud.calls.count == 1 }
        ui.detach()
        print("PASS polling redirect: hidden, no writes or replay, fresh write=1")
    }

    static func malformedAndUnknownWire() async throws {
        for failure: MijiaFailure in [.invalid,.storage,.signing,.unexpectedResponse] {
            let (ui, cloud, d, _) = try await fixture(1314)
            cloud.useDeviceGate = true
            if failure == .invalid { cloud.inventoryJSON = Data("{\"device_info\":[".utf8) }
            else { cloud.inventoryFailure = failure }
            ui.refresh()
            try await wait("bad device list completes") { ui.state.load == .failed }
            ui.commands.requestValue(d,d.field(1314)!,0)
            try check(ui.state.diagnostic == failure && (ui.state.inventory != nil) == (failure == .invalid) &&
                      ui.commandContext("sample") == nil && cloud.calls.isEmpty &&
                      cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == 2,
                      "truncated JSON stays display-only and unknown app errors hide scope")
            cloud.inventoryJSON = nil
            cloud.inventoryFailure = nil
            ui.refresh()
            try await wait("good inventory after bad wire") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
            let fresh = ui.commands.devices["sample"]!
            try check(cloud.calls.isEmpty && cloud.transports == 0, "successful refresh never replays old taps")
            ui.commands.requestValue(fresh,d.field(1314)!,0)
            try await wait("fresh tap after invalid data") { cloud.calls.count == 1 }
            try check(cloud.houseRequests == 3 && cloud.deviceHouseRequests.count == 3, "one explicit refresh recovers")
            ui.detach()
        }
        print("PASS wire errors: truncated JSON, storage, signing and unknown each block old writes, recover with one fresh tap")
    }

    static func writeFailureIsolation() async throws {
        for failure: MijiaFailure in [.forbidden,.rejected,.unexpectedResponse,.signing,.disconnected,.limited] {
            let (ui, cloud, d, _) = try await fixture(945)
            cloud.useDeviceGate = true
            cloud.writeFailure = failure
            let motor = d.field(945)!
            ui.commands.requestValue(d,motor,0)
            try await wait("one write and outcome \(failure)") { cloud.calls.count == 1 && d.sent == nil }
            let retain = failure == .disconnected || failure == .limited
            let known = failure == .forbidden || failure == .rejected || failure == .limited
            try check((ui.commandContext("sample") != nil) == retain &&
                      (ui.state.inventory != nil) == retain &&
                      ui.commands.notice == (known ? "没成功" : "没收到回应"),
                      "write refusal versus temporary failure keeps the correct scope and notice")
            if !retain {
                ui.commands.requestValue(d,motor,1)
                try check(cloud.calls.count == 1 && cloud.transports == 1, "isolated write cannot be repeated")
                cloud.writeFailure = nil
                ui.refresh()
                try await wait("write scope recovers") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
                try check(cloud.calls.count == 1, "refresh does not retry the first write")
                let fresh = ui.commands.devices["sample"]!
                ui.commands.requestValue(fresh,motor,1)
                try await wait("new write after explicit recovery") { cloud.calls.count == 2 }
            }
            ui.detach()
        }
        print("PASS write errors: rejection and unknown isolate, 5xx/429 retain, no replay after recovery")
    }

    private static func malformedInventoryKeepsSafeDisplay() async throws {
        let (ui, cloud, d, _) = try await fixture(1314)
        let lamp = d.field(1314)!
        cloud.useDeviceGate = true
        cloud.holdTransport = true
        ui.commands.requestValue(d,lamp,0)
        try await wait("write waiting at the transport") { cloud.transports == 1 }
        cloud.deviceEnvelope = ["device_info": "invalid"]
        ui.refresh()
        try await wait("invalid inventory") { ui.state.load == .failed }
        let row = ui.state.inventory?.devices.first { $0.id == "sample" }
        try check(row != nil && ui.state.canBrowseRows, "malformed same-home refresh retains the verified display")
        try check(ui.commandContext("sample") == nil, "send context rejects visible cached list while awaiting current inventory")
        ui.beginReview("sample")
        cloud.holdTransport = false
        try await wait("encoding rejects the held write") { cloud.rejectedAtBoundary == 1 }
        try check(ui.state.review == nil && cloud.calls.isEmpty, "malformed inventory admits neither cards nor queued writes")
        cloud.deviceEnvelope = nil
        ui.refresh()
        try await wait("verified recovery") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
        let current = ui.commands.devices["sample"]!
        try check(cloud.calls.isEmpty && current.pending == nil && current.value(lamp) == 1,
                  "successful retry preserves this run's reading and does not replay")
        ui.commands.requestValue(current,lamp,0)
        try await wait("new tap after verified retry") { cloud.calls.count == 1 }
        ui.detach()
        print("PASS malformed same-home list retains rows, rejects direct context and held encoding, then accepts one fresh tap")
    }

    static func expiredCardBeforeWatcher() async throws {
        let clock = SessionTestClock()
        var session = credentials("100")
        session["expireTime"] = String(Int(clock.now) + 2)
        let (ui, cloud, _, _) = try await fixture(1314,session:session,sessionTiming:clock.timing)
        defer { ui.detach(); clock.wake() }
        try await wait("card test watcher armed") { clock.duration == 2 }
        let row = ui.state.inventory!.devices.first { $0.id == "sample" }!
        try check(ui.canOpenControls(row), "valid card advertises controls before the deadline")
        clock.now += 2
        ui.beginReview(row.id)
        try check(!ui.canOpenControls(row) && ui.state.review == nil &&
                  ui.commandContext(row.id) == nil && cloud.transports == 0 && cloud.renewals == 0,
                  "direct card capability matches actual admission at expiry before the watcher resumes")
        print("PASS expiry boundary: expired card and write gate agree before timer callback")
    }

    static func expiryWhileIdle() async throws {
        let clock = SessionTestClock()
        var session = credentials("100")
        session["expireTime"] = String(Int(clock.now) + 2)
        let (ui, cloud, d, _) = try await fixture(1314,session:session,sessionTiming:clock.timing)
        var writeDeadline: CheckedContinuation<Void,Never>?
        ui.commands.syntheticDeadline = { _ in await withCheckedContinuation { writeDeadline = $0 } }
        defer {
            ui.commands.syntheticDeadline = nil
            writeDeadline?.resume()
            cloud.pausedEncoding?.resume()
            cloud.heldRenewal = false
            ui.detach()
            clock.wake()
        }
        cloud.useDeviceGate = true
        cloud.heldRenewal = true
        cloud.renewedSession = credentials("100")
        cloud.pauseNextEncoding = true
        ui.commands.requestValue(d,d.field(1314)!,0)
        try await wait("write held before local expiry") {
            cloud.pausedEncoding != nil && clock.duration == 2 && writeDeadline != nil
        }
        try check(cloud.transports == 1 && cloud.renewals == 0 && ui.commandContext("sample") != nil,
                  "the watcher and delivery are armed while the old session is still valid")
        clock.now += 1
        clock.wake()
        try await wait("early timer wake schedules the remaining interval") { clock.duration == 1 }
        try check(cloud.renewals == 0 && ui.commandContext("sample") != nil,
                  "an early wake does not renew or invalidate the live session")
        clock.now += 1
        clock.wake()
        try await wait("idle foreground recognizes expiry without refresh") { cloud.renewals == 1 }
        try check(ui.state.inventory == nil && ui.commandContext("sample") == nil &&
                  cloud.houseRequests == 1 && cloud.deviceHouseRequests.count == 1,
                  "expiry isolates before any refreshed inventory")
        let encoding = cloud.pausedEncoding
        cloud.pausedEncoding = nil
        encoding?.resume()
        try await wait("old delivery rejects after expiry") { cloud.rejectedAtBoundary == 1 }
        ui.commands.syntheticDeadline = nil
        writeDeadline?.resume()
        writeDeadline = nil
        cloud.heldRenewal = false
        try await wait("renewed list") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
        try check(cloud.renewals == 1 && cloud.calls.isEmpty && cloud.transports == 1 &&
                  cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == 2, "expiry never replays")
        let fresh = ui.commands.devices["sample"]!
        ui.commands.requestValue(fresh,fresh.field(1314)!,0)
        try await wait("fresh manual write after idle expiry") { cloud.calls.count == 1 }
        try check(cloud.calls[0].0 == "sample" && cloud.calls[0].1 == 1314 && cloud.calls[0].2 == 0,
                  "fresh tap keeps its exact target")
        try await wait("renewed watcher is armed") { clock.duration != nil }
        print("PASS idle expiry: renewals=1, homes=2 lists=2, retained write rejected=1, replay=0, fresh write=1")
    }

    static func redirectedWrite() async throws {
        for line in [1314, 945, 1239, 817] {
            let (ui, cloud, d, _) = try await fixture(line)
            cloud.useDeviceGate = true
            ui.commands.timeScale = 1
            cloud.writeFailure = .unsafe
            let announcement = ui.commands.announcementID
            ui.commands.requestValue(d,d.field(line)!,0)
            try await wait("redirect settles after one send") { cloud.calls.count == 1 && d.sent == nil }
            try check(ui.commands.notice == "没收到回应" && !d.failure && cloud.calls[0].1 == line &&
                      ui.commands.announcementID == announcement && !d.unknown && d.pending == nil &&
                      ui.state.inventory == nil && ui.commandContext("sample") == nil,
                      "encoded redirect is an unknown result with one notice")
            try await Task.sleep(for:.milliseconds(100))
            try check(cloud.calls.count == 1 && cloud.transports == 1 && cloud.renewals == 0,
                      "redirect cannot replay or renew the command")
            ui.detach()
        }
        print("PASS redirected writes: lamp, curtain and two action types each write once with unknown result")
    }

    static func requestFailureScopes() async throws {
        let errors: [MijiaFailure] = [.disconnected, .limited, .forbidden, .rejected, .unexpectedResponse, .invalid, .unsafe]
        let cases = [false, true].flatMap { homes in errors.map { (homes, $0) } }
        for (homes, failure) in cases {
            let (ui, cloud, original, _) = try await fixture(1314)
            let lamp = original.field(1314)!
            cloud.useDeviceGate = true
            if homes { cloud.homesFailure = failure }
            else { cloud.inventoryFailure = failure }
            ui.refresh()
            try await wait("list error \(failure)") { ui.state.load == .failed }
            let retain = failure == .disconnected || failure == .limited
            try check((ui.state.inventory != nil) == (retain || failure == .invalid) &&
                      (ui.commandContext("sample") != nil) == retain &&
                      cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == (homes ? 1 : 2) &&
                      cloud.calls.isEmpty, "read outcome controls display and write scope")
            cloud.results[1314] = -704040003
            if let d = ui.commands.devices["sample"] {
                ui.commands.requestValue(d,d.field(1314)!,0)
                try await wait("fresh click in verified scope") { cloud.calls.count == 1 && d.sent == nil }
            }
            try check(cloud.calls.count == (retain ? 1 : 0), "read error scope permits only an explicit eligible write")
            try await wait("rate backoff ends before retry") { !ui.commandBackoff }
            cloud.homesFailure = nil
            cloud.inventoryFailure = nil
            cloud.holdHomeList = true
            ui.foreground(false)
            ui.foreground(true)
            try await wait("retry homes suspended") { cloud.houseRequests == 3 }
            try check((ui.commandContext("sample") != nil) == retain,
                      "foreground refresh cannot restore a scope already isolated")
            cloud.holdHomeList = false
            try await wait("valid refresh restores inventory") {
                ui.state.load == .loaded && ui.commands.devices["sample"]?.value(lamp) == 1
            }
            let total = retain ? 1 : 0
            try check(cloud.calls.count == total, "recovery does not replay the failed stage")
            let d = ui.commands.devices["sample"]!
            ui.commands.requestValue(d,lamp,0)
            try await wait("fresh click after valid refresh") { cloud.calls.count == total+1 }
            try check(cloud.calls.allSatisfy { $0.0 == "sample" && $0.1 == 1314 && $0.2 == 0 },
                      "only the explicit lamp toggles reach the expected target")
            ui.detach()
        }
        for failure: MijiaFailure in [.disconnected, .limited, .forbidden, .rejected, .unexpectedResponse] {
            let (ui, cloud, d, _) = try await fixture(945)
            var deadline: CheckedContinuation<Void,Never>?
            var feedback: (notice: String, denied: Bool, backoff: Bool)?
            ui.commands.syntheticDeadline = { _ in await withCheckedContinuation { deadline = $0 } }
            ui.changed = { _ in
                if feedback == nil, d.sent == nil, let notice = ui.commands.notice {
                    feedback = (notice,d.denied.contains(945),ui.commandBackoff)
                }
            }
            defer {
                ui.changed = nil
                ui.commands.syntheticDeadline = nil
                deadline?.resume()
                cloud.paused.removeValue(forKey:945)?.resume()
                ui.detach()
            }
            cloud.useDeviceGate = true
            cloud.writeReplyFailure = failure
            cloud.pauseOnce.insert(945)
            ui.commands.requestValue(d,d.field(945)!,0)
            try await wait("encoded write and watchdog held \(failure)") {
                cloud.calls.count == 1 && cloud.paused[945] != nil && deadline != nil
            }
            cloud.paused.removeValue(forKey:945)?.resume()
            try await wait("write result \(failure)") { feedback != nil }
            let unknown = failure == .disconnected || failure == .unexpectedResponse
            try check(feedback?.notice == (unknown ? "没收到回应" : "没成功") &&
                      feedback?.denied == (failure == .forbidden) &&
                      feedback?.backoff == (failure == .limited) &&
                      cloud.transports == 1 && cloud.renewals == 0 && cloud.calls[0].1 == 945,
                      "write distinguishes uncertainty, explicit rejection and rate limit")
            print("I1_QA5_WRITE \(failure.rawValue) calls=\(cloud.calls.count) notice=\(feedback?.notice ?? "-") backoff=\(feedback?.backoff == true)")
        }
        print("PASS request failures: transient and rate-limited inventory keep scope, rejection and redirect isolate; write errors submit once")
    }

    static func optionalInventoryFailure() async throws {
        for failure: MijiaFailure in [.identity,.unsafe,.forbidden,.rejected,.unexpectedResponse,.invalid] {
            let (ui, cloud, old, _) = try await fixture(202)
            cloud.useDeviceGate = true
            if failure == .identity { cloud.bundleHome = 21 }
            else { cloud.bundleFailure = failure }
            ui.refresh()
            try await wait("optional lamp response isolates \(failure)") { ui.state.load == .failed }
            let power = old.field(202)!
            ui.commands.requestValue(old,power,0)
            try check(ui.state.diagnostic == failure && (ui.state.inventory != nil) == (failure == .invalid) &&
                      ui.commandContext("sample") == nil && cloud.calls.isEmpty &&
                      cloud.houseRequests == 2 && cloud.deviceHouseRequests.count == 2,
                      "unsafe optional read follows its inventory failure policy")
            cloud.bundleHome = nil
            cloud.bundleFailure = nil
            ui.refresh()
            try await wait("valid list and optional response") { ui.state.load == .loaded && ui.commandContext("sample") != nil }
            try check(cloud.calls.isEmpty && cloud.transports == 0, "recovering optional read cannot replay")
            let current = ui.commands.devices["sample"]!
            ui.commands.requestValue(current,power,0)
            try await wait("new click after safe optional read") { cloud.calls.count == 1 }
            try check(cloud.calls[0].0 == "sample" && cloud.calls[0].1 == 202 && cloud.calls[0].2 == 0 &&
                      cloud.houseRequests == 3 && cloud.deviceHouseRequests.count == 3, "optional recovery uses the exact target")
            ui.detach()
        }
        let (ui, cloud, original, _) = try await fixture(202)
        cloud.useDeviceGate = true
        cloud.pauseNextBundle = true
        var renewed = credentials("100")
        renewed["expireTime"] = "4102444801"
        cloud.renewedSession = renewed
        ui.refresh()
        try await wait("old session optional read held") { cloud.pausedBundle != nil }
        ui.commandFailure(.auth)
        try await wait("new session loaded") {
            ui.state.load == .loaded && ui.commandContext("sample")?.1 == renewed
        }
        cloud.pausedBundle?.resume()
        cloud.pausedBundle = nil
        let fresh = ui.commands.devices["sample"]!
        ui.commands.requestValue(fresh,original.field(202)!,0)
        try await wait("new tap survives old affiliation error") {
            cloud.delayedBundleFaults == 1 && cloud.calls.count == 1
        }
        try check(ui.state.load == .loaded && ui.state.diagnostic == nil &&
                  ui.commandContext("sample")?.1 == renewed && cloud.renewals == 1 &&
                  cloud.houseRequests == 3 && cloud.deviceHouseRequests.count == 3,
                  "late affiliation response cannot invalidate the renewed session")
        ui.detach()
        print("PASS optional lights: foreign home, redirect, refusal and malformed response isolate, no replay, fresh write=1 per case")
    }

    static func recoveredRefreshDoesNotReplay() async throws {
        let (ui, cloud, d, _) = try await fixture(1314)
        let trace = RenewalReceiptTrace(ui)
        defer { trace.detach(ui,cloud) }
        let key = d.field(1314)!
        cloud.useDeviceGate = true
        cloud.pauseNextEncoding = true
        ui.commands.requestValue(d,key,0)
        try await wait("network-failure write and watchdog held") {
            cloud.pausedEncoding != nil && trace.deadlines[key.line] != nil
        }
        cloud.failInventory = true
        ui.refresh()
        try await wait("same-home device list fails") { ui.state.load == .failed }
        try check(ui.state.canBrowseRows && ui.state.inventory?.devices.contains { $0.id == "sample" } == true,
                  "ordinary same-home failure retains the verified display")
        try check(ui.commandContext("sample") != nil, "ordinary network failure retains verified write context")
        let available = ui.commands.devices["sample"]!
        cloud.results[key.line] = -704040003
        let encoding = cloud.pausedEncoding
        cloud.pausedEncoding = nil
        encoding?.resume()
        try await wait("original confirmed operation encodes after temporary failure") {
            trace.received == [key.line] && cloud.calls.count == 1 && available.pending == nil
        }
        trace.deadlines.removeValue(forKey:key.line)?.resume()
        try check(available === d && cloud.transports == 1 && cloud.rejectedAtBoundary == 0,
                  "the same delivery continues once without replay")
        cloud.results[key.line] = nil
        cloud.failInventory = false
        cloud.holdInventory = true
        ui.refresh()
        try await wait("retry device list held") { cloud.deviceHouseRequests.count == 3 }
        try check(ui.state.canBrowseRows && ui.commandContext("sample") != nil && cloud.calls.count == 1,
                  "ordinary retry leaves existing verified scope available")
        cloud.holdInventory = false
        try await wait("fresh list and current device ready") {
            ui.state.load == .loaded && ui.commands.devices["sample"]?.value(key) == 1
        }
        try await Task.sleep(for:.milliseconds(160))
        let recovered = ui.commands.devices["sample"]!
        try check(cloud.calls.count == 1 && recovered.following == nil && recovered.pending == nil,
                  "refresh success does not replay the earlier write")
        ui.commands.requestValue(recovered,key,0)
        try await wait("new user tap after recovery") { cloud.calls.count == 2 && recovered.pending == nil }
        try check(cloud.calls.allSatisfy { $0.0 == "sample" && $0.1 == key.line && $0.2 == 0 },
                  "a new explicit tap sends exactly once to the same live device")
        print("PASS recovered refresh: original admitted delivery=1, replay=0, fresh recovered=1 to sample")
    }

    private static func panelSplitRows() async throws {
        let leftPanel = MijiaCatalog.properties.first { $0.line == 394 }!
        let leftWall = MijiaCatalog.properties.first { $0.line == 973 }!
        let power = MijiaCatalog.properties.first { $0.model == "xiaomi.aircondition.m16" && $0.isPower }!
        let fake = PropertyCloud(leftPanel.model, leftPanel.specs[0])
        fake.useDeviceGate = true
        let split: [(String, String, MijiaProperty)] = [
            ("panel.s12", "离家", leftPanel), ("panel.s10", "回家", leftPanel), ("panel.s11", "空调", leftPanel),
            ("wall.s2", "厨房顶灯", leftWall), ("wall.s3", "厕所顶灯", leftWall), ("wall.s4", "厕所排气扇", leftWall)
        ]
        let supported = [("panel", "面板父卡", leftPanel), ("wall", "三开父卡", leftWall), ("ac", "空调", power)]
        let ambiguous = ("plain-panel-channel", "空调", leftPanel)
        let unbound = split + [ambiguous]
        func row(_ id: String, _ name: String, _ property: MijiaProperty, pid: Int) -> JSON {
            ["did":id, "name":name, "model":property.model, "spec_type":property.specs[0], "pid":pid,
             "room_id":"7", "isOnline":true]
        }
        let padding: [JSON] = (1...48).map { ["did":"other-\($0)", "name":"其他 \($0)", "isOnline":true] }
        fake.customDevices = unbound.map { row($0.0,$0.1,$0.2,pid:21) } +
            supported.map { row($0.0,$0.1,$0.2,pid:$0.0 == "ac" ? 21 : 16) } + padding
        fake.devices = (unbound + supported).map(\.0)
        fake.omittedSplitRows = Set(split.map(\.0))
        for (id, _, p) in supported + [ambiguous] {
            let properties = MijiaCatalog.fields(model:p.model,spec:p.specs[0]) +
                MijiaCatalog.additional(model:p.model,spec:p.specs[0])
            fake.deviceProperties[id] = properties
            for field in properties where field.readable && !field.isTime {
                fake.samples[field.line] = field.isSwitch ? 1 : field.choices.first.map(Double.init) ?? field.minimum
            }
        }
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:fake,vault:vault)
        ui.attach()
        try await wait("52 single-inventory rows") { ui.state.load == .loaded }
        let list = ui.state.inventory!
        try check(list.devices.count == 52 && fake.deviceHouseRequests.count == 1 &&
                  fake.lastInventoryPayload?["get_split_device"] as? Bool == false &&
                  ["support_smart_home","get_cariot_device","get_third_device"].allSatisfy {
                      fake.lastInventoryPayload?[$0] as? Bool == true
                  }, "52 rows returned by list B; remaining request flags retained")
        for (did, name, property) in split {
            try check(!list.devices.contains { $0.id == did } && !MijiaCommandTarget.canAddress(did),
                      "unrequested split is absent from list and has no writable route")
            ui.beginReview(did)
            try check(ui.state.review == nil && ui.commandContext(did) == nil && ui.commands.devices[did] == nil &&
                      !fake.propertyRequests.joined().contains { $0["did"] as? String == did }, "split has no card and no read")
            let forged = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",
                                       did:did,model:property.model,parent:nil,parentModel:nil)
            let target = MijiaCommandTarget(identity:forged,spec:property.specs[0],epoch:UUID())
            let lines = property.line == 394 ? [394,397,400] : [973,976,979]
            for line in lines {
                let key = MijiaCatalog.properties.first { $0.line == line }!
                do {
                    _ = try await fake.submit(.adversarial(target,property:key,value:0),session:credentials("100"))
                    throw Failure(message:"split encoded successfully: \(did)")
                } catch MijiaFailure.unsafe {}
            }
            try check(!fake.calls.contains { $0.0 == did }, "split writes remain zero")
            print("PASS 58/52 \(name) \(did): absent, address=no, card=no, read=0, write=0")
        }
        for (did, _, property) in supported {
            ui.beginReview(did)
            let d = ui.commands.devices[did]!
            let lines = property.line == 394 ? [394,397,400] : property.line == 973 ? [973,976,979] : [property.line]
            try check(ui.state.review?.identity.did == did, "verified parent or independent AC")
            for (index,line) in lines.enumerated() {
                let key = d.field(line)!
                try await wait("positive device state") { d.readings[line]?.value == 1 }
                try check(ui.commands.selectable(d,key,0), "known valid device key is selectable")
                ui.commands.requestValue(d,key,0)
                try await wait("positive device send") { fake.calls.filter { $0.0 == did }.count == index + 1 && d.pending == nil }
                try check(fake.calls.last?.1 == line, "one exact command per positive key")
            }
            ui.cancelReview()
        }
        ui.beginReview(ambiguous.0)
        let opaque = ui.commands.devices[ambiguous.0]!
        try await wait("opaque channel reading") { opaque.readings[leftPanel.line] != nil }
        ui.commands.requestValue(opaque,leftPanel,1 - opaque.value(leftPanel)!)
        try await wait("opaque channel synthetic risk") { fake.calls.count == 8 && opaque.pending == nil }
        try check(ui.state.review?.identity.did == ambiguous.0 && fake.calls.last?.0 == ambiguous.0,
                  "opaque row without parent or suffix cannot be distinguished from a root")
        ui.cancelReview()
        try check(fake.calls.count == 8 && fake.rejectedAtBoundary == 18, "combined exact write totals")
        fake.omittedSplitRows = []
        ui.refresh()
        try await wait("unexpected split rows returned in second refresh") {
            fake.deviceHouseRequests.count == 2 && ui.state.load == .loaded
        }
        let splitIDs = Set(split.map(\.0))
        try check(ui.state.inventory?.devices.count == 52 &&
                  ui.state.inventory?.devices.allSatisfy { !splitIDs.contains($0.id) } == true &&
                  ui.state.inventory?.devices.contains { $0.id == "ac" } == true &&
                  !fake.propertyRequests.joined().contains { ($0["did"] as? String).map(splitIDs.contains) == true } &&
                  fake.calls.count == 8, "unexpected split rows remain hidden with zero read/write, independent AC retained")
        print("PASS unexpected split rows: visible=0, read=0, write=0, independent AC retained")
        ui.detach()
        print("PASS 58/52 panel parent=3, three-key parent=3, independent AC=1, opaque row without suffix or parent=1")
    }

    private static func reviewedControlRecovery() async throws {
        let (ui, api, d, _) = try await fixture(1314)
        let lamp = d.field(1314)!, brightness = d.field(1315)!
        d.readings[lamp.line] = .init(value:1, when:.now - .seconds(60))
        try check(ui.commands.selectable(d,brightness,30), "known-on brightness survives stale power")
        api.failPropertyReads = true
        await ui.commands.read(d)
        try check(ui.commands.selectable(d,brightness,30), "ordinary brightness still works after one failed poll")
        api.failPropertyReads = false
        api.samples[lamp.line] = 0
        await ui.commands.read(d)
        try check(!ui.commands.selectable(d,brightness,30), "confirmed off remains a prerequisite failure")
        ui.commands.requestValue(d,lamp,1)
        try await wait("known lamp-on result") { api.calls.count == 1 && d.pending == nil }
        try check(ui.commands.selectable(d,brightness,30), "brightness works immediately after the confirmed on receipt")
        ui.foreground(false)
        api.holdHomeList = true
        ui.foreground(true)
        let restored = ui.commands.devices["sample"]!
        try check(ui.state.load == .loading && ui.commandContext("sample")?.0.identity.home == "20" &&
                  restored.target.epoch != d.target.epoch, "verified same-home scope resumes while list refresh is pending")
        api.holdHomeList = false
        try await wait("foreground refresh finishes") { ui.state.load == .loaded }
        try check(api.calls.count == 1, "foreground refresh cannot replay prior commands")
        ui.detach()

        for line in [945, 684] {
            let (screen, cloud, curtain, _) = try await fixture(line)
            let motor = curtain.field(line)!
            var deadline: CheckedContinuation<Void,Never>?
            var waitingForReceipt = true
            var sawOfflineReceipt = false
            screen.changed = { _ in
                if curtain.offline && curtain.pending == nil { sawOfflineReceipt = true }
            }
            screen.commands.syntheticDeadline = { _ in
                if waitingForReceipt { await withCheckedContinuation { deadline = $0 } }
            }
            defer {
                waitingForReceipt = false
                deadline?.resume()
                screen.commands.syntheticDeadline = nil
                screen.changed = nil
            }
            cloud.results[line] = -704042011
            cloud.failPropertyReads = true
            cloud.pauseOnce.insert(line)
            screen.commands.requestValue(curtain,motor,1)
            try await wait("offline motor sent before releasing receipt") { cloud.paused[line] != nil && deadline != nil }
            cloud.paused.removeValue(forKey:line)?.resume()
            try await wait("offline motor receipt") { sawOfflineReceipt }
            try check(curtain.offline && curtain.pending == nil && cloud.calls.count == 1,
                      "the offline reply remains authoritative until the cloud recovers")
            waitingForReceipt = false
            deadline?.resume()
            deadline = nil
            screen.commands.syntheticDeadline = nil
            cloud.failInventory = true
            screen.refresh()
            try await wait("inventory failure cannot clear offline") { screen.state.load == .failed }
            guard let restricted = screen.commands.devices["sample"] else {
                throw Failure(message:"ordinary list failure retains the offline curtain")
            }
            screen.commands.requestValue(restricted,motor,2)
            try check(curtain.offline && restricted.offline && !screen.commands.selectable(restricted,motor,2) &&
                      screen.state.canBrowseRows && cloud.calls.count == 1,
                      "cached positive list cannot clear real offline evidence or authorize a write")
            cloud.failInventory = false
            cloud.failPropertyReads = false
            cloud.results[line] = nil
            screen.refresh()
            try await wait("current online confirms recovery") { screen.state.load == .loaded && screen.commands.devices["sample"]?.offline == false }
            let restored = screen.commands.devices["sample"]!
            screen.commands.requestValue(restored,motor,2)
            try await wait("explicit motor write after recovery") { cloud.calls.count == 2 }
            try check(cloud.calls.allSatisfy { $0.0 == "sample" && $0.1 == line }, "motor-only recovery uses intact target")
            screen.detach()
        }
        print("PASS reviewed recovery: slow/missed lamp power, immediate on, foreground, M58 and M28 offline-to-online")
    }

    private static func threeKeyMissingRows() async throws {
        let left = MijiaCatalog.properties.first { $0.line == 973 }!
        let cloud = PropertyCloud(left.model, left.specs[0])
        let keys = [973, 976, 979]
        cloud.reversePropertyRows = true
        cloud.integerSwitches = true
        cloud.samples[973] = 1
        cloud.samples[976] = 0
        cloud.samples[979] = 1
        cloud.missing = [979]
        let rows: [JSON] = ["sample", "sample.s2", "sample.s3", "sample.s4"].map {
            ["did": $0, "model": left.model, "name": "合成-" + $0, "spec_type": left.specs[0],
             "room_id": "7", "isOnline": true, "pid": $0 == "sample" ? 0 : 21]
        }
        cloud.customDevices = rows
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        try await wait("first two wall keys") { ui.commands.devices["sample"]?.readings[976]?.value == 0 }
        let d = ui.commands.devices["sample"]!
        try check(d.readings[973]?.value == 1 && d.value(d.field(979)!) == nil &&
                  !ui.commands.selectable(d, d.field(979)!, 0), "unknown remains unknown on first read")
        cloud.missing = []
        await ui.commands.read(d)
        try check(keys.map { d.readings[$0]?.value } == [1, 0, 1], "reverse wire order resolves by service/key")
        for line in keys {
            let old = d.readings[line]!
            let p = d.field(line)!
            cloud.missing = [line]
            cloud.samples[line] = 1 - old.value
            await ui.commands.read(d)
            try check(d.value(p) == old.value && d.readings[line]?.when == old.when,
                      "omission keeps old value without stamping a fresh read: \(line)")
            for sibling in keys where sibling != line {
                let field = d.field(sibling)!
                try check(ui.commands.selectable(d, field, 1 - d.value(field)!),
                          "sibling remains available: \(sibling)")
            }
            cloud.missing = []
            await ui.commands.read(d)
            try check(d.value(p) == 1 - old.value && d.readings[line]!.when > old.when, "valid row refreshes only its own key")
        }
        try check(ui.state.inventory?.devices.map(\.id) == ["sample"] &&
                  !cloud.propertyRequests.joined().contains { ($0["did"] as? String)?.hasPrefix("sample.s") == true } &&
                  !cloud.calls.contains { $0.0.hasPrefix("sample.s") },
                  "parent remains visible and unexpected split rows have zero reads and writes")
        let middle = d.field(976)!
        let previousMiddle = d.readings[976]!
        cloud.readCode[976] = -704083036
        await ui.commands.read(d)
        try check(d.readings[976]?.when == previousMiddle.when && d.timeoutCount[976] == 1 &&
                  d.readDue[976].map { ContinuousClock.now.duration(to: $0) > .seconds(58) } == true &&
                  d.timeoutCount[973] == nil && d.timeoutCount[979] == nil &&
                  ui.commands.selectable(d,middle,1 - previousMiddle.value),
                  "one timeout preserves the value and pauses only its own polling")
        cloud.readCode[976] = nil
        d.readDue[976] = .now
        await ui.commands.read(d)
        try check(d.timeoutCount[976] == nil && d.readings[976]!.when > previousMiddle.when,
                  "first successful retry after the isolated timeout recovers")
        var offline = rows[0]
        offline["isOnline"] = false
        cloud.customDevices = [offline] + rows.dropFirst()
        ui.refresh()
        try await wait("physical device offline") { ui.state.load == .loaded && ui.commands.devices["sample"] == nil }
        ui.beginReview("sample")
        try check(ui.state.review == nil && !ui.commands.selectable(d, left, 0) && cloud.calls.isEmpty,
                  "offline wall switch stays without a send path")
        ui.detach()
        print("PASS dhkg05 reversed responses, three omissions, isolated timeout and recovery, initial unknown, split and offline guards")
    }

    static func houseRoomSwitch() async throws {
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let cloud = PropertyCloud(lamp.model,lamp.specs[0])
        cloud.useDeviceGate = true
        cloud.devices = ["lamp-a","lamp-b"]
        let a: JSON = ["did":"lamp-a","home_id":20,"name":"同名灯","model":lamp.model,"spec_type":lamp.specs[0],
                       "room_id":7,"isOnline":true]
        let b: JSON = ["did":"lamp-b","home_id":21,"name":"同名灯","model":lamp.model,"spec_type":lamp.specs[0],
                       "room_id":8,"isOnline":true]
        func list(_ roomName: String, members: [String]) -> JSON {
            let aRooms: [JSON] = [["id":7,"name":"甲厅","dids":["lamp-a"]]]
            let bRooms: [JSON] = [["id":7,"name":roomName,"dids":members],
                                 ["id":8,"name":"乙卧","dids":members.isEmpty ? ["lamp-b"] : []]]
            let homes: [JSON] = [["id":20,"uid":100,"name":"甲房","roomlist":aRooms],
                                 ["id":21,"uid":100,"name":"乙房","roomlist":bRooms]]
            return ["homelist":homes]
        }
        cloud.homeEnvelope = list("乙旧厅",members:["lamp-b"])
        cloud.homeDevices = [20:[a],21:[b]]
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:cloud,vault:vault)
        ui.attach()
        try await wait("old home shown and read") { ui.commands.devices["lamp-a"]?.readings[lamp.line] != nil }
        let prior = ui.commands.devices["lamp-a"]!
        cloud.holdTransport = true
        ui.commands.requestValue(prior,lamp,0)
        try await wait("old-home write held before encoding") { cloud.transports == 1 }
        cloud.homeEnvelope = list("乙新厅",members:["lamp-b"])
        ui.select(ui.state.homes.first { $0.id == "21" }!)
        try await wait("new home loaded") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
        cloud.holdTransport = false
        try await wait("old home delivery gate") { cloud.rejectedAtBoundary == 1 }
        let initial = ui.state.inventory!.devices[0]
        ui.beginReview(initial.id)
        let ready = ui.state.review?.identity.did == "lamp-b" && ui.commandContext("lamp-b") != nil
        let latest = ui.state.selected?.rooms.first?.name == "乙新厅" &&
            ui.state.inventory?.home.rooms.first?.name == "乙新厅"
        let observation = "I1_HOUSE switch current-rooms=\(latest) group=\(String(describing: initial.roomID)) canOpenAndSend=\(ready) homes=\(cloud.houseRequests) devices=\(cloud.deviceHouseRequests.count) oldWrites=\(cloud.calls.count)"
        FileHandle.standardError.write(Data((observation + "\n").utf8))
        try check(latest && initial.roomID == nil && !ready && cloud.calls.isEmpty &&
                  cloud.houseRequests == 2 && cloud.deviceHouseRequests == [20,21],
                  "switch refreshes rooms, remaining grouping conflict blocks control, old home cannot send")
        cloud.homeEnvelope = list("乙新厅",members:[])
        ui.refresh()
        try await wait("unambiguous new room") { ui.state.load == .loaded && ui.state.inventory?.devices.first?.roomID == "8" }
        ui.beginReview("lamp-b")
        try check(ui.state.review?.identity.did == "lamp-b", "aligned room assignments expose the valid card")
        let next = ui.commands.devices["lamp-b"]!
        try await wait("new home real eligibility") { next.readings[lamp.line] != nil }
        ui.commands.requestValue(next,lamp,0)
        try await wait("exact new home DID") { cloud.calls.count == 1 && next.pending == nil }
        try check(cloud.calls[0].0 == "lamp-b","same-name devices never change target DID")

        cloud.holdHome = 20
        ui.select(ui.state.homes.first { $0.id == "20" }!)
        try await wait("delayed first switch") { cloud.deviceHouseRequests.last == 20 }
        ui.select(ui.state.homes.first { $0.id == "21" }!)
        try await wait("second switch wins") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
        cloud.holdHome = nil
        try await Task.sleep(for:.milliseconds(40))
        try check(ui.state.inventory?.home.id == "21" && ui.commandContext("lamp-a") == nil &&
                  cloud.calls.count == 1, "late list cannot restore old home or command context")

        cloud.failHomeList = true
        let count = cloud.deviceHouseRequests.count
        ui.select(ui.state.homes.first { $0.id == "20" }!)
        try await wait("homes failure") { ui.state.load == .failed }
        ui.beginReview("lamp-a")
        try check(ui.state.review == nil && ui.commandContext("lamp-a") == nil &&
                  cloud.deviceHouseRequests.count == count && cloud.calls.count == 1,
                  "failed target refresh cannot reuse its cached command path")

        cloud.failHomeList = false
        var offline = b
        offline["isOnline"] = false
        cloud.homeDevices[21] = [offline]
        ui.select(ui.state.homes.first { $0.id == "21" }!)
        try await wait("target offline retrieved") { ui.state.load == .loaded && ui.state.inventory?.devices.first?.online == false }
        ui.beginReview("lamp-b")
        try check(ui.state.review == nil && ui.commandContext("lamp-b") == nil && cloud.calls.count == 1,
                  "offline row remains blocked")
        cloud.homeDevices[21] = [b]
        cloud.samples[lamp.line] = 1
        ui.refresh()
        try await wait("online recovery") { ui.state.load == .loaded && ui.commands.devices["lamp-b"]?.value(lamp) == 1 }
        let restored = ui.commands.devices["lamp-b"]!
        cloud.holdTransport = true
        ui.commands.requestValue(restored,lamp,0)
        try await wait("held before permission change") { cloud.transports == 3 }
        var forbidden = b
        forbidden["readOnly"] = true
        cloud.homeDevices[21] = [forbidden]
        ui.refresh()
        try await wait("permission revocation retrieved") { ui.state.load == .loaded && ui.commandContext("lamp-b") == nil }
        cloud.holdTransport = false
        try await wait("permission revocation rejects at encoding") { cloud.rejectedAtBoundary == 2 }
        ui.beginReview("lamp-b")
        try check(ui.state.review == nil && cloud.calls.count == 1, "permission blocks both open and encode")
        cloud.homeDevices[21] = [b]
        cloud.homeEnvelope = list("乙新厅",members:[])
        ui.refresh()
        try await wait("new permission valid") { ui.state.load == .loaded && ui.commands.devices["lamp-b"]?.value(lamp) == 1 }
        let recovered = ui.commands.devices["lamp-b"]!
        ui.beginReview("lamp-b")
        try check(ui.state.review?.identity.did == "lamp-b" && ui.state.inventory?.devices.first?.roomID == "8",
                  "valid online device recovers and matching room signals place it in the new room")
        ui.commands.requestValue(recovered,lamp,0)
        try await wait("valid restored write") { cloud.calls.count == 2 }
        try check(cloud.calls.allSatisfy { $0.0 == "lamp-b" && $0.1 == lamp.line }, "all successful writes target current home")

        ui.network(available:false,changed:true)
        let readCount = cloud.houseRequests + cloud.deviceHouseRequests.count
        ui.select(ui.state.homes.first { $0.id == "20" }!)
        try check(ui.state.selected?.id == "20" && ui.state.inventory == nil &&
                  ui.commandContext("lamp-a") == nil && cloud.houseRequests + cloud.deviceHouseRequests.count == readCount,
                  "offline selection keeps old content hidden, makes zero requests and cannot write")
        cloud.holdHomeList = true
        let homesBefore = cloud.houseRequests
        let devicesBefore = cloud.deviceHouseRequests.count
        ui.network(available:true,changed:true)
        try await wait("recovery requests current rooms") { cloud.houseRequests == homesBefore + 1 }
        try check(cloud.deviceHouseRequests.count == devicesBefore && ui.commandContext("lamp-a") == nil,
                  "pending room response cannot start device read or admit a write")
        cloud.holdHomeList = false
        try await wait("offline selection recovered") { ui.state.load == .loaded && ui.commandContext("lamp-a") != nil }
        let dimmer = ui.commands.devices["lamp-a"]!
        cloud.samples[lamp.line] = 1
        await ui.commands.read(dimmer)
        if dimmer.value(lamp) != 1 {
            try await wait("power read for legitimate edit") { dimmer.value(lamp) == 1 }
        }
        ui.commands.timeScale = 0.1
        ui.commands.stage(dimmer,dimmer.field(1315)!,50)
        try check(dimmer.draft?.line == 1315, "brightness edit waits before delivery")
        ui.select(ui.state.homes.first { $0.id == "21" }!)
        try await wait("draft source invalidated") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
        try await Task.sleep(for:.milliseconds(100))
        try check(cloud.calls.count == 2 && dimmer.sent == nil, "unflushed source-home edit cannot replay")
        ui.detach()
        print("PASS I1 house swap: current rooms, ambiguity only unassigns, late and failed switch blocked, offline and permissions preserved")
    }

    static func houseRoomPermissions() async throws {
        let p = MijiaCatalog.properties.first { $0.line == 1314 }!
        let variants = ["conflict-flags-present", "conflict-flags-missing", "unknown-home", "shared", "listed-elsewhere",
                        "read-only", "denied", "requires-auth", "offline", "malformed-route", "foreign-home",
                        "incomplete", "split", "ordinary-no-flags", "ordinary-no-online"]
        var unexpected = [String]()
        for variant in variants {
            let cloud = PropertyCloud(p.model,p.specs[0])
            cloud.useDeviceGate = true
            let did = variant == "split" ? "sample.s11" : "sample"
            cloud.devices = [did]
            let ordinary = variant.hasPrefix("ordinary-")
            let rooms: [JSON] = [["id":7,"name":"当前甲","dids":ordinary ? [] : [did]],
                                  ["id":8,"name":"当前乙","dids":ordinary ? [did] : []]]
            let foreign: [JSON] = [["id":9,"name":"另一家","dids":variant == "listed-elsewhere" ? [did] : []]]
            let homes: [JSON] = [["id":20,"uid":variant == "shared" ? 200 : 100,"name":"家","roomlist":rooms],
                                 ["id":21,"uid":100,"name":"另一个家","roomlist":foreign]]
            cloud.homeEnvelope = ["homelist":homes]
            var row: JSON = ["did":did,"name":"合成分组冲突","model":p.model,"spec_type":p.specs[0],
                             "home_id":20,"room_id":8,"isOnline":true]
            switch variant {
            case "conflict-flags-present":
                row["canControl"] = true
                row["readOnly"] = false
                row["requiresAuthentication"] = false
            case "ordinary-no-online": row["isOnline"] = nil
            case "unknown-home": row["home_id"] = nil
            case "read-only": row["readOnly"] = true
            case "denied": row["canControl"] = false
            case "requires-auth": row["requiresAuthentication"] = true
            case "offline": row["isOnline"] = false
            case "malformed-route": row["parent_id"] = true
            case "foreign-home": row["home_id"] = 21
            default: break
            }
            if variant == "incomplete" {
                cloud.deviceEnvelope = ["device_info":[row],"has_more":true,"max_did":"unusable-next-page"]
            } else { cloud.customDevices = [row] }
            let vault = MijiaVault(TestStorage())
            try vault.logout()
            try vault.save(credentials("100"))
            let ui = MijiaControl(api:cloud,vault:vault)
            ui.attach()
            try await wait("permission case load \(variant)") { ui.state.load != .loading }
            ui.beginReview(did)
            let canOpen = ui.state.review?.identity.did == did
            if canOpen, let d = ui.commands.devices[did] {
                try await wait("permission case measurement") { d.readings[p.line] != nil }
                ui.commands.requestValue(d,p,0)
                try await wait("permission case delivery") { cloud.calls.count == 1 && d.pending == nil }
            }
            let expected = ordinary
            let requestCount = cloud.calls.count
            if canOpen != expected || requestCount != (expected ? 1 : 0) { unexpected.append(variant) }
            if variant == "foreign-home" || variant == "incomplete" {
                try check(ui.state.load == .failed && ui.state.inventory == nil, "foreign or incomplete page rejected")
            } else if variant == "split" {
                try check(ui.state.inventory?.devices.isEmpty == true &&
                          !cloud.propertyRequests.joined().contains { $0["did"] as? String == did },
                          "a returned split row stays hidden and unread")
            } else {
                try check(ui.state.inventory?.devices.count == 1 && ui.state.inventory?.devices[0].roomID == (ordinary ? "8" : nil),
                          "grouping fallback does not remove a visible row")
            }
            let line = "I1_ROOM_PERMISSION \(variant) card=\(canOpen) writes=\(requestCount) did=\(cloud.calls.first?.0 ?? "none")"
            FileHandle.standardError.write(Data((line + "\n").utf8))
            if expected {
                ui.persistSnapshot()
                ui.detach()
                cloud.holdInventory = true
                let snapshot = MijiaControl(api:cloud,vault:vault)
                snapshot.attach()
                snapshot.beginReview(did)
                try check(snapshot.state.inventory?.devices.contains { $0.id == did } == true && snapshot.state.review == nil &&
                          snapshot.commandContext(did) == nil && cloud.calls.count == 1,
                          "ordinary cached list also cannot count as a same-round permission check")
                cloud.holdInventory = false
                try await wait("ordinary device revalidated in live round") { snapshot.state.load == .loaded && snapshot.commandContext(did) != nil }
                snapshot.detach()
            } else { ui.detach() }
        }
        try check(unexpected.isEmpty, "room conflict independently checks permission and household: \(unexpected)")
    }

    private static func concurrentAdmission() async throws {
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let cloud = PropertyCloud(lamp.model,lamp.specs[0])
        cloud.useDeviceGate = true
        cloud.devices = ["one","two","three","four"]
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:cloud,vault:vault)
        ui.attach()
        try await wait("all independent devices read") { ui.commands.devices.count == 4 &&
            ui.commands.devices.values.allSatisfy { $0.readings[lamp.line]?.value == 1 } }
        cloud.holdBundledRead = true
        ui.commands.synchronize()
        try await wait("background batch occupies reader") { cloud.heldBundledReads == 1 }
        let direct = cloud.directReads
        ui.beginReview("one")
        try await wait("opened card reads while batch remains blocked") { cloud.directReads > direct }
        try check(cloud.holdBundledRead && ui.state.review?.identity.did == "one", "card read is not skipped by the polling slot")
        cloud.holdTransport = true
        for did in cloud.devices {
            ui.commands.requestValue(ui.commands.devices[did]!,lamp,0)
        }
        try await wait("four commands reach transport independently") { cloud.transports == 4 }
        try check(ui.commands.notice == nil, "concurrent independent user writes do not falsely fail admission")
        cloud.holdTransport = false
        cloud.holdBundledRead = false
        try await wait("four independent exact writes") { cloud.calls.count == 4 }
        try check(Set(cloud.calls.map(\.0)) == Set(cloud.devices) && cloud.calls.allSatisfy { $0.1 == lamp.line },
                  "one exact write per current target")
        ui.detach()
        print("PASS concurrent admission: card reads while batch held; four independent writes, no false failures")
    }

    static func housePendingWork() async throws {
        let usb = MijiaCatalog.properties.first { $0.line == 168 }!
        let cloud = PropertyCloud(usb.model,usb.specs[0])
        cloud.useDeviceGate = true
        cloud.devices = ["same"]
        let a: JSON = ["did":"same","home_id":20,"name":"同名开关","model":usb.model,"spec_type":usb.specs[0],
                       "room_id":7,"isOnline":true]
        var b = a
        b["home_id"] = 21
        cloud.homeDevices = [20:[a],21:[b]]
        func homes(_ ids: [Int]) -> JSON {
            let rows: [JSON] = ids.map { ["id":$0,"uid":100,"name":"同名房",
                                         "roomlist":[["id":7,"name":"同名厅"]]] }
            return ["homelist":rows]
        }
        cloud.homeEnvelope = homes([20,21])
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:cloud,vault:vault)
        ui.attach()
        try await wait("house A USB read") { ui.commands.devices["same"]?.readings[168]?.value == 1 }
        func select(_ id: String) { ui.select(ui.state.homes.first { $0.id == id }!) }
        let aBefore = ui.commands.devices["same"]!
        ui.beginReview("same")
        ui.commands.requestValue(aBefore,usb,0)
        let oldPrompt = ui.commands.prompt!
        try check(oldPrompt.risk == .confirm && oldPrompt.target.identity.home == "20", "prompt belongs to A")
        select("21")
        try await wait("B confirmed before tap") { ui.state.load == .loaded && ui.commands.devices["same"]?.readings[168]?.value == 1 }
        ui.commands.authorize(oldPrompt)
        let bDevice = ui.commands.devices["same"]!
        try check(ui.commands.prompt == nil && cloud.calls.isEmpty &&
                  bDevice.target.identity.home == "21" && bDevice.target.epoch != aBefore.target.epoch,
                  "A confirmation cannot affect B with the same DID")
        ui.beginReview("same")
        ui.commands.requestValue(bDevice,usb,0)
        try check(ui.commands.prompt?.target.identity.home == "21", "new prompt belongs to B")
        ui.commands.authorize(ui.commands.prompt!)
        try await wait("B explicit write") { cloud.calls.count == 1 && bDevice.pending == nil }

        cloud.samples[168] = 1
        select("20")
        try await wait("A live again") { ui.state.load == .loaded && ui.commands.devices["same"]?.readings[168]?.value == 1 }
        let aFirst = ui.commands.devices["same"]!
        cloud.holdTransport = true
        ui.commands.requestValue(aFirst,usb,0)
        ui.commands.authorize(ui.commands.prompt!)
        try await wait("held after user confirmation") { cloud.transports == 2 }
        select("21")
        try await wait("B in A-B-A") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
        select("20")
        try await wait("A in A-B-A") { ui.state.load == .loaded && ui.state.selected?.id == "20" }
        try check(ui.commands.devices["same"]?.target.epoch != aFirst.target.epoch, "A's original epoch cannot revive")
        cloud.holdTransport = false
        try await wait("A-B-A old encoding rejected") { cloud.rejectedAtBoundary == 1 }
        try check(cloud.calls.count == 1,"no old write after A-B-A")

        cloud.authHomeOnce = 21
        cloud.heldRenewalAttempt = 1
        select("21")
        try await wait("B renewing") { cloud.renewals == 1 }
        ui.beginReview("same")
        try check(ui.state.review == nil && ui.commandContext("same") == nil,"cannot launch while renewing B selection")
        select("20")
        try await wait("A before B renewal returns") { ui.state.load == .loaded && ui.state.selected?.id == "20" }
        try check(cloud.renewals == 2 && cloud.completedRenewals == 1,
                  "A uses its own verified renewal while the refused generation is isolated")
        cloud.heldRenewalAttempt = nil
        try await Task.sleep(for:.milliseconds(45))
        try check(ui.state.selected?.id == "20" && cloud.calls.count == 1 && ui.commands.prompt == nil,
                  "late renewal neither changes home nor replays a command")

        cloud.failHomeDevices = 21
        select("21")
        try await wait("B devices request failed") { ui.state.load == .failed }
        ui.beginReview("same")
        try check(ui.state.review == nil && ui.commandContext("same") == nil && cloud.calls.count == 1,
                  "device-list failure during switch has no send context")
        cloud.failHomeDevices = nil
        ui.refresh()
        try await wait("restored B current devices") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
        select("20")
        try await wait("A prior to a disappearing target") { ui.state.load == .loaded && ui.state.selected?.id == "20" }
        cloud.homeEnvelope = homes([20])
        let before = cloud.deviceHouseRequests.count
        select("21")
        try await wait("selected B vanished and falls back to A") { ui.state.load == .loaded && ui.state.selected?.id == "20" }
        try check(ui.state.inventory?.home.id == "20" && ui.commandContext("same")?.0.identity.home == "20" &&
                  Array(cloud.deviceHouseRequests.dropFirst(before)) == [20] && cloud.calls.count == 1,
                  "missing target requests the current fallback only and writes nothing")
        ui.detach()
        print("PASS I1 pending: stale confirmation, A-B-A epoch, late renewal, same DID, failed devices, vanished target")
    }

    static func houseHoldScope() async throws {
        let property = MijiaCatalog.properties.first { $0.line == 248 }!
        let cloud = PropertyCloud(property.model,property.specs[0])
        cloud.twoHomes = true
        cloud.useDeviceGate = true
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:cloud,vault:vault)
        ui.commands.timeScale = 0.01
        ui.attach()
        try await wait("home A hold property ready") { ui.commands.devices["sample"]?.value(property) == 1 }
        ui.beginReview("sample")
        ui.commands.requestValue(ui.commands.devices["sample"]!,property,0)
        guard let old = ui.commands.prompt, old.risk == .hold else { throw Failure(message:"home A hold proof") }
        ui.commands.beginHold(old)
        ui.select(ui.state.homes.first { $0.id == "21" }!)
        try await wait("home B hold property ready") {
            ui.state.load == .loaded && ui.commands.devices["sample"]?.value(property) == 1
        }
        ui.beginReview("sample")
        ui.commands.requestValue(ui.commands.devices["sample"]!,property,0)
        guard let fresh = ui.commands.prompt, fresh.risk == .hold,
              fresh.target.identity.home == "21" else { throw Failure(message:"home B hold proof") }
        ui.commands.beginHold(fresh)
        try await Task.sleep(for:.milliseconds(30))
        ui.commands.authorize(old)
        ui.commands.cancelHold(old)
        try check(ui.commands.prompt == fresh && cloud.transports == 0 && cloud.calls.isEmpty,
                  "old timer neither confirms nor changes the new prompt")
        ui.commands.authorize(fresh)
        try await wait("independent new hold writes once") { cloud.calls.count == 1 }
        try check(cloud.transports == 1 && cloud.calls[0].0 == "sample" &&
                  cloud.calls[0].1 == property.line && cloud.calls[0].2 == 0,
                  "new hold dispatches its exact target and value")
        ui.detach()
        print("PASS house hold: old timer=0 writes, completed new hold=1 write in B")
    }

    static func houseRemoteScope() async throws {
        let remote = MijiaCatalog.operations.first { $0.line == 1239 }!
        let cloud = PropertyCloud(remote.model,remote.specs[0])
        cloud.useDeviceGate = true
        cloud.twoHomes = true
        cloud.devices = ["tv-a","tv-b"]
        let a: JSON = ["did":"tv-a","home_id":20,"name":"电视","model":remote.model,"spec_type":remote.specs[0],
                       "room_id":7,"isOnline":true]
        var b = a
        b["did"] = "tv-b"
        b["home_id"] = 21
        cloud.homeDevices = [20:[a],21:[b]]
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let ui = MijiaControl(api:cloud,vault:vault)
        ui.attach()
        try await wait("remote A ready") { ui.commands.devices["tv-a"] != nil }
        let tvA = ui.commands.devices["tv-a"]!
        ui.beginReview("tv-a")
        cloud.pauseOnce.insert(remote.line)
        ui.commands.requestValue(tvA,tvA.field(remote.line)!,0)
        try await wait("A remote sent awaiting response") { cloud.paused[remote.line] != nil }
        ui.commands.requestValue(tvA,tvA.field(remote.line)!,0)
        ui.select(ui.state.homes.first { $0.id == "21" }!)
        try await wait("new television home") { ui.state.load == .loaded && ui.commands.devices["tv-b"] != nil }
        cloud.paused.removeValue(forKey:remote.line)?.resume()
        try await Task.sleep(for:.milliseconds(120))
        try check(cloud.calls.count == 1 && cloud.calls[0].0 == "tv-a" && ui.commands.notice == nil,
                  "old response and repeated remote tap do not affect B")
        let tvB = ui.commands.devices["tv-b"]!
        ui.beginReview("tv-b")
        ui.commands.requestValue(tvB,tvB.field(remote.line)!,0)
        try await wait("explicit B remote") { cloud.calls.count == 2 }
        try check(cloud.calls[1].0 == "tv-b" && cloud.calls[1].1 == remote.line, "new remote targets B only")
        ui.detach()
        print("PASS I1 remote current implementation: sent in A=1, replay or late write after switch=0, explicit B=1")
    }

    static func renewalPrivacy() async throws {
        for outcome in ["success", "refused", "late-refusal"] {
            let (ui, cloud, _, store) = try await fixture(1314)
            let vault = MijiaVault(store)
            if outcome != "success" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("both homes visible before renewal") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            let original = ui.state
            let archive = try vault.house(for:"100")
            try check(original.presented.homes.count == (outcome == "success" ? 1 : 2) &&
                      original.presented.selected != nil && original.presented.inventory != nil,
                      "ordinary authenticated view exposes the current household")
            cloud.heldRenewalAttempt = 1
            cloud.renewalOutcomes = outcome == "success" ? [] : [.rejected, nil]
            var leaked = false
            ui.changed = { state in
                if state.renewingContent {
                    let presented = state.presented
                    leaked = leaked || !presented.homes.isEmpty || presented.selected != nil ||
                        presented.homesResolved || presented.inventory != nil || presented.review != nil
                }
            }
            ui.commandFailure(.auth)
            try await wait("renewal has entered transport") { cloud.renewals == 1 }
            try check(ui.state.renewingContent && ui.state.housePanelEpoch != original.housePanelEpoch &&
                      !leaked && ui.commandContext("sample") == nil && vault.house(for:"100") == archive && cloud.calls.isEmpty,
                      "renewal hides households, AX inputs, inventory and card while retaining the preference")
            if outcome == "success" {
                cloud.holdInventory = true
                cloud.heldRenewalAttempt = nil
                try await wait("new home metadata arrived but device pages held") { cloud.deviceHouseRequests.count == 2 }
                try check(ui.state.renewingContent && !ui.state.homes.isEmpty && ui.state.presented.homes.isEmpty,
                          "new household metadata stays hidden until the device inventory is complete")
                cloud.holdInventory = false
                try await wait("renewed inventory visible") { ui.state.load == .loaded && !ui.state.renewingContent }
                try check(ui.state.presented.selected?.id == archive && ui.state.presented.inventory != nil,
                          "successful verification restores the preferred home")
            } else if outcome == "refused" {
                cloud.heldRenewalAttempt = nil
                try await wait("refused renewal finishes") { ui.state.page == .expired }
                try check(ui.state.presented.homes.isEmpty && ui.state.presented.selected == nil,
                          "explicit refusal arrives at the empty expired presentation")
            } else {
                guard let replacement = original.homes.first(where: { $0.id != original.selected?.id }) else {
                    throw Failure(message:"missing replacement household")
                }
                ui.select(replacement)
                try await wait("cancelled renewal replaced by verified selection") {
                    ui.state.load == .loaded && ui.state.selected?.id == replacement.id && !ui.state.renewingContent
                }
                let old = try vault.rejectionCandidate(for: credentials("100"))
                ui.commandFailure(.auth)
                try await wait("replacement authorization verified before old refusal") {
                    cloud.renewals == 2 && cloud.completedRenewals == 1 &&
                        ui.state.load == .loaded && ui.state.selected?.id == replacement.id
                }
                try check(try vault.rejectionCandidate(for: credentials("100")) != old,
                          "new authorization generation may use the same credentials")
                cloud.heldRenewalAttempt = nil
                try await wait("old refused response arrived after replacement") { cloud.completedRenewals == 2 }
                try check(ui.state.presented.selected?.id == replacement.id && ui.state.page == .home,
                          "old failure does not mask or replace the active household")
            }
            try check(!leaked && cloud.calls.isEmpty && cloud.transports == 0,
                      "household privacy transitions produce no control, transport or replay")
            print("PASS renewal privacy \(outcome) renewals=\(cloud.renewals) writes=0 replay=0")
            ui.detach()
        }
    }

    static func lateRenewalRefusal() async throws {
        for transition in ["reattach", "other-home"] {
            let (ui, cloud, _, store) = try await fixture(1314)
            let vault = MijiaVault(store)
            cloud.twoHomes = true
            ui.refresh()
            try await wait("two homes before late refusal test") {
                ui.state.load == .loaded && ui.state.homes.count == 2
            }
            let originalSession = credentials("100")
            let originalAuthorization = try vault.rejectionCandidate(for: originalSession)
            cloud.heldRenewalAttempt = 1
            cloud.renewalOutcomes = [.rejected]
            ui.commandFailure(.auth)
            try await wait("old renewal has entered the transport") { cloud.renewals == 1 }
            if transition == "reattach" {
                ui.detach()
                ui.attach()
            } else {
                guard let other = ui.state.homes.first(where: { $0.id != ui.state.selected?.id }) else {
                    throw Failure(message:"missing second home")
                }
                ui.select(other)
            }
            try await wait("same-generation replacement inventory verified") {
                ui.state.load == .loaded && ui.state.presented.homes.count == 2 &&
                    ui.commandContext("sample") != nil
            }
            try check(try vault.rejectionCandidate(for: originalSession) == originalAuthorization,
                      "replacement inventory uses the original authorization generation")
            let preferred = try vault.house(for:"100")
            guard let device = ui.commands.devices["sample"], let power = device.field(1314) else {
                throw Failure(message:"missing current control before refusal")
            }
            if transition == "other-home" {
                // Hold another response beyond cancellation to test stale publication.
                cloud.deviceEnvelope = ["device_info":[["did":"sample","name":"合成旧设备",
                    "model":power.model,"spec_type":power.specs[0],"isOnline":true]]]
                cloud.inventoryArrival = {}
                ui.refresh()
                try await wait("another inventory reply is held") { cloud.pausedInventoryResponse != nil }
            }
            let snapshot = vault.snapshot(account:"100")
            let pages = cloud.deviceHouseRequests.count
            let homes = cloud.houseRequests
            let reads = cloud.propertyRequests.count
            cloud.heldRenewalAttempt = nil
            try await wait("same-generation refusal expires the replacement round") { ui.state.page == .expired }
            ui.beginReview("sample")
            ui.commands.requestValue(device,power,0)
            ui.refresh()
            if let reply = cloud.pausedInventoryResponse {
                cloud.pausedInventoryResponse = nil
                reply.resume()
                try await wait("cancelled inventory returned its response") { cloud.resumedInventoryReplies == 1 }
            }
            try check(ui.state.page == .expired && ui.state.presented.homes.isEmpty && ui.state.presented.selected == nil &&
                      ui.state.presented.inventory == nil && ui.state.presented.review == nil &&
                      ui.commandContext("sample") == nil && ui.readContext() == nil &&
                      cloud.houseRequests == homes && cloud.deviceHouseRequests.count == pages &&
                      cloud.propertyRequests.count == reads && cloud.calls.isEmpty && cloud.transports == 0,
                      "definitive refusal clears the live surface and blocks reads, writes and late publication")
            try check(try vault.house(for:"100") == preferred && vault.snapshot(account:"100") == snapshot &&
                      snapshot?.selected == preferred, "late refusal preserves the preferred home and personal archive")
            ui.detach()
            let cold = MijiaControl(api:cloud,vault:MijiaVault(store))
            cold.network(available:false,changed:true)
            cold.attach()
            try check(cold.state.page == .expired && cold.state.presented.homes.isEmpty &&
                      cold.state.presented.inventory == nil && cold.commandContext("sample") == nil &&
                      cloud.houseRequests == homes && cloud.deviceHouseRequests.count == pages &&
                      cloud.propertyRequests.count == reads && cloud.calls.isEmpty && cloud.transports == 0,
                      "offline restart keeps the refused generation fenced without a request")
            cold.detach()
            print("PASS late renewal refusal \(transition) renewals=\(cloud.renewals) homes=\(homes) pages=\(pages) propertyReads=\(reads) additionalReads=0 writes=0 replay=0")
        }
    }

    static func lateAuthorizationRefusal() async throws {
        for mode in ["ordinary", "read-lock", "replace-same-slot", "replace-account"] {
            let (ui, cloud, _, store) = try await fixture(1314)
            let vault = MijiaVault(store)
            guard let slot = store.values["active"] else { throw Failure(message:"missing active slot") }
            let marker = slot + "request-verification"
            if mode == "ordinary" {
                cloud.pauseNextHomeReply = true
                ui.refresh()
                try await wait("old ordinary read entered transport") { cloud.pausedHomeReply != nil }
            } else {
                cloud.heldRenewalAttempt = 1
                cloud.renewalOutcomes = [.rejected]
                ui.commandFailure(.auth)
                try await wait("old renewal entered transport") { cloud.renewals == 1 }
            }
            ui.detach()
            ui.attach()
            try await wait("replacement inventory exposed in same generation") {
                ui.state.load == .loaded && ui.state.presented.inventory != nil &&
                    ui.commandContext("sample") != nil && ui.commands.devices["sample"]?.readings[1314] != nil
            }
            ui.persistSnapshot()
            let saved = vault.snapshot(account:"100")
            let preferred = try vault.house(for:"100")
            var countsAtExpiry: (homes: Int, pages: Int, reads: Int)?
            ui.changed = { state in
                guard state.page == .expired, countsAtExpiry == nil else { return }
                countsAtExpiry = (cloud.houseRequests, cloud.deviceHouseRequests.count, cloud.propertyRequests.count)
            }
            guard let old = ui.commands.devices["sample"], let power = old.field(1314) else {
                throw Failure(message:"missing old control")
            }
            if mode != "ordinary" { store.unreadable = slot + "authorization-id" }
            if mode == "ordinary" {
                cloud.pausedHomeReply?.resume(throwing:MijiaFailure.auth)
                cloud.pausedHomeReply = nil
            } else {
                cloud.heldRenewalAttempt = nil
            }
            try await wait("definite refusal clears active presentation") { ui.state.page == .expired }
            guard let countsAtExpiry else { throw Failure(message:"missing refusal publication checkpoint") }
            try check(ui.state.presented.homes.isEmpty && ui.state.presented.selected == nil &&
                      ui.state.presented.inventory == nil && ui.state.presented.review == nil &&
                      ui.commandContext("sample") == nil && ui.readContext() == nil,
                      "late account refusal leaves no household or control qualification")
            ui.beginReview("sample")
            ui.commands.requestValue(old,power,0)
            ui.refresh()
            if mode != "ordinary" {
                try check(store.values[marker]?.contains("inFlight") == true && ui.state.diagnostic == .storage,
                          "locked generation keeps the original journal until storage can verify it")
            }
            store.unreadable = ""
            let replacing = mode.hasPrefix("replace-")
            if replacing {
                if mode == "replace-same-slot" {
                    try vault.saveAuthenticated(credentials("100"))
                    try vault.saveAuthenticated(credentials("100"))
                    try check(store.values["active"] == slot, "reused slot contains another authorization")
                } else { try vault.saveAuthenticated(credentials("200")) }
                let active = store.values
                ui.restore()
                try check(store.values == active, "pending refusal leaves the new generation untouched")
            } else {
                if mode == "read-lock" {
                    try check(store.values[marker]?.contains("inFlight") == true,
                              "unlock alone does not perform an unverified retry")
                }
                ui.beginReview("sample")
                ui.commands.requestValue(old,power,0)
                ui.restore()
                try check(store.values[marker]?.contains("rejected") == true && ui.state.diagnostic == .auth &&
                          vault.snapshot(account:"100") == saved && vault.house(for:"100") == preferred,
                          "unlock restores durable refusal for the original generation and keeps the archive")
                let cold = MijiaControl(api:cloud,vault:MijiaVault(store))
                cold.network(available:false,changed:true)
                cold.attach()
                try check(cold.state.page == .expired && cold.state.presented.homes.isEmpty &&
                          cold.state.presented.inventory == nil && cold.commandContext("sample") == nil,
                          "offline reopen cannot publish or authorize the refused generation")
                cold.detach()
            }
            try check(ui.state.page == .expired && ui.commandContext("sample") == nil &&
                      cloud.houseRequests == countsAtExpiry.homes &&
                      cloud.deviceHouseRequests.count == countsAtExpiry.pages &&
                      cloud.propertyRequests.count == countsAtExpiry.reads &&
                      cloud.calls.isEmpty && cloud.transports == 0,
                      "lock recovery and superseded authorization do not add any request or replay")
            ui.detach()
            print("PASS late account refusal \(mode) renewals=\(cloud.renewals) homes=\(countsAtExpiry.homes) pages=\(countsAtExpiry.pages) propertyReads=\(countsAtExpiry.reads) additionalReads=0 writes=0 replay=0")
        }
    }

    static func run() async throws {
        try await lateAuthorizationRefusal()
        try await lateRenewalRefusal()
        try await renewalPrivacy()
        try await ownerFinalBehavior()
        try await livingCurtain()
        try await houseRoomSwitch()
        try await houseRoomPermissions()
        try await concurrentAdmission()
        try await housePendingWork()
        try await houseHoldScope()
        try await houseRemoteScope()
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
                    if p.line == 685 {
                        let before = api.calls.count
                        c.commands.requestValue(d,p,value)
                        try check(!d.visible(p) && !c.commands.selectable(d,p,value) && api.calls.count == before,
                                  "unverified M28 position remains hidden and cannot be written")
                        covered.insert(p.line)
                        count += 1
                        continue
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

    static func ownerFinalBehavior() async throws {
        do {
            let (ui, cloud, lamp, _) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.results[1314] = 1
            cloud.nextDirectFailure = .disconnected
            ui.commands.requestValue(lamp,lamp.field(1314)!,0)
            try await wait("readback has entered the transport") { cloud.pausedDirectFailure != nil }
            try await wait("unanswered readback deadline releases the device") {
                lamp.pending == nil && trace.notices == ["没收到回应"]
            }
            cloud.pausedDirectFailure?.resume()
            cloud.pausedDirectFailure = nil
            try await wait("late readback returns") { cloud.directFailureReplies == 1 }
            try check(cloud.calls.count == 1 && !lamp.unknown && lamp.pending == nil &&
                      trace.notices == ["没收到回应"], "readback timeout neither prompts nor resends")
            print("PASS owner bounded readback writes=1 notices=1 pending=0")
        }
        for response in ["disconnect","accepted","held-next","switch-back"] {
            let (ui, cloud, d, store) = try await fixture(1314)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            let power = d.field(1314)!
            cloud.useDeviceGate = true
            if response == "switch-back" {
                cloud.twoHomes = true
                ui.refresh()
                try await wait("owner exchange homes ready") { ui.state.load == .loaded && ui.state.homes.count == 2 }
            }
            let active = ui.commands.devices["sample"]!
            cloud.pauseOnce.insert(1314)
            if response == "accepted" || response == "disconnect" {
                cloud.frozen.insert(1314)
                cloud.results[1314] = 1
            }
            if response == "held-next" {
                cloud.samples[1314] = 0
                await ui.commands.read(active,priority:true)
            }
            ui.commands.requestValue(active,power,response == "held-next" ? 1 : 0)
            try await wait("first owner operation handed off") { cloud.paused[1314] != nil }
            let inFlight = try MijiaVault(store).pending(for:d.target.identity)
            try check(inFlight == nil && cloud.calls.count == 1, "in-flight write never journals")
            if response == "held-next" {
                let brightness = active.field(1315)!
                ui.commands.requestValue(active,brightness,50)
                try check(cloud.calls.count == 1 && active.queued.first?.0.property.line == 1315,
                          "another property can queue on the same device")
                cloud.paused.removeValue(forKey:1314)?.resume()
                try await wait("separate queued property settles") { trace.received == [1314,1315] && active.pending == nil }
                try check(cloud.calls.map(\.1) == [1314,1315] && cloud.calls.map(\.2) == [1,50],
                          "one write per explicit power and brightness intent")
                print("PASS owner result held-next original=1 queued=1 persisted=0 replay=0")
                continue
            }
            if response == "switch-back" {
                let a = ui.state.homes.first { $0.id == "20" }!, b = ui.state.homes.first { $0.id == "21" }!
                ui.select(b)
                try await wait("other home complete") { ui.state.load == .loaded && ui.state.selected?.id == "21" }
                ui.select(a)
                try await wait("first home complete") { ui.state.load == .loaded && ui.state.selected?.id == "20" }
            }
            if response == "disconnect" { cloud.writeReplyFailure = .disconnected }
            cloud.paused.removeValue(forKey:1314)?.resume()
            try await wait("previous write settles without question") {
                trace.received == [1314] && ui.commands.devices["sample"]?.pending == nil
            }
            let pending = try MijiaVault(store).pending(for:d.target.identity)
            try check(cloud.calls.count == 1 && pending == nil && ui.commands.devices["sample"]?.unknown == false,
                      "no automatic replay, no unknown question, no persistent lock")
            let next = ui.commands.devices["sample"]!
            cloud.frozen.removeAll()
            cloud.results[1314] = nil
            cloud.writeReplyFailure = nil
            trace.deadlines.removeValue(forKey:1314)?.resume()
            ui.commands.requestValue(next,power,next.value(power) == 1 ? 0 : 1)
            try await wait("fresh user intent sends once") { cloud.calls.count == 2 }
            try check(cloud.calls.last?.1 == 1314,
                      "expected fresh target only")
            print("PASS owner result \(response) original=1 fresh=1 persisted=0 replay=0")
        }
        do {
            let (ui, cloud, d, _) = try await fixture(1314)
            defer { ui.detach() }
            cloud.useDeviceGate = true
            let power = d.field(1314)!
            d.readings[1314] = nil
            let before = cloud.propertyRequests.count
            ui.commands.tapSwitch(d,power,0)
            try await wait("unknown switch reads without writing") {
                cloud.propertyRequests.count > before && d.readings[1314]?.value == 1
            }
            try check(cloud.calls.isEmpty && cloud.transports == 0, "unknown tap is never a write")
            d.readings[1314] = nil
            ui.commands.chooseUnknownSwitch(d,power,0)
            try await wait("explicit off") { cloud.calls.count == 1 && d.pending == nil }
            try check(cloud.calls.map(\.2) == [0], "only explicit off was written")
            print("PASS owner unknown switch refresh writes=0 explicit=1")
        }
        do {
            let (ui, cloud, tv, _) = try await fixture(1246)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseOnce.insert(1246)
            ui.commands.tapButton(tv,tv.field(1246)!,0)
            try await wait("first remote key held") { cloud.paused[1246] != nil }
            for line in [1246,1245,1243,1244,1247,1239,1246,1245,1244] {
                ui.commands.tapButton(tv,tv.field(line)!,0)
            }
            try check(tv.keys.count == 5 && cloud.calls.count == 1, "one active remote and five waiting")
            cloud.paused.removeValue(forKey:1246)?.resume()
            try await wait("bounded remote sequence drained") { trace.received.count == 6 }
            try check(cloud.calls.map(\.1) == [1246,1246,1245,1243,1244,1247] && tv.keys.isEmpty,
                      "exact key order and no seventh send")
            print("PASS owner remote writes=6 capacity=1+5")
        }
        for failure in ["explicit","timeout","disconnect","close"] {
            let (ui, cloud, tv, _) = try await fixture(1246)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            let down = tv.field(1246)!, enter = tv.field(1247)!
            cloud.pauseOnce.insert(1246)
            ui.commands.tapButton(tv,down,0)
            try await wait("first remote held") { cloud.paused[1246] != nil && trace.deadlines[1246] != nil }
            ui.commands.tapButton(tv,enter,0)
            ui.commands.tapButton(tv,enter,0)
            ui.commands.tapButton(tv,down,0)
            try check(tv.keys.map { $0.property.line } == [1247,1246] && cloud.calls.count == 1,
                      "confirm deduplicates but subsequent direction stays queued")
            if failure == "explicit" { cloud.results[1246] = -704040003 }
            if failure == "disconnect" { cloud.unavailable = true }
            if failure == "close" {
                ui.beginReview("sample")
                ui.cancelReview()
            } else if failure == "timeout" {
                trace.deadlines.removeValue(forKey:1246)?.resume()
                try await wait("remote timeout settles before response") { tv.pending == nil }
            }
            cloud.paused.removeValue(forKey:1246)?.resume()
            try await wait("original receipt returns") { trace.received == [1246] }
            let expected: [String] = failure == "close" ? [] : failure == "explicit" ? ["没成功"] : ["没收到回应"]
            try check(cloud.calls.count == 1 && tv.keys.isEmpty && trace.notices == expected,
                      "remote cancellation clears following keys and reports at most once")
            print("PASS owner remote \(failure) writes=1 following=0 notices=\(trace.notices)")
        }
        for sequence in [[1246,1246,1246,1246,1246],[1245,1246,1243,1244],[1246,1246,1247]] {
            let (ui, cloud, tv, _) = try await fixture(1246)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseOnce.insert(sequence[0])
            ui.commands.tapButton(tv,tv.field(sequence[0])!,0)
            try await wait("first sequence key held") { cloud.paused[sequence[0]] != nil }
            for key in sequence.dropFirst() {
                if sequence.count == 5 { try await Task.sleep(for:.milliseconds(100)) }
                ui.commands.tapButton(tv,tv.field(key)!,0)
            }
            try check(cloud.calls.count == 1 && tv.keys.map(\.property.line) == Array(sequence.dropFirst()),
                      "one in flight, exact sequence queued")
            cloud.paused.removeValue(forKey:sequence[0])?.resume()
            try await wait("all explicit keys sent") { trace.received.count == sequence.count }
            try check(cloud.calls.map(\.1) == sequence && trace.notices.isEmpty, "exact order, no merges or replay")
            print("PASS owner remote sequence writes=\(sequence.count) replay=0")
        }
        do {
            let (ui, cloud, tv, _) = try await fixture(1246)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseOnce.formUnion([1246,1245])
            ui.commands.tapButton(tv,tv.field(1246)!,0)
            try await wait("first key before queue failure") { cloud.paused[1246] != nil }
            for key in [1245,1243,1244] { ui.commands.tapButton(tv,tv.field(key)!,0) }
            cloud.paused.removeValue(forKey:1246)?.resume()
            try await wait("second key before queue failure") { cloud.paused[1245] != nil }
            cloud.unavailable = true
            cloud.paused.removeValue(forKey:1245)?.resume()
            try await wait("second key failure returned") { trace.received == [1246,1245] }
            try check(cloud.calls.map(\.1) == [1246,1245] && tv.keys.isEmpty && trace.notices == ["没收到回应"],
                      "second key failure clears following keys and notifies once")
            cloud.unavailable = false
            ui.commands.tapButton(tv,tv.field(1246)!,0)
            try await wait("fresh key accepted after failure") { trace.received == [1246,1245,1246] }
            try check(cloud.calls.map(\.1) == [1246,1245,1246] && trace.notices == ["没收到回应"],
                      "only a fresh explicit key sends after queue failure")
            print("PASS owner remote second failure original=2 fresh=1 replay=0")
        }
        do {
            let (ui, cloud, main, _) = try await fixture(1246,many:true)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            cloud.useDeviceGate = true
            cloud.pauseOnce.formUnion([1245,1246])
            let other = ui.commands.devices["other"]!
            for _ in 0..<3 { ui.commands.tapButton(main,main.field(1246)!,0) }
            ui.commands.tapButton(other,other.field(1245)!,0)
            try await wait("both television sends are individually held") {
                cloud.paused[1245] != nil && cloud.paused[1246] != nil
            }
            cloud.unavailable = true
            cloud.paused.removeValue(forKey:1245)?.resume()
            try await wait("other device's failure settles") { trace.received == [1245] }
            try check(main.keys.count == 2 && other.keys.isEmpty && trace.notices == ["没收到回应"],
                      "other device cannot erase this television's pending keys")
            cloud.unavailable = false
            cloud.paused.removeValue(forKey:1246)?.resume()
            try await wait("main television finishes all three keys") { trace.received.count == 4 }
            try check(cloud.calls.filter { $0.0 == "sample" }.map(\.1) == [1246,1246,1246] &&
                      cloud.calls.filter { $0.0 == "other" }.map(\.1) == [1245] &&
                      trace.notices == ["没收到回应"], "each explicit key is sent exactly once in its original scope")
            print("PASS owner remote other-device failure main=3 other=1 replay=0")
        }
        for timeout in [false,true] {
            let (ui, cloud, original, _) = try await fixture(1314,many:true)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            let lamp = original.field(1314)!
            cloud.useDeviceGate = true
            cloud.customDevices = ["sample","other"].map { id -> JSON in
                ["did":id,"name":"示例"+id,"model":lamp.model,"spec_type":lamp.specs[0],"parent_id":"hub","isOnline":true]
            } + [["did":"hub","model":"lumi.gateway.v3","isOnline":true]]
            ui.refresh()
            try await wait("same gateway siblings ready") {
                ui.commands.devices["sample"]?.target.identity.parent == "hub" &&
                ui.commands.devices["sample"]?.readings[1314]?.value == 1 &&
                ui.commands.devices["other"]?.readings[1314]?.value == 1
            }
            let first = ui.commands.devices["sample"]!, second = ui.commands.devices["other"]!
            cloud.pauseOnce.insert(1314)
            ui.commands.requestValue(first,lamp,0)
            try await wait("same gateway first operation held") { cloud.paused[1314] != nil && trace.deadlines[1314] != nil }
            if timeout {
                trace.deadlines.removeValue(forKey:1314)?.resume()
                try await wait("first operation timed out") { first.sent == nil }
            }
            ui.commands.requestValue(second,lamp,0)
            try await wait("same gateway second operation independent") { cloud.calls.count == 2 }
            try check(cloud.calls.map(\.0) == ["sample","other"],
                      "same gateway does not block or change physical targets")
            print("PASS owner sibling timeout=\(timeout) writes=2 replay=0")
        }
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
            var nextRead: CheckedContinuation<Void, Never>?
            c.commands.syntheticVerificationStep = { offset in
                if offset == 2500 { await withCheckedContinuation { nextRead = $0 } }
            }
            api.frozen.insert(p.line)
            c.commands.requestValue(d,p,0)
            c.commands.requestValue(d,p,0)
            try await wait("old reading") { api.calls.count == 1 && d.checking }
            try await wait("first post-off GET returned before the matching read") { nextRead != nil }
            try check(api.reads.dropFirst(before).contains(p.line), "verification actually queried the outlet key")
            try check(c.commands.prompt == nil && d.pending != nil && d.readings[p.line]?.value == 1,
                      "off cannot be confirmed by old value")
            api.samples[p.line] = 0
            c.commands.syntheticVerificationStep = nil
            nextRead?.resume()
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
        storage.blockedKey = "operations"
        ui.commands.requestValue(row,p,0)
        try await wait("valid send independent of obsolete journal storage") { cloud2.calls.count == 1 && row.pending == nil }
        try check(!row.blocked && storage.values["operations"] == nil,"in-memory result never writes obsolete storage")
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
        try await wait("scope changed") { view.state.inventory?.devices.first?.roomID == "8" }
        view.commands.requestValue(target,p,0)
        try await wait("room does not change routing") { changed.calls.count == 2 }
        changed.deny = true
        view.refresh()
        try await wait("access removed") { view.commands.devices.isEmpty }
        view.detach()
        print("PASS concurrent devices, logout, scope, stale transport, journal failure, drafts and denial")
    }

    private static func unknownResults() async throws {
        let (c,api,d,_) = try await fixture(167)
        let p = d.field(167)!
        c.commands.syntheticVerificationStep = { _ in }
        api.frozen.insert(p.line)
        c.commands.requestValue(d,p,0)
        try await wait("old value rolls back power off") { d.pending == nil }
        try check(api.calls.count == 1 && d.readings[167]?.value == 1 &&
                  !d.unknown && c.commands.notice == "没成功","verified mismatch rolls back once without a question")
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
        let lamp = MijiaCatalog.properties.first { $0.line == 1314 }!
        let api = PropertyCloud(lamp.model,lamp.specs[0])
        api.useDeviceGate = true
        let childRow: JSON = ["did":"sample","name":"子灯","model":lamp.model,"spec_type":lamp.specs[0],
                              "parent_id":"hub","channel_id":"1","isOnline":true]
        let sibling: JSON = ["did":"other","name":"独立灯","model":lamp.model,"spec_type":lamp.specs[0],"isOnline":true]
        api.devices = ["sample","other"]
        api.customDevices = [childRow,sibling,["did":"hub","model":"lumi.gateway.v3","isOnline":true]]
        let familyVault = MijiaVault(TestStorage())
        try familyVault.logout()
        try familyVault.save(credentials("100"))
        let family = MijiaControl(api:api,vault:familyVault)
        family.attach()
        try await wait("genuine child and independent sibling ready") {
            family.commands.devices["sample"]?.readings[1314] != nil && family.commands.devices["other"]?.readings[1314] != nil
        }
        let child = family.commands.devices["sample"]!
        try check(lamp.decode(1) == nil && lamp.decode(true) == 1,"integer is not a boolean reading")
        api.pauseOnce.insert(lamp.line)
        family.commands.requestValue(child,lamp,0)
        try await wait("child sent") { api.paused[lamp.line] != nil }
        family.commands.requestValue(family.commands.devices["other"]!,lamp,0)
        api.paused.removeValue(forKey:lamp.line)?.resume()
        try await wait("child settled") { child.pending == nil && !child.checking && api.calls.count == 2 }
        var split = childRow
        split["parent_id"] = "other"
        split["channel_id"] = nil
        api.customDevices = [split,sibling]
        family.refresh()
        try await wait("previous channel identity retired") {
            family.state.load == .loaded && family.commands.devices["sample"] == nil
        }
        family.beginReview("sample")
        family.commands.requestValue(child,lamp,1)
        try check(family.state.inventory?.devices.map(\.id) == ["other"] && family.state.review == nil &&
                  api.calls.map(\.0) == ["sample","other"],
                  "same-model split is hidden; stale child cannot send, and its independent sibling sent once")
        family.detach()

        let (auth,blocked,d,_) = try await fixture(1314)
        auth.logout()
        auth.commands.requestValue(d,lamp,0)
        try check(blocked.calls.isEmpty,"signed-out means zero calls")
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
        try check(row.value(row.field(1162)!) == 2 && !ac.commands.available(row,temperature,24) &&
                  ac.commands.selectable(row,temperature,24), "missing mode preserves reading without bypassing interlock")
        ac.commands.requestValue(row,temperature,24)
        try check(ac.commands.prompt?.mode == nil && ac.commands.prompt?.risk == .confirm && a.calls.isEmpty,
                  "a missing current AC mode requires confirmation")
        ac.commands.cancelPrompt()
        ac.detach()
        let (air,fan,purifier,_) = try await fixture(1360)
        fan.samples[1360] = 3
        await air.commands.read(purifier)
        let mode = purifier.field(1360)!
        try check(purifier.value(mode) == 3 && !mode.choices.contains(3) &&
            !air.commands.available(purifier,mode,3),"None is neither an option nor a checked selection")
        air.detach()
        for key in [394,973] {
            let field = MijiaCatalog.properties.first { $0.line == key }!
            let probe = PropertyCloud(field.model,field.specs[0])
            let root: JSON = ["did":"other","name":"父设备","model":field.model,"spec_type":field.specs[0],"isOnline":true]
            var alias = root
            alias["did"] = "sample"
            alias["parent_id"] = "other"
            probe.devices = ["sample","other"]
            probe.customDevices = [alias,root]
            probe.useDeviceGate = true
            let vault = MijiaVault(TestStorage())
            try vault.logout()
            try vault.save(credentials("100"))
            let ui = MijiaControl(api:probe,vault:vault)
            ui.attach()
            try await wait("authoritative parent ready") { ui.commands.devices["other"]?.readings[key] != nil }
            ui.beginReview("sample")
            let identity = MijiaIdentity(account:"100",region:"cn",home:"20",owner:"100",did:"sample",
                                         model:field.model,parent:"other",parentModel:field.model)
            let target = MijiaCommandTarget(identity:identity,spec:field.specs[0],epoch:UUID())
            do {
                _ = try await probe.submit(.adversarial(target,property:field,value:0),session:credentials("100"))
                throw Failure(message:"split alias encoded")
            } catch MijiaFailure.unsafe {}
            try check(probe.rejectedAtBoundary == 1 && probe.calls.isEmpty && ui.state.review == nil &&
                      ui.state.inventory?.devices.map(\.id) == ["other"] &&
                      !probe.propertyRequests.joined().contains { $0["did"] as? String == "sample" },
                      "split alias is hidden, unread and rejected at wire boundary")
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
        var finalRead: CheckedContinuation<Void,Never>?
        fresh.commands.syntheticVerificationStep = { step in
            if step == 10000 { await withCheckedContinuation { finalRead = $0 } }
        }
        defer { finalRead?.resume() }
        fresh.commands.requestValue(y,lamp,0)
        try await wait("quiet window starts with the actual acknowledgement") {
            b.calls.count == 1 && y.display[1314] == 0 && y.quietUntil[1314] != nil
        }
        try await wait("first two stale reads do not change the display") { finalRead != nil }
        try check(y.quietUntil[1314].map { $0 > .now } == true, "quiet window active at the stale poll")
        let powerReads = b.reads.filter { $0 == 1314 }.count
        await fresh.commands.read(y)
        try check(b.reads.filter { $0 == 1314 }.count == powerReads &&
                  y.value(lamp) == 0 && y.readings[1314] == nil, "quiet stale poll rejected")
        finalRead?.resume()
        finalRead = nil
        try await wait("third confirmed observation wins silently") { y.value(lamp) == 1 && !y.checking }
        try check(b.calls.count == 1 && fresh.commands.notice == nil, "final read changes display without a resend")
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
        try await Task.sleep(for:.milliseconds(25))
        try check(rate.calls.count == 1 && restricted.failure,"429 triggers no automatic replay")
        rate.results[1314] = nil
        limited.commands.requestValue(restricted,lamp,0)
        try await wait("429 allows a new explicit tap") { rate.calls.count == 2 && restricted.pending == nil }
        try check(rate.calls.last?.0 == "sample" && rate.calls.last?.2 == 0, "only the new tap writes")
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
            try await wait("bounded verification "+reason) { device.pending == nil }
            try check(!device.unknown && m.calls.count == 1 &&
                      ["没成功","没收到回应"].contains(c.commands.notice ?? ""), "unverified outlet settles without a replay")
            c.detach()
            if reason == "missing" {
                let reopened = MijiaControl(api:m,vault:MijiaVault(storage))
                reopened.attach()
                try await wait("fresh inventory restored") { reopened.state.load == .loaded && reopened.commands.devices["sample"] != nil }
                let restored = reopened.commands.devices["sample"]!
                try check(!restored.unknown && restored.pending == nil,"no unresolved operation after restart")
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
        let initialTap = ContinuousClock.now
        var inputTime = initialTap
        taps.commands.syntheticTapTime = { inputTime }
        taps.commands.tapSwitch(light,lamp,0)
        try await wait("first response settles") { tapCloud.calls.count == 1 && light.pending == nil && !light.checking }
        inputTime = initialTap + .milliseconds(399)
        taps.commands.tapSwitch(light,lamp,1)
        try await Task.sleep(for:.milliseconds(20))
        try check(tapCloud.calls.count == 1 && light.value(lamp) == 0,"no second toggle within 400 ms even after the first receipt")
        inputTime = initialTap + .milliseconds(400)
        taps.commands.tapSwitch(light,lamp,1)
        try await wait("new tap at debounce limit") { tapCloud.calls.count == 2 }
        try check(tapCloud.calls.map(\.2) == [0,1], "only the independent tap changes the switch back")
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
        let timedOutReads = lateRead.reads.filter { $0 == 1314 }.count
        let siblingReads = lateRead.reads.filter { $0 == 1315 }.count
        await timeout.commands.read(isolated)
        try check(lateRead.reads.filter { $0 == 1314 }.count == timedOutReads &&
                  lateRead.reads.filter { $0 == 1315 }.count > siblingReads &&
                  timeout.commands.available(isolated,lamp,0), "timeout isolates one read and preserves known control state")
        timeout.commands.requestValue(isolated,lamp,0)
        try await wait("user write after isolated read timeout") { lateRead.calls.count == 1 }
        try check(lateRead.calls.first?.0 == "sample" && lateRead.calls.first?.1 == lamp.line,
                  "only the explicit tap writes after the timeout")
        timeout.detach()
        let (on,network,undecided,_) = try await fixture(1314)
        network.unavailable = true
        network.missing.insert(1315)
        on.commands.requestValue(undecided,undecided.field(1315)!,45)
        try await wait("brightness uncertainty settles") { undecided.pending == nil && on.commands.notice == "没收到回应" }
        network.unavailable = false
        on.commands.requestValue(undecided,lamp,0)
        try await wait("independent stop") { network.calls.count == 2 && undecided.pending == nil }
        try check(!undecided.unknown && network.calls.map { $0.1 } == [1315,1314],
                  "bounded uncertainty does not block or replay a different explicit operation")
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
                    let t = MijiaCommandTarget(identity:identity,spec:spec,epoch:UUID())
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
                try check(ui.state.review?.identity.did == "sample","actual card required")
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
            try check(d.pending != nil,"locked in flight")
            ui.commands.requestValue(d,op,0)
            try check(api.calls.count == 1 && d.pending != nil,"duplicate in flight")
            timer?.resume()
            try await wait("watchdog \(line)") { d.sent == nil }
            if [1289,1239,1379,1296].contains(line) {
                try check(!d.unknown && d.pending == nil,"timeout released")
                let feedback = line == 1379 ? nil : "没收到回应"
                try check(ui.commands.notice == feedback,"timeout policy")
                ui.commands.syntheticDeadline = nil
                ui.commands.requestValue(d,op,0)
                try await wait("new explicit press") { api.calls.count == 2 && d.sent == nil }
            } else {
                try check(!d.unknown && d.pending == nil && ui.commands.notice == "没收到回应","unknown result releases controls")
                if [993,1100,1099,1111].contains(line) {
                    let stop = [993:995,1099:1100,1111:1112][line]
                    if let stop {
                        try check(d.field(stop)?.isStop == true && ui.commands.selectable(d,d.field(stop)!,0),
                                  "independent explicit stop remains available for \(line)")
                        ui.commands.syntheticDeadline = nil
                        ui.commands.requestValue(d,d.field(stop)!,0)
                        try await wait("stop respected") { api.calls.count == 2 && d.pending == nil }
                        try check(!d.unknown,"stop is a separate operation")
                    }
                }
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
            let minimum = [517:5,1260:1][line] ?? 0
            let initial = d.readings[line]!
            api.samples[line] = 0
            await ui.commands.read(d)
            try check(d.rowDetail == "音量 \(minimum)%","model zero policy keeps the last valid reading \(line)")
            if minimum > 0 {
                try check(d.readings[line]?.when == initial.when && !d.field(line)!.accepts(0),
                          "invalid zero is neither a fresh reading nor an admitted target")
            }
            let beforeMissing = d.readings[line]!
            api.missing.insert(line)
            await ui.commands.read(d)
            try check(d.rowDetail == "音量 \(minimum)%" && d.readings[line]?.when == beforeMissing.when,
                      "omitted volume preserves last observation \(line)")
            api.missing.remove(line)
            api.samples[line] = Double(minimum + 1)
            await ui.commands.read(d)
            let updated = d.readings[line]!
            try check(d.rowDetail == "音量 \(minimum + 1)%","valid volume updates display \(line)")
            for n in [-1,101] {
                api.samples[line] = Double(n)
                await ui.commands.read(d)
                try check(d.rowDetail == "音量 \(minimum + 1)%" && d.readings[line]?.when == updated.when &&
                          !ui.commands.selectable(d,d.field(line)!,Double(n)), "out of range is not trusted \(line)")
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
                try check(api.calls.count == 1 && !d.unknown && d.pending == nil,"single stop")
                let expected = result == 0 ? "已发送" : result == -704083036 ? "没收到回应" : "没成功"
                try check(ui.commands.notice == expected,"close result")
                try check(!d.heaterDimmed && api.calls.count == 1,"no retry after answering")
                ui.detach()
            }
        }
        let fields = MijiaCatalog.properties + MijiaCatalog.operations
        func item(_ n:Int) -> MijiaProperty { fields.first { $0.line == n }! }
        let wall = MijiaDeviceName(base:"墙壁开关",suffix:"",full:"墙壁开关",duplicate:false)
        try check(item(394).title(device:wall,name:item(394).titleLabel,value:1).hasSuffix("左键？") &&
                  item(1232).title(device:label,name:"关闭",value:0) == "关闭客厅音箱？", "safety confirmation wording retained")
        try check(item(993).isStop && item(1100).isStop, "independent stop still supported")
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
            if ["excess","old"].contains(outcome) { ui.commands.syntheticVerificationStep = { _ in } }
            let value = timer.next(from:2820,direction:1)
            try await tap(ui,d,timer,value)
            try await wait("countdown readback \(outcome)") { d.pending == nil || d.unknown }
            try check(api.calls.count == 1 && api.calls[0].2 == 3000 && !d.unknown &&
                      (["excess","old"].contains(outcome) ? ui.commands.notice == "没成功" : ui.commands.notice == nil),
                      "bounded countdown \(outcome)")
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
            let fenced = MijiaControl(api:api,vault:MijiaVault(store))
            fenced.attach()
            try check(fenced.state.page == .expired && fenced.state.homes.isEmpty &&
                      fenced.state.inventory == nil && fenced.commandContext("sample") == nil &&
                      api.calls.count == 1, "restart before receipt requires new authentication and cannot replay")
            api.paused.removeValue(forKey:line)?.resume()
            try await wait("old in-process receipt settles before second reopen") {
                !store.values.keys.contains { $0.hasSuffix("request-verification") }
            }
            try check(fenced.state.page == .expired && fenced.state.inventory == nil &&
                      api.calls.count == 1, "late receipt cannot open an already fenced page")
            fenced.detach()
            let reopened = MijiaControl(api:api,vault:MijiaVault(store))
            reopened.attach()
            try await wait("reopen without replay") { reopened.commands.devices["sample"] != nil }
            try await Task.sleep(for:.milliseconds(20))
            try check(api.calls.count == 1 && reopened.commands.devices["sample"]?.pending == nil,
                      "restart preserves resets and releases playback without repeating either")
            reopened.detach()
        }
        try check(MijiaCopy.guideSections.map { $0.0 } == ["设备","窗帘","热水器","插座","网关路由"],"guide matches direct cards and curtain slider")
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
                let t = MijiaCommandTarget(identity:identity,spec:spec,epoch:UUID())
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
        try await wait("unconfirmed TV volume settles") { d.pending == nil && tv.commands.notice == "没收到回应" }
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
                guard let list = first.state.inventory else { throw Failure(message:"missing completed inventory") }
                let item = list.devices.first { $0.id == did }
                let opens = item.map(list.canOpenControls) ?? false
                try check(item == nil && list.devices.map(\.id) == (owner.map { [$0] } ?? []),
                          "split stays hidden while its independently returned parent remains visible")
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
                let restored = ui.state.review != nil || ui.commandContext(did)?.0.identity != nil ||
                    ui.commandContext(did) != nil || ui.commands.devices[did] != nil
                let target = MijiaCommandTarget(identity:key,spec:p.specs[0],epoch:UUID())
                let permits = target.permits(p,0)
                do {
                    _ = try await api.submit(.adversarial(target,property:p,value:0),session:credentials("100"))
                } catch MijiaFailure.unsafe {}
                print("SPLIT",model,form,"open",opens,"review",reviews,"restored",restored,
                      "permits",permits,"writes",api.calls.count)
                let readSplit = api.propertyRequests.joined().contains { $0["did"] as? String == did }
                if opens || reviews || restored || permits || readSplit || !api.calls.isEmpty || api.rejectedAtBoundary != 1 {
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
                let target = MijiaCommandTarget(identity:key,spec:p.specs[0],epoch:UUID())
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
            guard ui.state.review?.identity.did == did,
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
                      ui.commands.devices[id] == nil && ui.commandContext(id)?.0.identity == nil,"read-only invalid row")
        }
        for (id,_) in good {
            ui.beginReview(id)
            guard ui.state.review?.identity.did == id,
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
        try check(conflicting.devices[0].roomID == nil && !conflicting.canOpenControls(conflicting.devices[0]),
                  "isolated reader without current homes cannot clear a grouping restriction")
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

    static func diffuserAfterOmission() async throws {
        let base = MijiaCatalog.properties.first { $0.line == 809 }!
        for spec in base.specs {
            let (ui, cloud, d, _) = try await fixture(809,spec:spec)
            cloud.useDeviceGate = true
            let feature = d.field(815)!
            cloud.samples[815] = 1
            await ui.commands.read(d)
            cloud.missing.insert(815)
            await ui.commands.read(d)
            try check(d.value(feature) == 1 && ui.commands.selectable(d,feature,0),
                      "one omission preserves known-on state and allows disabling")
            try check(!ui.commands.selectable(d,feature,1), "omission cannot authorize enabling")
            ui.commands.tapSwitch(d,feature,0)
            try await wait("exact disable reaches the wire") { cloud.calls.count == 1 }
            try check(cloud.calls[0].0 == "sample" && cloud.calls[0].1 == 815 && cloud.calls[0].2 == 0,
                      "only the feature is disabled")
            ui.detach()
        }
        print("PASS K815 one omitted own reading: both specs disable once, enable blocked")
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
                guard ui.state.review?.identity.did == row.id else {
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
                try check(next.commands.devices["sample"]?.target.identity == d.target.identity &&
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
            guard ui.state.review?.identity.did == "sample" else {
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
        try check(ui.state.review?.identity.did == other,"same-name device opens by DID")
        ui.cancelReview()
        try check(ui.commandContext("sample")?.0 == rechecked.target && ui.commandContext(other)?.0.identity.did == other,
                  "same-name sibling cannot reuse grant")
        api.pauseOnce.insert(1314)
        ui.commands.requestValue(rechecked,p,0)
        try await wait("old reply suspended") { api.paused[1314] != nil }
        var moved = row, second = parent
        moved["parent_id"] = "next"
        second["did"] = "next"
        try await replace([moved,second])
        try check(ui.commandContext("sample")?.0.identity.parent == "next","new parent establishes distinct route")
        let newGrant = try await verify()
        try check(newGrant.target.identity != rechecked.target.identity,"new grant after move")
        api.paused.removeValue(forKey:1314)?.resume()
        try await Task.sleep(for:.milliseconds(30))
        try check(api.calls.count==1 && newGrant.value(p)==1 && newGrant.pending==nil,"late result dropped")
        var identified = moved
        identified["channel_id"]="port"
        try await replace([identified,second])
        try check(ui.commandContext("sample")?.0.identity.channel == "port","known channel binds to current route")
        _ = try await verify()
        var collision=identified
        collision["did"]=other
        try await replace([identified,collision,second])
        try check(ui.commandContext("sample")==nil && !ui.state.inventory!.canOpenControls(ui.state.inventory!.devices[0]),
                  "known channel collision")
        var unknownOnline = row
        unknownOnline["isOnline"] = nil
        try await replace([unknownOnline,parent])
        ui.beginReview("sample")
        try check(ui.state.review?.identity.did == "sample" && ui.commandContext("sample") != nil,
                  "ordinary device with unspecified online status can open when its parent is verified")
        ui.cancelReview()
        var unknownParentOnline = parent
        unknownParentOnline["isOnline"] = nil
        try await replace([unknownOnline,unknownParentOnline])
        ui.beginReview("sample")
        try check(ui.state.review == nil && ui.commandContext("sample") == nil,
                  "child stays blocked when parent is not expressly online")
        for key in ["model","name","spec_type","did"] {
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
                        let displayed = d.value(p)
                        let target: Double = p.isAction ? 0 : p.isSwitch ? (displayed == 1 ? 0:1) :
                            (displayed == p.maximum ? p.minimum:p.maximum)
                        let permitted = (p.line == 817 || (p.line == 815 && target == 1)) ? main == 1 :
                            (p.line == 813 ? light == 1 : true)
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
                let value = d.readings[p.line]!.value
                let recorded = d.readings[p.line]!.when
                api.missing.insert(p.line)
                await ui.commands.read(d)
                let target = value == p.minimum ? p.maximum : p.minimum
                try check(d.readings[p.line]?.value == value && d.readings[p.line]?.when == recorded,
                          "M48 omission leaves the previous reading unchanged \(p.line)")
                try check(ui.commands.selectable(d,p,target) == (p.line != 815 || (value == 1 && target == 0)),
                          "M48 permits only known-on K815 disable after its own omission \(p.line)")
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
            try check(ui.commands.selectable(d,duration,target) && d.sent != nil,
                      "same device stays selectable while its one write is held")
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
            try check(ui.commands.selectable(d,duration,target), "known ordinary setting survives a stale reading")
            api.results[810] = nil
            let beforeStaleTap = api.calls.count
            ui.commands.requestValue(d,duration,target)
            try await wait("explicit stale-setting tap") { api.calls.count == beforeStaleTap + 1 && d.pending == nil }
            try check(api.calls.last?.1 == 810 && api.calls.last?.2 == target,
                      "only the new explicit setting request was sent")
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
        for outcome in ["success","failure","unconfirmed"] {
            let (ui, cloud, d, store) = try await fixture(1153)
            let trace = RenewalReceiptTrace(ui)
            defer { trace.detach(ui,cloud) }
            let power = d.field(1153)!
            cloud.useDeviceGate = true
            cloud.pauseOnce.insert(1153)
            if outcome == "failure" { cloud.results[1153] = -704040003 }
            if outcome == "unconfirmed" { cloud.results[1153] = -704083036 }
            ui.commands.requestValue(d,power,0)
            try await wait("heater close held") { cloud.paused[1153] != nil }
            ui.commands.requestValue(d,power,0)
            try check(cloud.calls.count == 1, "duplicate close remains suppressed")
            cloud.paused.removeValue(forKey:1153)?.resume()
            try await wait("heater settles") { trace.received == [1153] && d.pending == nil }
            let expected = outcome == "success" ? "已发送" : outcome == "failure" ? "没成功" : "没收到回应"
            let pending = try MijiaVault(store).pending(for:d.target.identity)
            try check(trace.notices == [expected] && cloud.calls.map(\.1) == [1153] &&
                      cloud.calls.map(\.2) == [0] && !cloud.reads.contains(1153) && pending == nil,
                      "heater sends only close, never reads write-only key, and retains no unresolved operation")
            print("PASS heater close",outcome)
        }
    }
}
#endif
