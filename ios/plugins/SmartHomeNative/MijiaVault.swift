import Foundation

protocol MijiaStorage: AnyObject {
    func get(_ name: String) throws -> String?
    func put(_ name: String, _ value: String?) throws
    func marker() throws -> String?
    func mark(_ value: String) throws
    func removeReadyMarker() throws
    func logoutBlock() throws -> String?
    func setLogoutBlock(_ value: String?) throws
    func checkReceipt() throws -> String?
    func snapshot() throws -> Data?
    func setSnapshot(_ value: Data?) throws
    func setCheckReceipt(_ value: String?) throws
}

extension MijiaStorage {
    func removeReadyMarker() throws { throw MijiaFailure.storage }
    func snapshot() throws -> Data? { try get("snapshot").map { Data($0.utf8) } }
    func setSnapshot(_ value: Data?) throws { try put("snapshot", value.map { String(decoding: $0, as: UTF8.self) }) }
}

final class MijiaVault {
    static let fields = ["ua", "deviceId", "pass_o", "passToken", "userId", "cUserId", "ssecurity", "serviceToken", "expireTime"]
    private static let snapshotLogoutIntent = Data("mijia-logout-pending-v1".utf8)
    private static let credentialLogoutIntent = "logout-intent"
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

    private func readCompleteSlot(_ slot: String) throws -> MijiaSession? {
        var data = MijiaSession()
        for field in Self.fields {
            data[field] = try store.get(slot + field)
        }
        guard Self.fields.allSatisfy({ $0 == "pass_o" || data[$0]?.isEmpty == false }) else { return nil }
        return data
    }

    private func read(_ slot: String) throws -> MijiaSession {
        guard let data = try readCompleteSlot(slot) else { throw MijiaFailure.storage }
        return data
    }

    private func hasFallbackLogoutIntent() throws -> Bool {
        if try store.get(Self.credentialLogoutIntent) != nil { return true }
        return try store.snapshot() == Self.snapshotLogoutIntent
    }

    func load() throws -> MijiaSession? {
        let primary = try store.marker()
        let redundant = try store.logoutBlock()
        if try primary == "clearing" || redundant != nil || hasFallbackLogoutIntent() {
            try resumeCleanup()
            return nil
        }
        if primary == nil {
            // A reinstall may inherit Keychain entries, including an incomplete slot.
            var hasCredentials = false
            for name in ["active"] + keys("a") + keys("b") {
                if try store.get(name) != nil { hasCredentials = true }
            }
            if hasCredentials {
                try resumeCleanup()
                return nil
            }
            try confirmations.clear()
            try mark("ready")
            return nil
        }
        guard primary == "ready" else { throw MijiaFailure.storage }
        guard let slot = try store.get("active") else { return nil }
        guard slot == "a" || slot == "b" else { throw MijiaFailure.storage }
        let other = slot == "a" ? "b" : "a"
        guard let data = try readCompleteSlot(slot) else {
            // A failed read is not evidence of deletion. Never remove or promote a complete alternate slot.
            guard try readCompleteSlot(other) == nil else { throw MijiaFailure.storage }
            try resumeCleanup()
            return nil
        }
        try clear(keys(other))
        return data
    }

    func save(_ data: MijiaSession) throws {
        guard try store.marker() == "ready", try store.logoutBlock() == nil,
              try !hasFallbackLogoutIntent() else { throw MijiaFailure.cleanup }
        let old = try store.get("active")
        guard old == nil || old == "a" || old == "b" else { throw MijiaFailure.storage }
        if let old, try store.get(old + "userId") == data["userId"] {
            confirmations.forget()
        } else {
            try confirmations.clear()
            try clear(["operations", "curtain-directions"])
            try store.setSnapshot(nil)
        }
        let next = old == "a" ? "b" : "a"
        try clear(keys(next))
        for field in Self.fields { try verified(next + field, data[field]) }
        guard try read(next) == data else { throw MijiaFailure.storage }
        try verified("active", next)
        if let old { try clear(keys(old)) }
    }

    func logout() throws {
        var firstFailure: Error?
        var markerWritten = false
        do { try mark("clearing"); markerWritten = true } catch { firstFailure = error }
        do { try verifyLogoutBlock("clearing"); markerWritten = true }
        catch { if firstFailure == nil { firstFailure = error } }

        if !markerWritten {
            do {
                try store.setSnapshot(Self.snapshotLogoutIntent)
                guard try store.snapshot() == Self.snapshotLogoutIntent else { throw MijiaFailure.storage }
            } catch {
                // An overwrite can fail even when removal is permitted.
                // Record intent on the credential service if it accepts writes.
                do { try verified(Self.credentialLogoutIntent, "clearing") }
                catch {
                    // When only deletion works, removing the verified ready marker
                    // makes the existing reinstall guard refuse the old credentials.
                    // Keep the original failure so the UI does not report a completed exit.
                    if (try? store.marker()) == "ready" { try? store.removeReadyMarker() }
                }
            }
        }
        do { try confirmations.clear() }
        catch { if firstFailure == nil { firstFailure = error } }

        var snapshotRemoved = false
        do {
            // Keep a fallback marker until all credential deletions have succeeded.
            if try store.snapshot() != Self.snapshotLogoutIntent {
                try store.setSnapshot(nil)
                snapshotRemoved = true
            }
        } catch { if firstFailure == nil { firstFailure = error } }
        try clear(["active", "operations", "curtain-directions"] + keys("a") + keys("b"))
        if !snapshotRemoved { try store.setSnapshot(nil) }
        if try store.get(Self.credentialLogoutIntent) != nil {
            try verified(Self.credentialLogoutIntent, nil)
        }
        if let firstFailure { throw firstFailure }
        try mark("ready")
        try verifyLogoutBlock(nil)
    }

    func requireActiveAccount(_ account: String) throws {
        guard try store.marker() == "ready", try store.logoutBlock() == nil,
              try !hasFallbackLogoutIntent(),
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

    private func operations() throws -> [MijiaIdentity: MijiaPending] {
        guard let text = try store.get("operations") else { return [:] }
        return try JSONDecoder().decode([MijiaIdentity: MijiaPending].self, from: Data(text.utf8))
    }

    func pending(for key: MijiaIdentity) throws -> MijiaPending? { try operations()[key] }

    func hasPendingSibling(of key: MijiaIdentity) throws -> Bool {
        try operations().keys.contains {
            $0 != key && $0.account == key.account && $0.region == key.region && $0.home == key.home &&
                $0.owner == key.owner && ($0.parent ?? $0.did) == (key.parent ?? key.did)
        }
    }

    func savePending(_ record: MijiaPending?, for key: MijiaIdentity) throws {
        var entries = try operations()
        entries[key] = record
        try saveOperations(entries)
    }

    private func saveOperations(_ entries: [MijiaIdentity: MijiaPending]) throws {
        let data = try JSONEncoder().encode(entries)
        try verified("operations", entries.isEmpty ? nil : String(decoding: data, as: UTF8.self))
    }

    // Preserve unresolved non-curtain safety checks across an upgrade. The old
    // ledger is only a migration source and never participates in admission.
    func migrateChecks(account: String) throws {
        let checks = try confirmations.read()
        var entries = try operations()
        var oldSlots = [String]()
        for (key, check) in checks {
            guard let grant = check.grant else { continue }
            oldSlots.append("pending." + grant.uuidString)
            if key.account == account, entries[key] == nil, let record = try pending(grant),
               !MijiaCommands.isCurtainLine(record.line) {
                entries[key] = record
            }
        }
        if !oldSlots.isEmpty {
            try saveOperations(entries)
            try clear(oldSlots)
        }
        try confirmations.clear()
    }

    func curtainDirection(for key: MijiaIdentity) throws -> Int? { try curtainDirections()[key] }

    func saveCurtainDirection(_ direction: Int, for key: MijiaIdentity) throws {
        var entries = try curtainDirections()
        entries[key] = direction
        try saveCurtainDirections(entries)
    }

    func snapshot(account: String) -> MijiaSnapshot? {
        guard let data = try? store.snapshot(), let snapshot = try? JSONDecoder().decode(MijiaSnapshot.self, from: data)
        else { return nil }
        guard snapshot.account == account else { try? store.setSnapshot(nil); return nil }
        return snapshot
    }

    func saveSnapshot(_ snapshot: MijiaSnapshot) throws {
        try requireActiveAccount(snapshot.account)
        try store.setSnapshot(JSONEncoder().encode(snapshot))
    }

    private func curtainDirections() throws -> [MijiaIdentity: Int] {
        guard let text = try store.get("curtain-directions") else { return [:] }
        return try JSONDecoder().decode([MijiaIdentity: Int].self, from: Data(text.utf8))
    }

    private func saveCurtainDirections(_ entries: [MijiaIdentity: Int]) throws {
        let data = try JSONEncoder().encode(entries)
        try verified("curtain-directions", entries.isEmpty ? nil : String(decoding: data, as: UTF8.self))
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
