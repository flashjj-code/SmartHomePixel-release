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
    private static let rejectedSessionKey = "session-rejected"
    private static let rejectedSessionMarker = "reauthentication-required"
    private static let rejectedSessionSnapshot = Data("mijia-session-rejected-v1".utf8)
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

    private func credentialKeys(_ slot: String) -> [String] { Self.fields.map { slot + $0 } }
    private func authorizationKeys(_ slot: String) -> [String] {
        [slot + "authorization-format", slot + "authorization-id", pendingKey(slot)]
    }

    private func keys(_ slot: String) -> [String] { credentialKeys(slot) + authorizationKeys(slot) }

    // A slot with no metadata predates the gate. A versioned slot must have its
    // revocable authorization record, even when all credential bytes are intact.
    private func authorizationID(in slot: String) throws -> UUID? {
        let format = try store.get(slot + "authorization-format")
        let record = try store.get(slot + "authorization-id")
        if format == nil && record == nil { return nil }
        guard format == "1" else { throw MijiaFailure.storage }
        guard let record, let id = UUID(uuidString: record) else { throw MijiaFailure.auth }
        return id
    }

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

    private func hasRejectedSession(_ marker: String?) throws -> Bool {
        if marker == Self.rejectedSessionMarker { return true }
        if try store.get(Self.rejectedSessionKey) != nil { return true }
        return try store.snapshot() == Self.rejectedSessionSnapshot
    }

    struct RejectionCandidate: Equatable {
        fileprivate let slot: String
        fileprivate let credentials: MijiaSession
        fileprivate let authorizationID: UUID?
    }

    func rejectionCandidate(for session: MijiaSession) throws -> RejectionCandidate? {
        guard let account = session["userId"] else { return nil }
        try requireActiveAccount(account)
        guard let slot = try store.get("active"), slot == "a" || slot == "b",
              try read(slot) == session else { return nil }
        return RejectionCandidate(slot: slot, credentials: session, authorizationID: try authorizationID(in: slot))
    }

    // Match both the pointer and every credential field before a mutation. An
    // account can have authenticated again since the refused request was sent.
    private func stillActive(_ candidate: RejectionCandidate) throws -> Bool {
        guard try store.get("active") == candidate.slot else { return false }
        guard try readCompleteSlot(candidate.slot) == candidate.credentials else { return false }
        do { return try authorizationID(in: candidate.slot) == candidate.authorizationID }
        catch MijiaFailure.auth { return false } // That generation is already revoked.
    }

    enum RequestVerification: String, Codable {
        case inFlight, unknown, rejected, verified
    }

    private func pendingKey(_ slot: String) -> String { slot + "request-verification" }

    private func pendingRequests(_ slot: String) throws -> [UUID: RequestVerification] {
        guard let value = try store.get(pendingKey(slot)) else { return [:] }
        guard let result = try? JSONDecoder().decode([UUID: RequestVerification].self, from: Data(value.utf8)) else {
            throw MijiaFailure.storage
        }
        return result
    }

    private func storeRequests(_ requests: [UUID: RequestVerification], _ slot: String) throws {
        let value = requests.isEmpty ? nil : String(decoding: try JSONEncoder().encode(requests), as: UTF8.self)
        try verified(pendingKey(slot), value)
    }

    func beginRequest(_ candidate: RejectionCandidate, renewing: Bool = false) throws -> UUID {
        guard try stillActive(candidate) else { throw MijiaFailure.identity }
        var requests = try pendingRequests(candidate.slot)
        guard renewing || !requests.values.contains(.rejected) else { throw MijiaFailure.auth }
        let id = UUID()
        requests[id] = .inFlight
        do { try storeRequests(requests, candidate.slot) }
        catch {
            // The request is definitely unsent. Only remove this attempt if
            // storage is readable again and still belongs to this generation.
            try? finishRequest(candidate, id, .verified)
            throw error
        }
        return id
    }

    func verifyRequest(_ candidate: RejectionCandidate, _ id: UUID) throws {
        guard try stillActive(candidate) else { throw MijiaFailure.identity }
        let requests = try pendingRequests(candidate.slot)
        guard requests[id] == .inFlight else { throw MijiaFailure.storage }
        try storeRequests(requests, candidate.slot)
    }

    #if targetEnvironment(simulator)
    func fixtureRequestsSettled(_ candidate: RejectionCandidate) throws -> Bool {
        guard try stillActive(candidate) else { return false }
        return try pendingRequests(candidate.slot).isEmpty
    }
    #endif

    func unresolvedRequests(_ candidate: RejectionCandidate) throws -> Set<UUID> {
        guard try stillActive(candidate) else { throw MijiaFailure.identity }
        return Set(try pendingRequests(candidate.slot).filter { $0.value == .unknown }.keys)
    }

    // The complete inventory proves authorization afresh. It can close only
    // uncertainty that predates this inventory, never in-flight or refused requests.
    func finishRequest(_ candidate: RejectionCandidate, _ id: UUID, _ verification: RequestVerification,
                       verifiedByInventory: Set<UUID> = []) throws {
        _ = try updateRequest(candidate, id, verification, verifiedByInventory: verifiedByInventory)
    }

    func refuseRequest(_ candidate: RejectionCandidate, _ id: UUID) throws -> Bool {
        try updateRequest(candidate, id, .rejected, verifiedByInventory: [])
    }

    private func updateRequest(_ candidate: RejectionCandidate, _ id: UUID, _ verification: RequestVerification,
                               verifiedByInventory: Set<UUID>) throws -> Bool {
        guard try stillActive(candidate) else { return false }
        var requests = try pendingRequests(candidate.slot)
        guard requests[id] == .inFlight else { return true }
        for prior in verifiedByInventory where requests[prior] == .unknown { requests[prior] = nil }
        if verification == .unknown || verification == .rejected {
            // Only the newest unresolved observation of each kind is needed.
            // Retain its new ID so a concurrent inventory cannot clear it.
            requests = requests.filter { $0.value != verification }
        }
        requests[id] = verification == .verified ? nil : verification
        try storeRequests(requests, candidate.slot)
        return true
    }

    func recordRejectedSession(_ rejected: RejectionCandidate) throws {
        guard try stillActive(rejected) else { return }
        do { try verified(Self.rejectedSessionKey, Self.rejectedSessionMarker); return } catch {}
        guard try stillActive(rejected) else { return }
        do { try mark(Self.rejectedSessionMarker); return } catch {}
        guard try stillActive(rejected) else { return }
        do {
            try store.setSnapshot(Self.rejectedSessionSnapshot)
            guard try store.snapshot() == Self.rejectedSessionSnapshot else { throw MijiaFailure.storage }
            return
        } catch {}
        // Revoke only the pointer, leaving the dormant snapshot and slots intact.
        guard try stillActive(rejected) else { return }
        do { try verified("active", nil) }
        catch {
            guard try stillActive(rejected) else { return }
            // Legacy slots have no independent record to revoke.
            guard rejected.authorizationID != nil else { throw error }
            try verified(rejected.slot + "authorization-id", nil)
        }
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
        if try hasRejectedSession(primary) { throw MijiaFailure.auth }
        guard primary == "ready" else { throw MijiaFailure.storage }
        guard let slot = try store.get("active") else { return nil }
        guard slot == "a" || slot == "b" else { throw MijiaFailure.storage }
        _ = try authorizationID(in: slot)
        guard try pendingRequests(slot).isEmpty else { throw MijiaFailure.auth }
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
        try save(data, newlyAuthenticated: false)
    }

    func saveRenewed(_ data: MijiaSession, replacing candidate: RejectionCandidate, request: UUID) throws {
        guard try stillActive(candidate),
              try pendingRequests(candidate.slot)[request] == .inFlight,
              candidate.credentials["userId"] == data["userId"] else { throw MijiaFailure.identity }
        try save(data, newlyAuthenticated: false, awaitingInventory: request)
    }

    func saveAuthenticated(_ data: MijiaSession) throws {
        try save(data, newlyAuthenticated: true)
    }

    private func save(_ data: MijiaSession, newlyAuthenticated: Bool, awaitingInventory: UUID? = nil) throws {
        let marker = try store.marker()
        guard marker == "ready" || (newlyAuthenticated && marker == Self.rejectedSessionMarker),
              try store.logoutBlock() == nil, try !hasFallbackLogoutIntent() else { throw MijiaFailure.cleanup }
        let rejected = try hasRejectedSession(marker)
        if rejected && !newlyAuthenticated { throw MijiaFailure.auth }
        let old = try store.get("active")
        guard old == nil || old == "a" || old == "b" else { throw MijiaFailure.storage }
        if !newlyAuthenticated, let old { _ = try authorizationID(in: old) }
        let sameAccount = try old.flatMap { try store.get($0 + "userId") } == data["userId"] && old != nil
        let next = old == "a" ? "b" : "a"
        let generation = UUID()
        try clear(keys(next))
        for field in Self.fields { try verified(next + field, data[field]) }
        try verified(next + "authorization-id", generation.uuidString)
        try verified(next + "authorization-format", "1")
        guard try read(next) == data, try authorizationID(in: next) == generation else {
            throw MijiaFailure.storage
        }
        if let awaitingInventory {
            try storeRequests([awaitingInventory: .unknown], next)
        }
        try verified("active", next)
        if let old { try clear(keys(old)) }

        // Historical operation and direction ledgers are keyed by account and
        // device identity. They do not authorize or replay a send.
        if sameAccount {
            confirmations.forget()
        } else {
            try confirmations.clear()
            let snapshot = try store.snapshot()
            let dormantAccount = snapshot.flatMap { try? JSONDecoder().decode(MijiaSnapshot.self, from: $0) }?.account
            let retainDormantSnapshot = newlyAuthenticated && old == nil &&
                dormantAccount != nil && dormantAccount == data["userId"]
            if snapshot != Self.rejectedSessionSnapshot && !retainDormantSnapshot {
                try store.setSnapshot(nil)
            }
        }
        if rejected {
            if try store.snapshot() == Self.rejectedSessionSnapshot {
                try store.setSnapshot(nil)
                guard try store.snapshot() == nil else { throw MijiaFailure.storage }
            }
            if try store.get(Self.rejectedSessionKey) != nil { try verified(Self.rejectedSessionKey, nil) }
            if marker == Self.rejectedSessionMarker { try mark("ready") }
        }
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
            let snapshot = try store.snapshot()
            if snapshot != Self.snapshotLogoutIntent && snapshot != Self.rejectedSessionSnapshot {
                try store.setSnapshot(nil)
                snapshotRemoved = true
            }
        } catch { if firstFailure == nil { firstFailure = error } }
        try clear(["active", "operations", "curtain-directions"] + credentialKeys("a") + credentialKeys("b"))
        // Never turn an active, versioned slot back into a legacy slot on partial logout.
        try clear(authorizationKeys("a") + authorizationKeys("b"))
        if !snapshotRemoved { try store.setSnapshot(nil) }
        if try store.get(Self.credentialLogoutIntent) != nil {
            try verified(Self.credentialLogoutIntent, nil)
        }
        if try store.get(Self.rejectedSessionKey) != nil { try verified(Self.rejectedSessionKey, nil) }
        if let firstFailure { throw firstFailure }
        try mark("ready")
        try verifyLogoutBlock(nil)
    }

    func requireActiveAccount(_ account: String) throws {
        guard try store.marker() == "ready", try store.logoutBlock() == nil,
              try !hasFallbackLogoutIntent(), try !hasRejectedSession("ready"),
              let slot = try store.get("active"), slot == "a" || slot == "b",
              try store.get(slot + "userId") == account else { throw MijiaFailure.identity }
        _ = try authorizationID(in: slot)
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

    func saveVerifiedEmptyInventory(_ snapshot: MijiaSnapshot) throws {
        try saveSnapshot(snapshot)
        guard let encoded = try store.snapshot(),
              try JSONDecoder().decode(MijiaSnapshot.self, from: encoded) == snapshot else {
            throw MijiaFailure.storage
        }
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
