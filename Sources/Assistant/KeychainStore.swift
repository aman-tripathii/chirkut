import Foundation
import Security

/// API keys in the macOS Keychain (CLAUDE.md rule 7). Generic passwords under one service, one
/// account per provider, readable only on this Mac while it is unlocked, never synced.
///
/// Keys never pass through logs, errors or descriptions: failures report the OSStatus only.
public struct KeychainStore: Sendable {
    public let service: String

    public init(service: String = "app.chirkut.provider-keys") {
        self.service = service
    }

    public enum KeychainError: Error, Equatable, CustomStringConvertible {
        case status(OSStatus)
        public var description: String {
            if case .status(let code) = self { return "Keychain error \(code)" }
            return "Keychain error"
        }
    }

    public func read(_ account: String) -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func contains(_ account: String) -> Bool {
        var query = base(account)
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// Saves or replaces the key for `account`.
    public func save(_ secret: String, for account: String) throws {
        let data = Data(secret.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(base(account) as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError.status(status) }

        var add = base(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError.status(added) }
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(base(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status) }
    }

    private func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
