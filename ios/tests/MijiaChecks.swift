import Foundation

private struct CheckFailure: Error {
    let name: String
}

private func require(_ condition: Bool, _ name: String) throws {
    guard condition else { throw CheckFailure(name: name) }
}

private final class TestStorage: MijiaStorage {
    var values: [String: String] = [:]
    var installation: String?
    var backup: String?
    var blockedKey: String?
    var locked = false
    var unreadable = ""
    var writes = 0
    var failPrimary = false
    var failBackup = false

    func get(_ name: String) throws -> String? {
        if locked || name == unreadable { throw MijiaFailure.locked }
        return values[name]
    }
    func put(_ name: String, _ value: String?) throws {
        if locked { throw MijiaFailure.locked }
        writes += 1
        if name == blockedKey { throw MijiaFailure.storage }
        values[name] = value
    }
    func marker() throws -> String? {
        if unreadable == "file" { throw MijiaFailure.storage }
        return installation
    }
    func mark(_ value: String) throws {
        if failPrimary { throw MijiaFailure.storage }
        installation = value
    }
    func logoutBlock() throws -> String? {
        if unreadable == "backup" { throw MijiaFailure.signing }
        return backup
    }
    func setLogoutBlock(_ value: String?) throws {
        writes += 1
        if failBackup { throw MijiaFailure.storage }
        backup = value
    }
}

@MainActor
private final class FakeCloud: MijiaAPI {
    struct Read {
        let home: Int
        let cursor: String
        let waiting: CheckedContinuation<Any, Error>
    }
    var houseRows: [JSON] = []
    var failHomes = false
    var devices: [Read] = []
    var tickets: [CheckedContinuation<MijiaTicket, Error>] = []
    var polls: [CheckedContinuation<JSON, Error>] = []
    var exchanges = 0
    var renewals = 0
    var reads = 0
    var nextSession = credentials("100")

    func start() async throws -> MijiaTicket { try await withCheckedThrowingContinuation { tickets.append($0) } }
    func poll(_ url: URL) async throws -> JSON { try await withCheckedThrowingContinuation { polls.append($0) } }
    func exchange(_ reply: JSON, base: MijiaSession) async throws -> MijiaSession {
        exchanges += 1
        return nextSession
    }
    func renew(_ previous: MijiaSession) async throws -> MijiaSession {
        renewals += 1
        return nextSession
    }
    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        reads += 1
        switch api {
        case .homes:
            if failHomes { throw MijiaFailure.disconnected }
            return ["homelist": houseRows]
        case .devices:
            return try await withCheckedThrowingContinuation {
                devices.append(Read(home: payload["home_id"] as? Int ?? -1,
                    cursor: payload["start_did"] as? String ?? "", waiting: $0))
            }
        case .properties: return []
        }
    }
}

private func credentials(_ user: String) -> MijiaSession {
    var data = Dictionary(uniqueKeysWithValues: MijiaVault.fields.map { ($0, "fixture-value") })
    data["userId"] = user
    data["expireTime"] = "4102444800"
    return data
}

private func house(_ id: Int, _ name: String) -> JSON {
    ["id": id, "uid": 100, "name": name, "roomlist": [
        ["id": 7, "name": "示例房间", "dids": ["child-1"]], ["id": 8, "name": "示例空房间"]
    ]]
}

private func ticket(_ id: String) -> MijiaTicket {
    MijiaTicket(qr: URL(string: "https://example.invalid/qr/" + id)!,
        poll: URL(string: "https://example.invalid/poll/" + id)!, base: [:])
}

@MainActor
private func until(_ name: String, _ test: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(2)
    while !test() {
        try require(.now < end, name)
        try await Task.sleep(for: .milliseconds(5))
    }
}

#if !os(iOS)
@main enum CheckMain {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--cleanup-only") {
            try await Check.logoutFaults()
        } else {
            try await Check.run()
        }
    }
}
#endif

enum Check {
    @MainActor static func run() async throws {
        try await inventory()
        try await login()
        try vault()
        try await logoutFaults()
        print("PASS I1 Swift fake cloud and storage")
    }

    private struct LogoutFault {
        var primary = false
        var backup = false
        var deletion = false
        var description: String
    }

    @MainActor static func logoutFaults() async throws {
        let fresh = TestStorage()
        fresh.failBackup = true
        let first = MijiaControl(api: FakeCloud(), vault: MijiaVault(fresh))
        first.attach()
        try require(first.state.page == .login && fresh.installation == "ready" && fresh.writes == 0,
                    "fresh install must not write a logout block or delete credentials")
        for source in ["file", "backup", "active", "corrupt"] {
            let storage = TestStorage()
            let vault = MijiaVault(storage)
            storage.installation = "ready"
            try vault.save(credentials("100"))
            let saved = storage.values, writes = storage.writes
            if source == "corrupt" { storage.installation = "invalid" }
            storage.unreadable = source
            let cloud = FakeCloud()
            let ui = MijiaControl(api: cloud, vault: vault)
            ui.attach()
            if ui.state.page == .cleanup { ui.logout() }
            try require(ui.state.page != .home && cloud.reads == 0 && storage.values == saved &&
                        storage.writes == writes, "unreadable storage must not restore or erase: " + source)
        }
        print("PASS first install and non-destructive recovery")
        let faults = [
            LogoutFault(primary: true, description: "primary marker only"),
            LogoutFault(backup: true, description: "backup marker only"),
            LogoutFault(deletion: true, description: "credential deletion only"),
            LogoutFault(primary: true, deletion: true, description: "primary and deletion"),
            LogoutFault(backup: true, deletion: true, description: "backup and deletion"),
            LogoutFault(primary: true, backup: true, description: "both markers; deletion succeeds"),
            LogoutFault(primary: true, backup: true, deletion: true, description: "all stores unavailable")
        ]
        for fault in faults { try await logoutFault(fault) }
    }

    @MainActor private static func logoutFault(_ fault: LogoutFault) async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        // Existing installs have the ready marker and an active slot, with no backup.
        storage.installation = "ready"
        try vault.save(credentials("100"))
        let cloud = FakeCloud()
        cloud.houseRows = [house(20, "示例家庭")]
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        try await until("legacy session can load") { cloud.devices.count == 1 }
        let oldHome = ui.state.homes[0]
        cloud.devices[0].waiting.resume(returning: ["device_info": [["did": "fixture-current"]]])
        try await until("initial list is visible") { ui.state.inventory?.devices.count == 1 }
        ui.refresh()
        try await until("old request is pending") { cloud.devices.count == 2 }

        storage.failPrimary = fault.primary
        storage.failBackup = fault.backup
        storage.locked = fault.deletion
        ui.logout()
        let previousReads = cloud.reads
        cloud.devices[1].waiting.resume(returning: ["device_info": [["did": "fixture-late"]]])
        ui.refresh()
        ui.select(oldHome)
        ui.scan()
        ui.foreground(true)
        ui.network(available: true, changed: true)
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.page == .cleanup && ui.state.homes.isEmpty && ui.state.selected == nil &&
            ui.state.inventory == nil && cloud.reads == previousReads && cloud.tickets.isEmpty,
            "current process suppresses old account and all late requests")

        let totalFailure = fault.primary && fault.backup && fault.deletion
        if totalFailure {
            // Nothing was persisted. Once storage is readable again, the old state is indistinguishable
            // from an install that did not try to sign out.
            storage.locked = false
        }
        let cold = MijiaControl(api: cloud, vault: vault)
        cold.attach()
        if totalFailure {
            try await until("residual risk: old request after total persistence failure") { cloud.devices.count == 3 }
            cloud.devices[2].waiting.resume(returning: ["device_info": [["did": "fixture-old-account"]]])
            try await until("residual risk: old account visible after cold start") { cold.state.inventory?.devices.count == 1 }
        } else {
            try await Task.sleep(for: .milliseconds(30))
            try require(cold.state.page == (fault.primary && fault.backup ? .login : .cleanup),
                "cold start resumes cleanup or sees no active credentials")
            try require(cloud.reads == previousReads && cold.state.homes.isEmpty && cold.state.inventory == nil,
                "cold start cannot expose old account")
        }
        storage.failPrimary = false
        storage.failBackup = false
        storage.locked = false
        cold.logout()
        try require(cold.state.page == .login && storage.backup == nil && storage.values["active"] == nil,
            "retry clears the gate and credentials")
        cold.scan()
        try await until("login allowed after cleanup") { cloud.tickets.count == 1 }
        cloud.tickets[0].resume(returning: ticket("after-cleanup"))
        try await until("new login code after cleanup") { cold.state.scan == .ready }
        cold.savePhoto { _, check in try check() }
        try await until("new login code saved") { cold.state.scan == .saved }
        cloud.houseRows = []
        cloud.nextSession = credentials("200")
        cold.waitForConfirmation { true }
        try await until("new login polls") { cloud.polls.count == 1 }
        cloud.polls[0].resume(returning: [:])
        try await until("new account logged in") { cold.state.page == .home && cold.state.load == .loaded }
        let session = try vault.load()
        try require(session?["userId"] == "200", "retry accepts new credentials")
        print(totalFailure ? "REPRO I1-18 residual risk: \(fault.description)" : "PASS I1-18: \(fault.description)")
    }

    @MainActor private static func inventory() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let cloud = FakeCloud()
        cloud.houseRows = [house(20, "乙"), house(10, "甲")]
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        try await until("I1-01 first request") { cloud.devices.count == 1 }
        try require(cloud.devices[0].home == 20 && ui.state.selected?.id == "20" &&
            ui.state.selected?.rooms.first?.id == "7", "I1-01 service order and first room")
        let parent: JSON = ["did": "parent-1", "name": "示例设备", "spec_type": "urn:miot-spec-v2:device:light:0000A001:test-a:2"]
        let child: JSON = ["did": "child-1", "parent_id": "parent-1", "name": "示例设备"]
        cloud.devices[0].waiting.resume(returning: ["device_info": [parent], "has_more": true, "max_did": "page2"])
        try await until("I1-19 second page") { cloud.devices.count == 2 }
        try require(cloud.devices[1].cursor == "page2" && ui.state.inventory == nil, "I1-19 no partial publication")
        cloud.devices[1].waiting.resume(returning: ["device_info": [parent, child]])
        try await until("I1-19 loaded") { ui.state.load == .loaded }
        let result = ui.state.inventory!
        try require(result.devices.count == 2 && result.devices[0].specVersion == 2 &&
            result.devices[0].roomID == nil && result.devices[1].roomID == "7" &&
            result.parent(of: result.devices[1])?.id == "parent-1", "I1-19 identity, version, parent and unassigned")

        let b = ui.state.homes[0], a = ui.state.homes[1]
        ui.select(a)
        try require(ui.state.inventory == nil && ui.state.load == .loading, "I1-10 no other home's cache")
        try await until("I1-06 A1 started") { cloud.devices.count == 3 }
        ui.select(b)
        try require(ui.state.inventory?.home.id == "20" && ui.state.load == .loading, "I1-09 own cache only")
        try await until("I1-06 B started") { cloud.devices.count == 4 }
        ui.select(a)
        try await until("I1-06 A2 started") { cloud.devices.count == 5 }
        cloud.devices[4].waiting.resume(returning: ["device_info": [["did": "new-A", "name": "示例设备"]]])
        try await until("I1-06 latest loaded") { ui.state.load == .loaded }
        cloud.devices[2].waiting.resume(returning: ["device_info": [["did": "stale-A", "name": "示例设备"]]])
        cloud.devices[3].waiting.resume(throwing: MijiaFailure.rejected)
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.inventory?.devices.first?.id == "new-A" && ui.state.load == .loaded,
            "I1-06 rejects stale success and stale failure")
        let originalChoice = try vault.house(for: "100")
        let otherChoice = try vault.house(for: "200")
        try require(originalChoice == "10" && otherChoice == nil, "I1-02 account scoped choice")

        ui.refresh()
        try await until("I1-09 page one") { cloud.devices.count == 6 }
        cloud.devices[5].waiting.resume(returning: ["device_info": [], "has_more": true, "max_did": "page2"])
        try await until("I1-09 page two") { cloud.devices.count == 7 }
        cloud.devices[6].waiting.resume(throwing: MijiaFailure.disconnected)
        try await until("I1-09 failure") { ui.state.load == .failed }
        try require(ui.state.inventory?.devices.first?.id == "new-A", "I1-09 keeps complete cache")
        ui.detach()
        let reopened = MijiaControl(api: cloud, vault: vault)
        reopened.attach()
        try await until("I1-02 restart") { cloud.devices.count == 8 }
        try require(cloud.devices[7].home == 10, "I1-02 restored saved selection")
        cloud.devices[7].waiting.resume(returning: ["device_info": []])
        try await until("I1-02 loaded") { reopened.state.load == .loaded }
        cloud.houseRows = [house(20, "乙")]
        reopened.refresh()
        try await until("I1-03 fallback") { cloud.devices.count == 9 }
        try require(reopened.state.selected?.id == "20" && reopened.state.inventory == nil,
            "I1-03 removed home falls back without old devices")
        cloud.devices[8].waiting.resume(returning: ["device_info": [["did": "bad", "home_id": 10]]])
        try await until("I1-19 wrong home rejected") { reopened.state.load == .failed }
        cloud.failHomes = true
        reopened.refresh()
        try await until("I1-04 request failure") { reopened.state.load == .failed }
        try require(tryChoice(vault) == "20", "I1-04 failure preserves selection")
        cloud.failHomes = false
        cloud.houseRows = []
        reopened.refresh()
        try await until("I1-04 empty success") { reopened.state.load == .loaded }
        try require(reopened.state.selected == nil && tryChoice(vault) == nil, "I1-04 empty clears selection")
        print("PASS I1-01/02/03/04/06/09/10/19 selected offline assertions")
    }

    @MainActor private static func login() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        let cloud = FakeCloud()
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        ui.scan()
        try await until("I1-17 fetch old") { cloud.tickets.count == 1 }
        ui.scan()
        try await until("I1-17 fetch new") { cloud.tickets.count == 2 }
        cloud.tickets[1].resume(returning: ticket("new"))
        try await until("I1-17 new ready") { ui.state.scan == .ready }
        cloud.tickets[0].resume(returning: ticket("old"))
        ui.savePhoto { _, check in try check(); throw MijiaFailure.denied }
        try await until("I1-17 denied") { ui.state.scan == .denied }
        try require(ui.state.qr == ticket("new").qr && cloud.polls.isEmpty, "I1-17 denied stops before polling")
        ui.photoPermissionChanged()
        ui.savePhoto { _, check in try check() }
        try await until("I1-16 saved") { ui.state.scan == .saved }
        ui.waitForConfirmation { true }
        try await until("I1-17 poll old") { cloud.polls.count == 1 }
        ui.scan()
        try await until("I1-17 renew code") { cloud.tickets.count == 3 }
        cloud.tickets[2].resume(returning: ticket("latest"))
        try await until("I1-17 next code ready") { ui.state.scan == .ready }
        ui.savePhoto { _, check in try check() }
        try await until("I1-17 next saved") { ui.state.scan == .saved }
        ui.waitForConfirmation { true }
        try await until("I1-17 poll new") { cloud.polls.count == 2 }
        cloud.polls[0].resume(returning: [:])
        try await Task.sleep(for: .milliseconds(30))
        try require(cloud.exchanges == 0 && storage.values["active"] == nil, "I1-17 stale poll cannot exchange or save")
        cloud.polls[1].resume(returning: [:])
        try await until("I1-16 login") { ui.state.page == .home && ui.state.load == .loaded }
        try require(cloud.exchanges == 1 && storage.values["active"] != nil, "I1-16 one exchange and save")
        ui.logout(expired: true)
        ui.scan()
        try await until("I1-17 expired direct scan") { cloud.tickets.count == 4 }
        ui.back()
        cloud.tickets[3].resume(returning: ticket("cancelled"))
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.page == .expired && ui.state.qr == nil, "I1-17 returns to expired home")
        ui.logout()
        let reopened = MijiaControl(api: cloud, vault: vault)
        reopened.attach()
        try require(reopened.state.page == .login && storage.values["active"] == nil, "I1-16 logout persisted")
        print("PASS I1-16/17 selected offline assertions")
    }

    private static func vault() throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        let old = credentials("100"), updated = credentials("200")
        try vault.logout()
        try vault.save(old)
        storage.blockedKey = "bpassToken"
        do { try vault.save(updated); throw CheckFailure(name: "I1-18 missing write failure") }
        catch MijiaFailure.storage {}
        storage.blockedKey = nil
        let restored = try vault.load()
        try require(restored == old, "I1-18 partial write preserves previous complete slot")
        storage.locked = true
        do { _ = try vault.load(); throw CheckFailure(name: "I1-18 missing lock failure") }
        catch MijiaFailure.locked {}
        storage.locked = false
        storage.blockedKey = "apassToken"
        do { try vault.logout(); throw CheckFailure(name: "I1-18 missing cleanup failure") }
        catch MijiaFailure.storage {}
        do { _ = try vault.load(); throw CheckFailure(name: "I1-18 blocked marker restored") }
        catch MijiaFailure.cleanup {}
        storage.blockedKey = nil
        try vault.logout()
        try vault.save(old)
        storage.installation = nil
        let reinstalled = try vault.load()
        try require(reinstalled == nil && storage.values.isEmpty, "I1-18 reinstall clears both slots")
        print("PASS I1-18 selected offline assertions")
    }

    private static func tryChoice(_ vault: MijiaVault) -> String? { (try? vault.house(for: "100")) ?? nil }
}
