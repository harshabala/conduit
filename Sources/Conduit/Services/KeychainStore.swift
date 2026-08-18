import Foundation
import ConduitCore
import Security

enum KeychainAccount: String {
    case openai = "openai-api-key"
    case gemini = "gemini-api-key"
}

enum KeychainStoreError: Error {
    case unexpectedStatus(OSStatus)
    case encoding
}

protocol KeychainStoreProtocol {
    func set(_ value: String, account: KeychainAccount) throws
    func read(account: KeychainAccount) throws -> String?
    func delete(account: KeychainAccount) throws
}

extension KeychainStoreProtocol {
    /// Compatibility wrapper for callers that cannot surface Keychain read failures.
    func get(account: KeychainAccount) -> String? {
        try? read(account: account)
    }
}

/// Local Keychain wrapper. Never log values.
final class KeychainStore: @unchecked Sendable, KeychainStoreProtocol {
    static let shared = KeychainStore()

    private let service = "ai.conduit.app"

    private init() {}

    func set(_ value: String, account: KeychainAccount) throws {
        guard let data = value.data(using: .utf8) else { throw KeychainStoreError.encoding }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue
        ]

        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            let update: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(updateStatus)
            }
        } else if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(addStatus)
            }
        } else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    func read(account: KeychainAccount) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
        guard let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.encoding
        }
        return string
    }

    func delete(account: KeychainAccount) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }
}
