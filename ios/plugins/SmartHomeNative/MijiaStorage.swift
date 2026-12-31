import Foundation
#if os(iOS)
import Security
#endif

#if os(iOS)
final class MijiaLocalStorage: MijiaStorage {
    private static let credentialsService = "smarthomepixel.mijia"
    private static let recoveryService = "smarthomepixel.mijia.logout"

    private func query(_ name: String, service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: false]
    }

    private func check(_ status: OSStatus) throws {
        #if targetEnvironment(simulator)
        if status != errSecSuccess && ProcessInfo.processInfo.environment["SMARTHOME_I1_DIAGNOSTIC"] == "1" {
            NSLog("I1_ENTRY_PROBE keychain OSStatus=%d", status)
        }
        #endif
        switch status {
        case errSecSuccess: return
        case errSecInteractionNotAllowed: throw MijiaFailure.locked
        case errSecMissingEntitlement: throw MijiaFailure.signing
        default: throw MijiaFailure.storage
        }
    }

    func get(_ name: String) throws -> String? {
        try read(query(name, service: Self.credentialsService))
    }

    private func read(_ query: [String: Any]) throws -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else { throw MijiaFailure.storage }
        return value
    }

    func put(_ name: String, _ value: String?) throws {
        try write(query(name, service: Self.credentialsService), value,
            accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }

    func logoutBlock() throws -> String? {
        try read(query("status", service: Self.recoveryService))
    }

    func setLogoutBlock(_ value: String?) throws {
        try write(query("status", service: Self.recoveryService), value,
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    private func write(_ query: [String: Any], _ value: String?, accessibility: CFString) throws {
        var q = query
        guard let value else {
            let status = SecItemDelete(q as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: accessibility]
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
        return folder.appendingPathComponent("mijia-installation")
    }
    func marker() throws -> String? {
        let url = try path()
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw MijiaFailure.locked }
        guard let state = String(data: data, encoding: .utf8) else { throw MijiaFailure.storage }
        return state
    }

    func removeReadyMarker() throws {
        guard try marker() == "ready" else { throw MijiaFailure.storage }
        try FileManager.default.removeItem(at: path())
        guard try marker() == nil else { throw MijiaFailure.storage }
    }

    // An opaque receipt only. The device and account data never leave the Keychain.
    func checkReceipt() throws -> String? {
        let url = try path().deletingLastPathComponent().appendingPathComponent("mijia-check-receipt")
        do { return try String(contentsOf: url, encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw MijiaFailure.locked }
    }

    func setCheckReceipt(_ value: String?) throws {
        let url = try path().deletingLastPathComponent().appendingPathComponent("mijia-check-receipt")
        if let value {
            try Data(value.utf8).write(to: url, options: [.atomic, .completeFileProtection])
        } else {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { return }
        }
    }
    func snapshot() throws -> Data? {
        let url = try path().deletingLastPathComponent().appendingPathComponent("mijia-snapshot")
        do { return try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func setSnapshot(_ value: Data?) throws {
        let url = try path().deletingLastPathComponent().appendingPathComponent("mijia-snapshot")
        if let value { try value.write(to: url, options: [.atomic, .completeFileProtection]) }
        else {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { return }
        }
    }

    func mark(_ value: String) throws {
        do {
            try Data(value.utf8).write(to: path(), options: [.atomic, .completeFileProtection])
        } catch {
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["SMARTHOME_I1_DIAGNOSTIC"] == "1" {
                NSLog("I1_ENTRY_PROBE installation marker write failed code=%d", (error as NSError).code)
            }
            #endif
            throw error
        }
    }
}
#endif
