import Foundation
import Security

@objc(SHKeychainBridge)
public final class KeychainBridge: NSObject {
    private func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    @objc(setSecret:account:value:)
    public func setSecret(_ service: String, account: String, value: String) -> Int {
        guard !service.isEmpty, !account.isEmpty else { return 2002 }
        #if targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if service == "smarthomepixel.sync", env["SMARTHOME_UI_SMOKE"] == "walkthrough",
           env["SMARTHOME_TEST_FAIL_PAIR_SAVE"] == "1" {
            let receipt = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PAIR_SAVE_TEST_INJECTED")
            do { try Data("injected".utf8).write(to: receipt, options: .atomic) }
            catch { return 2002 }
            return Int(errSecMissingEntitlement)
        }
        #endif
        let match = query(service, account)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(match as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return 0 }
        guard status == errSecItemNotFound else { return Int(status) }
        let inserted = SecItemAdd(match.merging(attributes) { _, new in new } as CFDictionary, nil)
        if inserted == errSecDuplicateItem {
            let updated = SecItemUpdate(match as CFDictionary, attributes as CFDictionary)
            return updated == errSecSuccess ? 0 : Int(updated)
        }
        return inserted == errSecSuccess ? 0 : Int(inserted)
    }

    @objc(getSecret:account:)
    public func getSecret(_ service: String, account: String) -> NSDictionary {
        var match = query(service, account)
        match[kSecReturnData as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(match as CFDictionary, &result)
        if status == errSecItemNotFound { return ["ok": false, "value": "", "err_code": 2001] }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { return ["ok": false, "value": "", "err_code": 2002] }
        return ["ok": true, "value": value, "err_code": 0]
    }

    @objc(deleteSecret:account:)
    public func deleteSecret(_ service: String, account: String) -> Int {
        switch SecItemDelete(query(service, account) as CFDictionary) {
        case errSecSuccess: return 0
        case errSecItemNotFound: return 2001
        default: return 2002
        }
    }
}
