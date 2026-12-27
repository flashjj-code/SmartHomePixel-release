#if targetEnvironment(simulator)
import Foundation

@MainActor
final class MijiaSimulator: MijiaAPI {
    let enabled: Bool
    let mode: String
    private var startCount = 0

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

    func renew(_ previous: MijiaSession) async throws -> MijiaSession { previous }

    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        guard enabled else { throw MijiaFailure.disconnected }
        switch api {
        case .homes:
            if mode == "empty" { return ["homelist": [JSON]()] }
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
            let home = payload["home_id"] as? Int ?? 0
            let did = home == 20 ? "1001" : "2001"
            return ["device_info": [["did": did, "name": "示例台灯", "home_id": String(home),
                "isOnline": true, "model": "cuco.light.sl4", "spec_type": "urn:miot-spec-v2:device:light:0000A001:cuco-sl4:1"]]]
        case .properties:
            let rows = payload["params"] as? [JSON] ?? []
            return rows.map { row -> JSON in
                ["did": row["did"] ?? "", "siid": 2, "piid": 1, "code": 0, "value": true]
            }
        }
    }
}

// The simulator authentication API supplies synthetic data only.
final class MijiaSimulatorStorage: MijiaStorage {
    private let defaults = UserDefaults(suiteName: "com.example.smarthomepixel.i1batch1.fixture")!
    private let failLogout: Bool
    private var failureInjected = false

    init(failLogout: Bool) { self.failLogout = failLogout }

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
}
#endif
