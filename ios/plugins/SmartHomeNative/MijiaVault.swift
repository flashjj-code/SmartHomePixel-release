import Foundation

protocol MijiaStorage: AnyObject {
    func get(_ name: String) throws -> String?
    func put(_ name: String, _ value: String?) throws
    func marker() throws -> String?
    func mark(_ value: String) throws
    func logoutBlock() throws -> String?
    func setLogoutBlock(_ value: String?) throws
    func checkReceipt() throws -> String?
    func setCheckReceipt(_ value: String?) throws
}

final class MijiaVault {
    static let fields = ["ua", "deviceId", "pass_o", "passToken", "userId", "cUserId", "ssecurity", "serviceToken", "expireTime"]
    private let store: MijiaStorage
    let confirmations: MijiaConfirmationStore
    init(_ store: MijiaStorage) {
        self.store = store
        confirmations = MijiaConfirmationStore(store)
    }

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
        let primary = try store.marker()
        let redundant = try store.logoutBlock()
        if primary == "clearing" || redundant != nil {
            try resumeCleanup()
            return nil
        }
        if primary == nil {
            // A reinstall may inherit Keychain entries, including an incomplete slot.
            for name in ["active"] + keys("a") + keys("b") {
                if try store.get(name) != nil {
                    try resumeCleanup()
                    return nil
                }
            }
            try confirmations.clear()
            try mark("ready")
            return nil
        }
        guard primary == "ready" else { throw MijiaFailure.storage }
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
        if let old, try store.get(old + "userId") == data["userId"] {
            confirmations.forget()
        } else {
            try confirmations.clear()
        }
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
        do { try confirmations.clear() }
        catch { if markerFailure == nil { markerFailure = error } }
        try clear(["active"] + keys("a") + keys("b"))
        if let markerFailure { throw markerFailure }
        try mark("ready")
        try verifyLogoutBlock(nil)
    }

    func requireActiveAccount(_ account: String) throws {
        guard try store.marker() == "ready", try store.logoutBlock() == nil,
              let slot = try store.get("active"), slot == "a" || slot == "b",
              try store.get(slot + "userId") == account else { throw MijiaFailure.identity }
    }

    // Do not invoke load() here: a send check must never perform login recovery.
    func isCurrentSession(_ session: MijiaSession) throws -> Bool {
        guard let account = session["userId"] else { return false }
        try requireActiveAccount(account)
        guard let slot = try store.get("active"), slot == "a" || slot == "b" else { return false }
        return try read(slot) == session
    }

    // Slot name is a random per-confirmation identifier. No reusable request or credentials.
    func pending(_ grant: UUID) throws -> MijiaPending? {
        guard let text = try store.get("pending." + grant.uuidString) else { return nil }
        return try JSONDecoder().decode(MijiaPending.self, from: Data(text.utf8))
    }

    func savePending(_ record: MijiaPending?, for grant: UUID) throws {
        let text = try record.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try verified("pending." + grant.uuidString, text)
    }

    // Only the ID is retained, in the same non-synchronizing Keychain service.
    func house(for account: String) throws -> String? { try store.get("home.cn." + account) }
    func remember(_ home: String?, for account: String) throws { try verified("home.cn." + account, home) }
}
