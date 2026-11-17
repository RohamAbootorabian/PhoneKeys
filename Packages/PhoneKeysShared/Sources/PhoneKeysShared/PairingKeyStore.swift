import Foundation
import Security

/// Stores the pairing key in the Keychain (never in UserDefaults or files).
public struct PairingKeyStore: Sendable {
    public let service: String
    public let account: String

    public init(service: String = "com.rohamabootorabian.phonekeys", account: String = "pairing-key") {
        self.service = service
        self.account = account
    }

    public struct KeychainError: Error, CustomStringConvertible {
        public let status: OSStatus
        public var description: String {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func load() -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    public func save(_ key: Data) throws {
        delete()
        var query = baseQuery
        query[kSecValueData as String] = key
        #if os(iOS)
        // Stays on this device: not synced to iCloud, not in backups to other devices.
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
