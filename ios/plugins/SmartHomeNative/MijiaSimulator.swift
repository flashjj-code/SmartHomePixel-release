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
        let body = try delivery.consumeSynthetic(session)
        guard var row = (body["params"] as? [JSON])?.first else { throw MijiaFailure.invalid }
        written[try address(row)] = row.removeValue(forKey: "value")
        row["code"] = 0
        return ["code":0, "result":[row]]
    }
    let enabled: Bool
    let mode: String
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
            if mode == "review-device" {
                let rooms: [JSON] = [["id": "401", "name": "示例客厅", "dids": ["2001"]],
                                     ["id": "402", "name": "示例书房"]]
                return ["homelist": [["id": "40", "uid": "100", "name": "示例屋", "roomlist": rooms]]]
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
                else if number(row["siid"]) == 2 && number(row["piid"]) == 1 { result["value"] = true }
                else if let p = MijiaCatalog.properties.first(where: {
                    $0.model == "cuco.light.sl4" && $0.service == number(row["siid"]) && $0.field == number(row["piid"])
                }) {
                    result["value"] = try p.wireValue(p.values?.first.map(Double.init) ?? p.minimum)
                }
                return result
            }
        }
    }
}

// A test creates one application per case and reuses its environment on relaunch.
enum MijiaFixtureTrace {
    static let scope = UUID(uuidString: ProcessInfo.processInfo.environment["SMARTHOME_I1_CASE_SCOPE"] ?? "") ?? UUID()

    @MainActor static func record(_ event: String) {
        let env = ProcessInfo.processInfo.environment
        guard env["SMARTHOME_I1_FIXTURE"] == "1", let name = env["SMARTHOME_I1_CASE_NAME"],
              name.hasPrefix("test"), name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) })
        else { return }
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
