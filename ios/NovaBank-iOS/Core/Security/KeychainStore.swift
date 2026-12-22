import Foundation
import Security

struct KeychainStore: SecureStore {
    private let service = "com.novabank.demo"

    private func query(_ key: SecureKey) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key.rawValue, kSecUseDataProtectionKeychain: true]
    }

    func data(for key: SecureKey) throws -> Data? {
        var request = query(key)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw AppError.storage }
        return result as? Data
    }

    func set(_ data: Data, for key: SecureKey) throws {
        // Unreadable while the phone is locked, and never copied to a backup or another device.
        let attributes: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(key).merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AppError.storage }
    }

    func remove(_ key: SecureKey) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AppError.storage }
    }

    /// Keychain items survive an uninstall. Without this, a reinstalled app would open signed in.
    static func eraseIfFreshInstall(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "hasLaunchedBefore") else { return }
        SecureKey.allCases.forEach { try? KeychainStore().remove($0) }
        defaults.set(true, forKey: "hasLaunchedBefore")
    }
}
