#if targetEnvironment(simulator)
import Foundation
import CoreFoundation
import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
final class MijiaFixtureInventoryGate {
    private var held: CheckedContinuation<Void,Never>?
    private let purpose: String
    init(purpose: String = "cold") { self.purpose = purpose }
    private var release: String { "i1.fixture.\(purpose)-release." + MijiaFixtureTrace.scope.uuidString.lowercased() }

    static func reportSnapshotSaved() {
        MijiaFixtureTrace.record("owner-cold-snapshot-saved")
        let saved = "i1.fixture.cold-saved." + MijiaFixtureTrace.scope.uuidString.lowercased()
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue:saved as CFString),nil,nil,true)
    }

    func waitForRelease(event: String? = nil) async {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(center,pointer,{ _, pointer, _, _, _ in
            guard let pointer else { return }
            let gate = Unmanaged<MijiaFixtureInventoryGate>.fromOpaque(pointer).takeUnretainedValue()
            Task { @MainActor in gate.resume() }
        },release as CFString,nil,.deliverImmediately)
        defer { CFNotificationCenterRemoveObserver(center,pointer,CFNotificationName(rawValue:release as CFString),nil) }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(); return }
                held = continuation
                MijiaFixtureTrace.record(event ?? "owner-\(purpose)-inventory-entered")
                let entered = "i1.fixture.\(purpose)-entered." + MijiaFixtureTrace.scope.uuidString.lowercased()
                CFNotificationCenterPostNotification(center,CFNotificationName(rawValue:entered as CFString),nil,nil,true)
            }
        } onCancel: {
            Task { @MainActor in self.resume() }
        }
    }

    private func resume() {
        let pending = held
        held = nil
        pending?.resume()
    }
}

@MainActor
final class MijiaFixtureTerminationGate {
    private let request: String
    private let settled: () -> Bool
    private(set) var paused = false

    init(settled: @escaping () -> Bool) {
        self.settled = settled
        request = "i1.fixture.restart-pause." + MijiaFixtureTrace.scope.uuidString.lowercased()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), { _, pointer, _, _, _ in
                guard let pointer else { return }
                let gate = Unmanaged<MijiaFixtureTerminationGate>.fromOpaque(pointer).takeUnretainedValue()
                Task { @MainActor in await gate.prepare() }
            }, request as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(rawValue:request as CFString), nil)
    }

    private func prepare() async {
        guard !paused else { return }
        paused = true
        let deadline = ContinuousClock.now + .seconds(8)
        while !settled() {
            guard ContinuousClock.now < deadline else { return }
            do { try await Task.sleep(for:.milliseconds(25)) } catch { return }
        }
        MijiaFixtureTrace.record("owner-restart-requests-settled")
        let name = "i1.fixture.restart-ready." + MijiaFixtureTrace.scope.uuidString.lowercased()
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue:name as CFString), nil, nil, true)
    }
}

@MainActor
final class MijiaSimulator: MijiaSyntheticTransport {
    static func seedCurtainDirection(_ vault: MijiaVault, mode: String) {
        guard mode == "card-945",
              let raw = ProcessInfo.processInfo.environment["SMARTHOME_I1_CURTAIN_ENDPOINT"],
              let endpoint = Int(raw), endpoint == 0 || endpoint == 100,
              let model = MijiaCatalog.properties.first(where: { $0.line == 945 })?.model else { return }
        let identity = MijiaIdentity(account: "100", region: "cn", home: "40", owner: "100",
                                     did: mode, model: model, parent: nil, parentModel: nil)
        try? vault.saveCurtainDirection(endpoint, for: identity)
    }
    private var written = [String: Any]()
    private func address(_ row: JSON) throws -> String {
        guard let service = number(row["siid"]), let field = number(row["piid"]) else { throw MijiaFailure.invalid }
        return try identifier(row["did"]) + "/\(service)/\(field)"
    }
    func submit(_ delivery: MijiaDelivery, session: MijiaSession) async throws -> JSON {
        guard enabled else { throw MijiaFailure.disconnected }
        MijiaFixtureTrace.restartWriteAttempts += 1
        if mode == "owner-unknown-switch" { MijiaFixtureTrace.unknownWrites += 1 }
        if mode == "owner-disabled-slider" { MijiaFixtureTrace.disabledWrites += 1 }
        let checkingUSB = mode == "card-168"
        if checkingUSB { MijiaFixtureTrace.usbAttempts += 1 }
        defer {
            if checkingUSB && (MijiaFixtureTrace.usbAttempts != 1 || MijiaFixtureTrace.usbOffWrites != 1) {
                MijiaFixtureTrace.record("unexpected-handoff")
            }
        }
        // Exercise the device permission boundary; this class never posts to a network.
        if (splitProfile != nil && mode != "owner-list-b-keys") || mode == "diffuser-blocked" {
            if splitProfile != nil { MijiaFixtureTrace.listBWriteAttempts += 1 }
            // Neither negative scenario includes an intentional submission. Make
            // any handoff observable even if final consumption would reject it.
            MijiaFixtureTrace.record("unexpected-handoff")
        }
        let body = try delivery.consume(session)
        if ProcessInfo.processInfo.environment["SMARTHOME_I1_PAUSE_COLD_INVENTORY"] == "1" ||
            ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_COLD_INVENTORY"] == "1" ||
            ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_FOREGROUND_RELOAD"] == "1" {
            MijiaFixtureTrace.coldWrites += 1
        }
        if checkingUSB {
            // Check the consumed wire tuple independently of the UI. AC power is 2/1.
            guard MijiaFixtureTrace.usbAttempts == 1, !delivery.isAction,
                  let rows = body["params"] as? [JSON], rows.count == 1,
                  let usb = rows.first, usb.count == 4, usb["did"] as? String == "card-168",
                  number(usb["siid"]) == 3, number(usb["piid"]) == 1,
                  let property = card?.0, property.line == 168, property.decode(usb["value"]) == 0
            else { throw MijiaFailure.invalid }
        }
        if delivery.isAction {
            guard var action = body["params"] as? JSON, action.count == 3 else { throw MijiaFailure.invalid }
            if mode == "card-1285" { MijiaFixtureTrace.record("play-dispatched") }
            action["code"] = 0
            return ["code":0,"result":action]
        }
        guard var row = (body["params"] as? [JSON])?.first else { throw MijiaFailure.invalid }
        if mode == "card-945", number(row["siid"]) == 2, number(row["piid"]) == 3 {
            MijiaFixtureTrace.curtainTargetWrites += 1
            #if targetEnvironment(simulator)
            MijiaCurtainTrace.consume(attempt:delivery.curtainAttempt, count:MijiaFixtureTrace.curtainTargetWrites,
                                      target:number(row["value"]))
            #endif
        }
        if diffuser {
            guard let p = MijiaCatalog.properties.first(where:{ $0.line == 815 }),
                  (body["params"] as? [JSON])?.count == 1, row.count == 4,
                  row["did"] as? String == mode, number(row["siid"]) == p.service, number(row["piid"]) == p.field,
                  mode != "diffuser-blocked", p.decode(row["value"]) == (mode == "diffuser-enable" ? 1:0)
            else { throw MijiaFailure.invalid }
            MijiaFixtureTrace.record(mode)
        }
        if let gateway {
            guard let params = body["params"] as? [JSON], params.count == 1, row.count == 4,
                  row["did"] as? String == mode, number(row["siid"]) == 2, number(row["piid"]) == 1,
                  let field = card?.0, field.line == gateway.line,
                  field.decode(row["value"]) == (gateway.line == 945 ? 1 : 0) else {
                throw MijiaFailure.invalid
            }
            if gateway.line == 945 { MijiaFixtureTrace.gatewayMotorWrites += 1 }
            MijiaFixtureTrace.record("child-" + gateway.hub + "-" + gateway.kind)
        }
        if mode == "owner-list-b-keys" {
            guard row["did"] as? String == mode + ".s12x",
                  let service = number(row["siid"]), let field = number(row["piid"]),
                  let value = row["value"] as? Bool else {
                MijiaFixtureTrace.record("unexpected-handoff")
                throw MijiaFailure.unsafe
            }
            let write = "\(service)-\(field)-\(value ? 1 : 0)"
            if service == 10 {
                let gate = MijiaFixtureInventoryGate(purpose: "list-b-left")
                await gate.waitForRelease(event: "owner-list-b-left-write-entered")
            }
            MijiaFixtureTrace.listBParentWrites.append(write)
            MijiaFixtureTrace.record("owner-list-b-parent-write-" + write)
        }
        written[try address(row)] = row.removeValue(forKey: "value")
        if checkingUSB { MijiaFixtureTrace.usbOffWrites += 1 }
        row["code"] = 0
        return ["code":0, "result":[row]]
    }
    let enabled: Bool
    let mode: String
    private var gateway: (hub:String, model:String, kind:String, line:Int)? {
        let terms = mode.split(separator:"-").map(String.init)
        guard terms.count == 3, terms[0] == "gateway",
              let model = ["hub":"xiaomi.gateway.hub1","lumi":"lumi.gateway.v3"][terms[1]],
              let key = ["lamp":1314,"wall":644,"curtain":945,"plug":190][terms[2]] else { return nil }
        return (terms[1],model,terms[2],key)
    }
    private var diffuser: Bool { ["diffuser-blocked","diffuser-enable","diffuser-disable"].contains(mode) }
    private var splitProfile: MijiaProperty? {
        guard let key = ["owner-list-b-keys":394, "split-panel":394, "split-triple":973, "split-double":655, "split-neutral":671][mode]
        else { return nil }
        return MijiaCatalog.properties.first { $0.line == key }
    }
    private var card: (MijiaProperty,String)? {
        if ["owner-unknown-switch","owner-disabled-slider"].contains(mode),
           let lamp = MijiaCatalog.properties.first(where: { $0.line == 1314 }) {
            return (lamp,"示例灯")
        }
        if diffuser, let p = MijiaCatalog.properties.first(where:{ $0.line == 809 }) {
            return (p,"示例香薰机")
        }
        let labels = [1314:"示例灯",168:"示例插座",394:"示例墙壁开关",1161:"示例空调",
                      1360:"示例净化器",1285:"示例音箱",1232:"示例电视",945:"示例窗帘",973:"示例三开",
                      1099:"示例洗衣机",1153:"热水器",179:"示例只读插座",1383:"示例风扇"]
        if let gateway, let p = MijiaCatalog.properties.first(where:{ $0.line == gateway.line }) {
            return (p,[1314:"示例灯",644:"示例墙壁开关",945:"示例窗帘",190:"示例插座"][p.line]!)
        }
        guard mode.hasPrefix("card-"), let line = Int(mode.dropFirst(5)), let name = labels[line],
              let p = (MijiaCatalog.properties + MijiaCatalog.operations).first(where:{ $0.line == line })
        else { return nil }
        return (p,name)
    }
    private var startCount = 0
    private var failedRead = false
    private var deliveredInventory = false
    private var inventoryRequests = 0

    private let fixtureVault: MijiaVault?
    private var heldRestartProperty = false

    init(enabled: Bool, mode: String, fixtureVault: MijiaVault? = nil) {
        self.enabled = enabled
        self.mode = mode
        self.fixtureVault = fixtureVault
    }

    func start() async throws -> MijiaTicket {
        guard enabled else { throw MijiaFailure.disconnected }
        startCount += 1
        if mode == "code-failed", startCount == 1 { throw MijiaFailure.disconnected }
        return MijiaTicket(qr: URL(string: "https://example.invalid/photofixture")!,
            poll: URL(string: "https://example.invalid/pollfixture")!, base: [:])
    }

    func poll(_ url: URL) async throws -> JSON { [:] }

    func exchange(_ reply: JSON, base: MijiaSession) async throws -> MijiaSession {
        var fields = Dictionary(uniqueKeysWithValues: MijiaVault.fields.map { ($0, "fixture-only") })
        fields["userId"] = "100"
        fields["expireTime"] = "4102444800"
        return fields
    }

    func renew(_ previous: MijiaSession) async throws -> MijiaSession {
        if mode == "review-expired" || mode == "review-expired-list" { throw MijiaFailure.rejected }
        return previous
    }

    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        guard enabled else { throw MijiaFailure.disconnected }
        MijiaFixtureTrace.restartReads += 1
        switch api {
        case .homes:
            if mode == "empty" { return ["homelist": [JSON]()] }
            if gateway != nil {
                let room: JSON = ["id":"401","name":"示例客厅","dids":[mode,"fixture-hub"]]
                return ["homelist":[["id":"40","uid":"100","name":"示例屋","roomlist":[room]]]]
            }
            if card != nil || splitProfile != nil || mode == "guide-narrow" {
                return ["homelist":[["id":"40","uid":"100","name":"示例屋","roomlist":[["id":"401","name":"示例客厅"]]]]]
            }
            if mode == "review-device" {
                let rooms: [JSON] = [["id": "401", "name": "示例客厅", "dids": ["2001"]],
                                     ["id": "402", "name": "示例书房"]]
                return ["homelist": [["id": "40", "uid": "100", "name": "示例屋", "roomlist": rooms]]]
            }
            if mode == "review-rotation" {
                let rooms: [JSON] = [["id":"401","name":"示例客厅"], ["id":"402","name":"示例卧室"],
                                     ["id":"403","name":"示例书房"]]
                return ["homelist": [["id":"40","uid":"100","name":"示例屋","roomlist":rooms]]]
            }
            if mode == "review-expired" { throw MijiaFailure.auth }
            if deliveredInventory {
                if mode == "review-expired-list" { throw MijiaFailure.auth }
                if mode == "review-offline-list" { throw MijiaFailure.disconnected }
            }
            if ["review-single", "review-many", "review-retry", "review-rooms",
                "review-expired-list", "review-offline-list"].contains(mode) {
                let long = "示例长名称住宅用于验证窄屏房屋标题和列表省略效果"
                var rooms: [JSON] = [["id": "301", "name": "示例书房", "dids": ["2001"]]]
                if mode == "review-rooms" {
                    for i in 1...6 {
                        rooms.append(["id": String(301 + i), "name": "示例房间\(i)"])
                    }
                }
                var homes: [JSON] = [["id": "30", "uid": "100", "name": long, "roomlist": rooms]]
                if mode == "review-many" {
                    for i in 1...8 {
                        homes.append(["id": String(30 + i), "uid": "100", "name": "示例住宅\(i)"])
                    }
                }
                return ["homelist": homes]
            }
            return ["homelist": [
                ["id": "20", "uid": "100", "name": "示例乙屋", "roomlist": [
                    ["id": "101", "name": "示例客厅", "dids": ["1001"]],
                    ["id": "102", "name": "示例次卧", "dids": []]
                ]],
                ["id": "10", "uid": "100", "name": "示例甲屋", "roomlist": [
                    ["id": "201", "name": "示例书房", "dids": ["2001"]]
                ]]
            ]]
        case .devices:
            // The first authenticated inventory follows credential persistence,
            // which clears directions when a new account is saved.
            if inventoryRequests == 0, let fixtureVault {
                Self.seedCurtainDirection(fixtureVault, mode: mode)
            }
            inventoryRequests += 1
            if ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_FOREGROUND_RELOAD"] == "1", inventoryRequests == 2 {
                let gate = MijiaFixtureInventoryGate(purpose:"foreground")
                await gate.waitForRelease()
                try Task.checkCancellation()
                MijiaFixtureTrace.record("owner-foreground-inventory-released")
            }
            if ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_COLD_INVENTORY"] == "1", !deliveredInventory {
                deliveredInventory = true
                let gate = MijiaFixtureInventoryGate()
                await gate.waitForRelease()
                try Task.checkCancellation()
                MijiaFixtureTrace.record("owner-cold-inventory-released")
            }
            if ProcessInfo.processInfo.environment["SMARTHOME_I1_PAUSE_COLD_INVENTORY"] == "1", !failedRead {
                failedRead = true
                MijiaFixtureTrace.record("owner-cold-readonly")
                throw MijiaFailure.disconnected
            }
            try await Task.sleep(for: .milliseconds(350))
            if mode == "review-retry" && !failedRead {
                failedRead = true
                throw MijiaFailure.disconnected
            }
            deliveredInventory = true
            if mode == "review-rotation" {
                let devices: [JSON] = (1...24).map { index in
                    let name = [1: "示例首行灯", 24: "示例远端灯"][index] ?? "示例灯\(index)"
                    return ["did": "rotation-\(index)", "home_id": "40", "room_id": String(401 + (index - 1) / 8),
                     "name": name,
                     "model": "cuco.light.sl4", "spec_type": "urn:miot-spec-v2:device:light:0000A001:cuco-sl4:1",
                     "isOnline": true]
                }
                return ["device_info":devices]
            }
            if mode == "guide-narrow" {
                let plug = MijiaCatalog.properties.first { $0.line == 179 }!
                let examples: [JSON] = (1...22).map { n in
                    ["did":"example-\(n)","home_id":"40","room_id":"401","isOnline":true,
                     "model":plug.model,"spec_type":plug.specs[0],"name":"示例只读插座\(n)"]
                }
                return ["device_info":examples]
            }
            if let profile = splitProfile {
                // Four negative rows, plus a near-match root that must remain interactive.
                let root = mode + ".s12x"
                func example(_ did:String,_ name:String) -> JSON {
                    ["did":did,"name":name,"model":profile.model,"spec_type":profile.specs[0],
                     "room_id":"401","isOnline":true]
                }
                var attached = example(root + ".s1","同型主机分路")
                attached["parent_id"] = root
                let missing = example(mode + ".s12","未标主机分路")
                var zero = example(mode + ".s0","零值主机分路")
                zero["parent_id"] = 0
                var gatewayChild = example(mode + ".s003","网关直连分路")
                gatewayChild["parent_id"] = "fixture-hub"
                let hub: JSON = ["did":"fixture-hub","name":"示例网关","model":"lumi.gateway.v3",
                                 "room_id":"401","isOnline":true]
                let parentRows = [example(root,"示例主开关"),hub]
                if payload["get_split_device"] as? Bool == false,
                   ["support_smart_home","get_cariot_device","get_third_device"].allSatisfy({
                       payload[$0] as? Bool == true
                   }) {
                    MijiaFixtureTrace.listBRequests += 1
                    MijiaFixtureTrace.record("owner-list-b-request")
                }
                MijiaFixtureTrace.record("owner-list-b-returned-splits")
                return ["device_info": [attached,missing,zero,gatewayChild] + parentRows]
            }
            if let gateway, let (p,name) = card {
                let hub: JSON = ["did":"fixture-hub","name":"示例网关","model":gateway.model,"isOnline":true]
                let child: JSON = ["did":mode,"parent_id":"fixture-hub","name":name,"model":p.model,
                                   "spec_type":p.specs.last!,"isOnline":true]
                return ["device_info":[hub,child]]
            }
            if mode == "card-973", let (p, name) = card {
                let rows: [JSON] = ["card-973", "card-973.s2", "card-973.s3", "card-973.s4"].map {
                    ["did": $0, "name": $0 == mode ? name : "示例分路 " + $0,
                     "home_id": "40", "room_id": "401", "isOnline": true, "model": p.model, "spec_type": p.specs[0]]
                }
                return ["device_info": rows]
            }
            if let (p,name) = card {
                let row: JSON = ["did":mode,"home_id":"40","room_id":"401","isOnline":true,
                                 "model":p.model,"spec_type":p.specs.last!,"name":name]
                let scroll = mode == "owner-unknown-switch" &&
                    ProcessInfo.processInfo.environment["SMARTHOME_I1_UNKNOWN_SCROLL"] == "1"
                let peers: [JSON] = scroll ? (1...24).map {
                    ["did":"peer-\($0)","name":"示例只读设备 \($0)","home_id":"40","room_id":"401","isOnline":true]
                } : []
                return ["device_info": [row] + peers]
            }
            let home = payload["home_id"] as? Int ?? 0
            let did = home == 20 ? "1001" : "2001"
            return ["device_info": [["did": did, "name": "示例台灯", "home_id": String(home),
                "isOnline": home != 30, "model": "cuco.light.sl4", "spec_type": "urn:miot-spec-v2:device:light:0000A001:cuco-sl4:1"]]]
        case .properties:
            if !heldRestartProperty, number(payload["datasource"]) == 2,
               ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_RESTART_PROPERTY"] == "1" {
                guard let account = session["userId"],
                      fixtureVault?.snapshot(account:account)?.inventories.values.contains(where: {
                          $0.devices.contains { $0.id == mode }
                      }) == true else { throw MijiaFailure.storage }
                heldRestartProperty = true
                let gate = MijiaFixtureInventoryGate(purpose:"restart-property")
                await gate.waitForRelease(event:"owner-restart-property-entered")
                try Task.checkCancellation()
            }
            if splitProfile != nil, let params = payload["params"] as? [JSON] {
                MijiaFixtureTrace.listBSplitReads += params.filter {
                    ($0["did"] as? String)?.range(of:#"\.s[0-9]+$"#,options:.regularExpression) != nil
                }.count
            }
            let rows = payload["params"] as? [JSON] ?? []
            let ordered = mode == "card-973" ? Array(rows.reversed()) : rows
            return try ordered.map { row -> JSON in
                var result = row
                result["code"] = 0
                let key = try address(row)
                if let value = written[key] { result["value"] = value }
                else if mode == "owner-list-b-keys",
                        [10,11,12].contains(number(row["siid"]) ?? -1), number(row["piid"]) == 1 {
                    result["value"] = true
                }
                else if let (card,_) = card {
                    let spec = card.specs.last!
                    let candidates = MijiaCatalog.fields(model:card.model,spec:spec) +
                        MijiaCatalog.additional(model:card.model,spec:spec)
                    if let p = candidates.first(where:{ !$0.isAction && $0.readable &&
                        $0.service == number(row["siid"]) && $0.field == number(row["piid"]) }) {
                        if mode == "owner-unknown-switch" && p.line == 1314 {
                            if ordered.count == 1 && number(payload["datasource"]) == 2 {
                                MijiaFixtureTrace.unknownRefreshes += 1
                            }
                            return result
                        }
                        if diffuser && p.line == 809 && mode == "diffuser-disable" { return result }
                        let defaults:[Int:Double] = [809:mode == "diffuser-enable" ? 1:0,
                            815:mode == "diffuser-disable" ? 1:0,1152:45,1163:24,1285:30,1235:18,1315:70,1383:2820,
                            976:0,1305:MijiaPeriod(start:1320,end:420)!.packed]
                        let value = mode == "owner-disabled-slider" && p.line == 1314 ? 0 :
                            defaults[p.line] ?? (p.isSwitch ? 1 : p.choices.first.map(Double.init) ?? p.minimum)
                        result["value"] = try p.wireValue(value)
                    } else if card.line == 945 && number(row["piid"]) == 4 { result["value"] = 73 }
                    else if card.line == 945 && number(row["piid"]) == 5 { result["value"] = 0 }
                }
                else if number(row["siid"]) == 2 && number(row["piid"]) == 1 { result["value"] = true }
                else if let p = MijiaCatalog.properties.first(where: {
                    $0.model == "cuco.light.sl4" && $0.service == number(row["siid"]) && $0.field == number(row["piid"])
                }) {
                    result["value"] = try p.wireValue(p.choices.first.map(Double.init) ?? p.minimum)
                }
                return result
            }
        }
    }
}

// A test creates one application per case and reuses its environment on relaunch.
enum MijiaFixtureTrace {
    // One process per fixture launch. Only counters, never identifiers or payloads, cross to XCTest.
    @MainActor static var usbAttempts = 0
    @MainActor static var usbOffWrites = 0
    @MainActor static var unknownRefreshes = 0
    @MainActor static var unknownWrites = 0
    @MainActor static var disabledWrites = 0
    @MainActor static var curtainTargetWrites = 0
    @MainActor static var gatewayMotorWrites = 0
    @MainActor static var coldWrites = 0
    @MainActor static var restartReads = 0
    @MainActor static var restartWriteAttempts = 0
    @MainActor static var listBRequests = 0
    @MainActor static var listBSplitReads = 0
    @MainActor static var listBWriteAttempts = 0
    @MainActor static var listBParentWrites: [String] = []
    @MainActor private(set) static var loginReturns = 0
    private static let eventScope = UUID(uuidString: ProcessInfo.processInfo.environment["SMARTHOME_I1_CASE_SCOPE"] ?? "")
    static let scope = eventScope ?? UUID()

    @MainActor static func record(_ event: String) {
        let env = ProcessInfo.processInfo.environment
        guard env["SMARTHOME_I1_FIXTURE"] == "1", let name = env["SMARTHOME_I1_CASE_NAME"],
              name.hasPrefix("test"), name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) })
        else { return }
        if event.hasPrefix("page-login-") { loginReturns += 1 }
        guard let eventScope else { return }
        let time = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        let line = "I1_CONTROL \(name) \(time) \(event) scope=\(eventScope.uuidString.lowercased())"
        NSLog("%@", line)
        guard let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = root.appendingPathComponent("i1-control-events.log")
        if let file = try? FileHandle(forWritingTo: url) {
            defer { try? file.close() }
            do {
                try file.seekToEnd()
                try file.write(contentsOf: Data((line + "\n").utf8))
            } catch { NSLog("I1_CONTROL trace_write_failed") }
        } else {
            try? Data((line + "\n").utf8).write(to: url, options: .atomic)
        }
    }
}

// The file is the app-side evidence. Darwin delivery is an optional hint.
@MainActor enum MijiaCurtainTrace {
    enum Attempt: Int, Equatable {
        case portrait = 1, landscape = 2
        var orientation: String { self == .portrait ? "portrait" : "landscape" }
    }

    static let caseName = "testOwnerCurtainDragAcrossOrientations"
    private static func scoped(_ env: [String:String]) -> UUID? {
        guard env["SMARTHOME_I1_FIXTURE"] == "1", env["SMARTHOME_I1_CURTAIN_DRAG_TRACE"] == "1",
              env["SMARTHOME_I1_MODE"] == "card-945", env["SMARTHOME_I1_CASE_NAME"] == caseName,
              env["SMARTHOME_I1_CURTAIN_ENDPOINT"] == nil else { return nil }
        return UUID(uuidString:env["SMARTHOME_I1_CASE_SCOPE"] ?? "")
    }

    static var enabled: Bool { scoped(ProcessInfo.processInfo.environment) != nil }
    private static var sequence = 0
    private(set) static var lastConsumption: Attempt?
    static var layoutAttempt: Attempt?

    static func consume(attempt: Attempt?, count: Int, target: Int?) {
        guard enabled else { return }
        lastConsumption = attempt
        var fields = ["count":count]
        if let target, (0...100).contains(target) { fields["target"] = target }
        record("consume", attempt:attempt, fields:fields)
    }

    static func record(_ event: String, attempt: Attempt? = nil, fields: [String:Int] = [:],
                       reason: String? = nil, basis: String? = nil) {
        let env = ProcessInfo.processInfo.environment
        guard let scope = scoped(env) else { return }
        sequence += 1
        let scopeText = scope.uuidString.lowercased()
        var row: [String:Any] = ["v":1, "source":"app", "caseName":caseName, "scope":scopeText,
            "orientation":attempt?.orientation ?? "unknown", "attempt":attempt?.rawValue ?? 0,
            "sequence":sequence, "uptimeMs":Int(ProcessInfo.processInfo.systemUptime * 1_000), "event":event]
        for (key, value) in fields { row[key] = value }
        if let reason { row["reason"] = reason }
        if let basis { row["basis"] = basis }
        guard var text = try? JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]),
              let documents = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first else { return }
        text.append(10)
        let file = documents.appendingPathComponent("i1-curtain-drag.jsonl")
        do {
            if FileManager.default.fileExists(atPath:file.path) {
                let handle = try FileHandle(forWritingTo:file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf:text)
            } else {
                try text.write(to:file,options:.atomic)
            }
        } catch {
            NSLog("I1_CURTAIN_DIAG app_write_failed")
            return
        }

        #if targetEnvironment(simulator)
        let relayEvents = ["editing-admitted","editing-blocked","preview-first","editing-ended","commit","consume","ax","cancel"]
        if env["SMARTHOME_I1_CURTAIN_DRAG_RELAY"] == "1", let attempt, relayEvents.contains(event) {
            let name = "i1.fixture.curtain-drag.\(scopeText).\(attempt.orientation).\(attempt.rawValue).\(event)"
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(rawValue:name as CFString),nil,nil,true)
        }
        #endif
    }
}

#if os(iOS)
@MainActor final class MijiaCurtainTouchView: UIView {
    private var observer: MijiaCurtainTouchObserver?

    override func willMove(toWindow newWindow: UIWindow?) {
        if let observer { window?.removeGestureRecognizer(observer) }
        observer = nil
        super.willMove(toWindow:newWindow)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard MijiaCurtainTrace.enabled, let window else { return }
        let observer = MijiaCurtainTouchObserver(target:nil,action:nil)
        observer.cancelsTouchesInView = false
        observer.delaysTouchesBegan = false
        observer.delaysTouchesEnded = false
        window.addGestureRecognizer(observer)
        self.observer = observer
        updateOrientation()
        MijiaCurtainTrace.record("touch-observer-armed",attempt:MijiaCurtainTrace.layoutAttempt)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateOrientation()
    }

    private func updateOrientation() {
        guard observer != nil, let window, !window.bounds.isEmpty else { return }
        MijiaCurtainTrace.layoutAttempt = window.bounds.width > window.bounds.height ? .landscape : .portrait
    }
}

// A simulator-only observer. It never recognizes or prevents a gesture.
@MainActor private final class MijiaCurtainTouchObserver: UIGestureRecognizer {
    private var touch: UITouch?
    private var attempt: MijiaCurtainTrace.Attempt?
    private var moved = false

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, touches.count == 1, let first = touches.first, let window = view as? UIWindow else { return }
        touch = first
        attempt = window.bounds.width > window.bounds.height ? .landscape : .portrait
        MijiaCurtainTrace.layoutAttempt = attempt
        record("touch-began", first)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !moved, let touch, touches.contains(touch) else { return }
        moved = true
        record("touch-moved", touch)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch, touches.contains(touch) { record("touch-ended", touch) }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch, touches.contains(touch) { record("touch-cancelled", touch) }
        state = .failed
    }

    override func reset() {
        touch = nil
        attempt = nil
        moved = false
        super.reset()
    }

    private func record(_ event: String, _ touch: UITouch) {
        guard let window = view as? UIWindow else { return }
        let point = window.convert(touch.location(in:window),to:window.screen.coordinateSpace)
        guard point.x.isFinite, point.y.isFinite, abs(point.x) < 10_000, abs(point.y) < 10_000 else { return }
        MijiaCurtainTrace.record(event,attempt:attempt,
            fields:["x":Int((point.x * 1_000).rounded()),"y":Int((point.y * 1_000).rounded())],
            reason:event == "touch-cancelled" ? "uikit-cancelled" : nil,basis:"uikit-screen")
    }
}
#endif

// The simulator authentication API supplies synthetic data only.
final class MijiaSimulatorStorage: MijiaStorage {
    private let defaults: UserDefaults
    private let failLogout: Bool
    private var failureInjected = false

    init(failLogout: Bool, scope: String) {
        self.failLogout = failLogout
        defaults = UserDefaults(suiteName: "com.example.smarthomepixel.i1batch1.fixture." + scope)!
    }

    func get(_ name: String) throws -> String? { defaults.string(forKey: "field." + name) }
    func put(_ name: String, _ value: String?) throws {
        if failLogout, !failureInjected, name == "active", value == nil, try get(name) != nil {
            failureInjected = true
            throw MijiaFailure.storage
        }
        defaults.set(value, forKey: "field." + name)
        if name.hasSuffix("request-verification"),
           ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_RESTART_PROPERTY"] == "1", !flushForRestart() {
            throw MijiaFailure.storage
        }
    }
    func flushForRestart() -> Bool { defaults.synchronize() }
    func marker() throws -> String? { defaults.string(forKey: "installation") }
    func mark(_ value: String) throws { defaults.set(value, forKey: "installation") }
    func logoutBlock() throws -> String? { defaults.string(forKey: "logout-block") }
    func setLogoutBlock(_ value: String?) throws { defaults.set(value, forKey: "logout-block") }
    func checkReceipt() throws -> String? { defaults.string(forKey: "check-receipt") }
    func setCheckReceipt(_ value: String?) throws { defaults.set(value, forKey: "check-receipt") }
}
#endif
