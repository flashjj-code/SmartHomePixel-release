import Foundation
#if os(iOS)
import Security
#endif

#if os(iOS)
final class MijiaLocalStorage: MijiaStorage {
    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "smarthomepixel.mijia",
         kSecAttrAccount as String: name, kSecAttrSynchronizable as String: false]
    }

    private func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecInteractionNotAllowed: throw MijiaFailure.locked
        case errSecMissingEntitlement: throw MijiaFailure.signing
        default: throw MijiaFailure.storage
        }
    }

    func get(_ name: String) throws -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else { throw MijiaFailure.storage }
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
        return folder.appendingPathComponent("mijia-installation")
    }
    func marker() throws -> String? {
        do { return String(data: try Data(contentsOf: path()), encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw MijiaFailure.locked }
    }
    func mark(_ value: String) throws {
        try Data(value.utf8).write(to: path(), options: [.atomic, .completeFileProtection])
    }
}
#endif
