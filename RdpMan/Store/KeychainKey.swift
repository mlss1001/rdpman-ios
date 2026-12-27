import Foundation
import Security

/// 数据密钥放在 iOS Keychain：设备专属、首次解锁后可访问，不出本机。
enum KeychainKey {
    private static let service = "com.rdpman.ios.store"
    private static let account = "data-key"

    static func load() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, data.count == CryptoBox.keyLength else {
            return nil
        }
        return data
    }

    static func loadOrCreate() -> Data {
        if let existing = load() { return existing }
        let key = CryptoBox.randomBytes(CryptoBox.keyLength)
        save(key)
        return key
    }

    @discardableResult
    static func save(_ data: Data) -> Bool {
        delete()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
