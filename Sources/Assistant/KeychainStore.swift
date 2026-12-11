import Foundation
import Security

/// API keys in the macOS Keychain (CLAUDE.md rule 7). Generic passwords under one service, one
/// account per provider, in the login keychain (the data protection keychain needs a provisioning
/// profile: with the Developer ID, docs/DEVELOPER-ID.md). Never read at launch: only `contains`,
/// which reads attributes and never asks for the password.
///
/// Keys never pass through logs, errors or descriptions: failures report the OSStatus only.
public struct KeychainStore: Sendable {
    public let service: String

    public init(service: String = "app.chirkut.provider-keys") {
        self.service = service
    }

    public enum KeychainError: Error, Equatable, CustomStringConvertible, LocalizedError {
        case status(OSStatus)
        case denied
        public var description: String {
            switch self {
            case .status(let code): "Keychain error \(code)"
            case .denied: "macOS did not let Chirkut read this key. Choose Always Allow when it asks, or save the key again in Settings."
            }
        }
        public var errorDescription: String? { description }
    }

    public func read(_ account: String) -> String? {
        try? readChecked(account)
    }

    /// The key, nil when none is saved, or `denied` when one is saved but macOS would not hand it
    /// over (the person pressed Deny on the Keychain dialog, or it could not be shown). Before, a
    /// denial looked like a missing key and the brain said "add a key" (the review of 2026-12-11).
    public func readChecked(_ account: String) throws -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        if Self.deniedStatuses.contains(status) { throw KeychainError.denied }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Auth failed, user cancelled, no UI allowed.
    static let deniedStatuses: Set<OSStatus> = [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed]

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
