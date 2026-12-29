#if targetEnvironment(simulator)
import Foundation

@MainActor
final class MijiaSimulator: MijiaSyntheticTransport {
    private var written = [String: Any]()
    private func address(_ row: JSON) throws -> String {
        guard let service = number(row["siid"]), let field = number(row["piid"]) else { throw MijiaFailure.invalid }
        return try identifier(row["did"]) + "/\(service)/\(field)"
    }
    func submit(_ delivery: MijiaDelivery, session: MijiaSession) async throws -> JSON {
        guard enabled else { throw MijiaFailure.disconnected }
        let checkingUSB = mode == "card-168"
        if checkingUSB { MijiaFixtureTrace.usbAttempts += 1 }
        defer {
            if checkingUSB && (MijiaFixtureTrace.usbAttempts != 1 || MijiaFixtureTrace.usbOffWrites != 1) {
                MijiaFixtureTrace.record("unexpected-handoff")
            }
        }
        // Exercise the device permission boundary; this class never posts to a network.
        if splitProfile != nil || mode == "diffuser-blocked" {
            // Neither negative scenario includes an intentional submission. Make
            // any handoff observable even if final consumption would reject it.
            MijiaFixtureTrace.record("unexpected-handoff")
        }
        let body = try delivery.consume(session)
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
            MijiaFixtureTrace.record("child-" + gateway.hub + "-" + gateway.kind)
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
        guard let key = ["split-panel":394, "split-triple":973, "split-double":655, "split-neutral":671][mode]
        else { return nil }
        return MijiaCatalog.properties.first { $0.line == key }
    }
    private var card: (MijiaProperty,String)? {
        if diffuser, let p = MijiaCatalog.properties.first(where:{ $0.line == 809 }) {
            return (p,"示例香薰机")
        }
        let labels = [1314:"示例灯",168:"示例插座",394:"示例墙壁开关",1161:"示例空调",
                      1360:"示例净化器",1285:"示例音箱",1232:"示例电视",945:"示例窗帘",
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

    init(enabled: Bool, mode: String) {
        self.enabled = enabled
        self.mode = mode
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
                return ["device_info":[attached,missing,zero,gatewayChild,example(root,"示例主开关"),hub]]
            }
            if let gateway, let (p,name) = card {
                let hub: JSON = ["did":"fixture-hub","name":"示例网关","model":gateway.model,"isOnline":true]
                let child: JSON = ["did":mode,"parent_id":"fixture-hub","name":name,"model":p.model,
                                   "spec_type":p.specs.last!,"isOnline":true]
                return ["device_info":[hub,child]]
            }
            if let (p,name) = card {
                return ["device_info":[["did":mode,"home_id":"40","room_id":"401","isOnline":true,
                    "model":p.model,"spec_type":p.specs.last!,"name":name]]]
            }
            let home = payload["home_id"] as? Int ?? 0
            let did = home == 20 ? "1001" : "2001"
            return ["device_info": [["did": did, "name": "示例台灯", "home_id": String(home),
                "isOnline": home != 30, "model": "cuco.light.sl4", "spec_type": "urn:miot-spec-v2:device:light:0000A001:cuco-sl4:1"]]]
        case .properties:
            let rows = payload["params"] as? [JSON] ?? []
            return try rows.map { row -> JSON in
                var result = row
                result["code"] = 0
                let key = try address(row)
                if let value = written[key] { result["value"] = value }
                else if let (card,_) = card {
                    let spec = card.specs.last!
                    let candidates = MijiaCatalog.fields(model:card.model,spec:spec) +
                        MijiaCatalog.additional(model:card.model,spec:spec)
                    if let p = candidates.first(where:{ !$0.isAction && $0.readable &&
                        $0.service == number(row["siid"]) && $0.field == number(row["piid"]) }) {
                        if diffuser && p.line == 809 && mode == "diffuser-disable" { return result }
                        let defaults:[Int:Double] = [809:mode == "diffuser-enable" ? 1:0,
                            815:mode == "diffuser-disable" ? 1:0,1152:45,1163:24,1285:30,1235:18,1315:70,1383:2820,
                            1305:MijiaPeriod(start:1320,end:420)!.packed]
                        let value = defaults[p.line] ?? (p.isSwitch ? 1 : p.choices.first.map(Double.init) ?? p.minimum)
                        result["value"] = try p.wireValue(value)
                    } else if card.line == 945 && number(row["piid"]) == 4 { result["value"] = 73 }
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
    @MainActor private(set) static var loginReturns = 0
    static let scope = UUID(uuidString: ProcessInfo.processInfo.environment["SMARTHOME_I1_CASE_SCOPE"] ?? "") ?? UUID()

    @MainActor static func record(_ event: String) {
        let env = ProcessInfo.processInfo.environment
        guard env["SMARTHOME_I1_FIXTURE"] == "1", let name = env["SMARTHOME_I1_CASE_NAME"],
              name.hasPrefix("test"), name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) })
        else { return }
        if event.hasPrefix("page-login-") { loginReturns += 1 }
        let time = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        let line = "I1_CONTROL \(name) \(time) \(event)"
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
    }
    func marker() throws -> String? { defaults.string(forKey: "installation") }
    func mark(_ value: String) throws { defaults.set(value, forKey: "installation") }
    func logoutBlock() throws -> String? { defaults.string(forKey: "logout-block") }
    func setLogoutBlock(_ value: String?) throws { defaults.set(value, forKey: "logout-block") }
    func checkReceipt() throws -> String? { defaults.string(forKey: "check-receipt") }
    func setCheckReceipt(_ value: String?) throws { defaults.set(value, forKey: "check-receipt") }
}
#endif
