import Foundation

protocol MijiaStorage: AnyObject {
    func get(_ name: String) throws -> String?
    func put(_ name: String, _ value: String?) throws
    func marker() throws -> String?
    func mark(_ value: String) throws
    func logoutBlock() throws -> String?
    func setLogoutBlock(_ value: String?) throws
}

final class MijiaVault {
    static let fields = ["ua", "deviceId", "pass_o", "passToken", "userId", "cUserId", "ssecurity", "serviceToken", "expireTime"]
    private let store: MijiaStorage
    init(_ store: MijiaStorage) { self.store = store }

    private func verified(_ name: String, _ value: String?) throws {
        try store.put(name, value)
        guard try store.get(name) == value else { throw MijiaFailure.storage }
    }

    private func mark(_ state: String) throws {
        try store.mark(state)
        guard try store.marker() == state else { throw MijiaFailure.storage }
    }

    private func verifyLogoutBlock(_ value: String?) throws {
        try store.setLogoutBlock(value)
        guard try store.logoutBlock() == value else { throw MijiaFailure.storage }
    }

    private func resumeCleanup() throws {
        do { try logout() }
        catch { throw MijiaFailure.cleanup }
    }

    private func clear(_ names: [String]) throws {
        var firstFailure: Error?
        for name in names {
            do { try verified(name, nil) }
            catch { if firstFailure == nil { firstFailure = error } }
        }
        if let firstFailure { throw firstFailure }
    }

    private func keys(_ slot: String) -> [String] { Self.fields.map { slot + $0 } }

    private func read(_ slot: String) throws -> MijiaSession {
        var data = MijiaSession()
        for field in Self.fields {
            data[field] = try store.get(slot + field)
            if field != "pass_o", data[field]?.isEmpty != false { throw MijiaFailure.storage }
        }
        return data
    }

    func load() throws -> MijiaSession? {
        let primary = Result { try store.marker() }
        let redundant = Result { try store.logoutBlock() }
        let blocked = (try? primary.get()) == "clearing" || (try? redundant.get()) != nil
        if blocked {
            try resumeCleanup()
            return nil
        }
        // Do not open the active slot unless both stores can be checked.
        _ = try redundant.get()
        if try primary.get() != "ready" {
            try resumeCleanup()
            return nil
        }
        guard let slot = try store.get("active") else { return nil }
        guard slot == "a" || slot == "b" else { throw MijiaFailure.storage }
        let data = try read(slot)
        try clear(keys(slot == "a" ? "b" : "a"))
        return data
    }

    func save(_ data: MijiaSession) throws {
        guard try store.marker() == "ready", try store.logoutBlock() == nil else { throw MijiaFailure.cleanup }
        let old = try store.get("active")
        guard old == nil || old == "a" || old == "b" else { throw MijiaFailure.storage }
        let next = old == "a" ? "b" : "a"
        try clear(keys(next))
        for field in Self.fields { try verified(next + field, data[field]) }
        guard try read(next) == data else { throw MijiaFailure.storage }
        try verified("active", next)
        if let old { try clear(keys(old)) }
    }

    func logout() throws {
        var markerFailure: Error?
        do { try mark("clearing") } catch { markerFailure = error }
        do { try verifyLogoutBlock("clearing") }
        catch { if markerFailure == nil { markerFailure = error } }
        try clear(["active"] + keys("a") + keys("b"))
        if let markerFailure { throw markerFailure }
        try mark("ready")
        try verifyLogoutBlock(nil)
    }

    // Only the ID is retained, in the same non-synchronizing Keychain service.
    func house(for account: String) throws -> String? { try store.get("home.cn." + account) }
    func remember(_ home: String?, for account: String) throws { try verified("home.cn." + account, home) }
}
