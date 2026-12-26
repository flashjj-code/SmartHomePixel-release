import Foundation
#if os(iOS)
import Security
#endif

protocol Storage: AnyObject {
    func get(_ name: String) throws -> String?
    func put(_ name: String, _ value: String?) throws
    func marker() throws -> String?
    func mark(_ value: String) throws
}

final class Vault {
    static let fields = ["ua","deviceId","pass_o","passToken","userId","cUserId","ssecurity","serviceToken","expireTime"]
    let store: Storage
    init(_ store: Storage) { self.store = store }

    private func verified(_ key: String, _ value: String?) throws {
        try store.put(key, value)
        guard try store.get(key) == value else { throw Failure.storage }
    }

    private func mark(_ state: String) throws {
        try store.mark(state)
        guard try store.marker() == state else { throw Failure.storage }
    }

    private func clear(_ slot: String) throws {
        var failure: Error?
        for field in Self.fields {
            do { try verified(slot + field, nil) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    enum CoverEvent: Int { case background = 1, lock = 2 }
    private var pending = 0
    private var observing = false

    func observe(_ event: CoverEvent, covered: Bool) {
        guard observing, covered else { return }
        pending |= event.rawValue
        try? persistChecks()
    }

    func persistChecks() throws {
        guard observing, pending != 0 else { return }
        try mark("trial" + String(pending))
    }

    var hint: String {
        switch pending {
        case 1: return "请锁屏再解锁，然后划掉重开"
        case 2: return "请切到后台，然后划掉重开"
        case 3: return "请划掉重开"
        default: return "锁屏再解锁一次，然后划掉重开"
        }
    }

    func reset(final: String = "new", blocking: String = "blocked") throws {
        observing = false
        pending = 0
        var failure: Error?
        do { try mark(blocking) } catch { failure = error }
        for key in ["active", "trial"] {
            do { try verified(key, nil) } catch { failure = error }
        }
        for slot in ["a","b"] {
            do { try clear(slot) } catch { failure = error }
        }
        if let failure { throw failure }
        try mark(final)
    }

    // Advance only across a cold launch. No real credentials enter the trial.
    func startup() throws -> Bool {
        let state = try store.marker()
        switch state {
        case "checked": return true
        case "trial0", "trial1", "trial2", "trial3":
            pending = Int(state?.suffix(1) ?? "") ?? 0
            observing = true
            guard pending == 3 else { return false }
            observing = false
            guard let value = try store.get("trial"), UUID(uuidString: value) != nil else { throw Failure.storage }
            try verified("trial", nil)
            try mark("checked")
            return true
        default:
            // The previous build did not check the cover. Keep its committed slot.
            if state != "ready" { try reset() }
            try verified("trial", UUID().uuidString)
            try verified("trial", UUID().uuidString)
            try mark("trial0")
            observing = true
            return false
        }
    }

    private func read(_ slot: String) throws -> Session {
        var data = Session()
        for field in Self.fields { data[field] = try store.get(slot + field) }
        for field in Self.fields where field != "pass_o" {
            guard let value = data[field], !value.isEmpty else { throw Failure.storage }
        }
        return data
    }

    func load() throws -> Session? {
        guard try store.marker() == "checked" else { throw Failure.cleanup }
        guard let slot = try store.get("active") else { return nil }
        guard ["a","b"].contains(slot) else { throw Failure.storage }
        let data = try read(slot)
        try clear(slot == "a" ? "b" : "a")
        return data
    }

    func save(_ data: Session) throws {
        guard try store.marker() == "checked" else { throw Failure.cleanup }
        let old = try store.get("active")
        let next = old == "a" ? "b" : "a"
        try clear(next)
        for field in Self.fields { try verified(next + field, data[field]) }
        guard try read(next) == data else { throw Failure.storage }
        try verified("active", next)
        if let old { try clear(old) }
    }

    func beginLogout() throws {
        let complete = ["checked", "clearing", "blockedChecked"].contains((try? store.marker()) ?? "")
        try reset(final: complete ? "clearing" : "clearingNew",
                  blocking: complete ? "blockedChecked" : "blocked")
    }

    func finishLogout() throws {
        switch try store.marker() {
        case "clearing": try mark("checked")
        case "clearingNew": try mark("new")
        default: throw Failure.cleanup
        }
    }

    func needsCleanup() throws -> Bool {
        try ["blocked", "blockedChecked", "clearing", "clearingNew"].contains(store.marker() ?? "")
    }
}

#if os(iOS) && !targetEnvironment(simulator)
final class LocalStorage: Storage {
    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "smarthomepixel.mijia.loginprobe",
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: false]
    }

    private func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecInteractionNotAllowed: throw Failure.locked
        case errSecMissingEntitlement: throw Failure.signing
        default: throw Failure.storage
        }
    }

    func get(_ name: String) throws -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else { throw Failure.storage }
        return value
    }

    func put(_ name: String, _ value: String?) throws {
        var q = query(name)
        guard let value else {
            let status = SecItemDelete(q as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            q.merge(attrs) { _, new in new }
            try check(SecItemAdd(q as CFDictionary, nil))
        } else { try check(status) }
    }

    private func path() throws -> URL {
        var folder = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return folder.appendingPathComponent("installation")
    }
    func marker() throws -> String? {
        do { return String(data: try Data(contentsOf: path()), encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw Failure.locked }
    }
    func mark(_ value: String) throws {
        try Data(value.utf8).write(to: path(), options: [.atomic, .completeFileProtection])
    }
}
#endif
