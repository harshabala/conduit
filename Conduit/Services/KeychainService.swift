import Foundation
import Security

enum KeychainError: Error, Equatable {
    case itemNotFound
    case duplicateItem
    case invalidStatus(OSStatus)
    case invalidItemFormat
}

actor KeychainService {
    static let shared = KeychainService()
    
    private let service = "com.conduit.app"
    private let geminiAccount = "gemini-api-key"
    
    private init() {}
    
    // MARK: - Gemini API Key
    
    func saveGeminiAPIKey(_ key: String) throws {
        try savePassword(key, account: geminiAccount)
    }
    
    func getGeminiAPIKey() -> String? {
        try? retrievePassword(account: geminiAccount)
    }
    
    func deleteGeminiAPIKey() throws {
        try deletePassword(account: geminiAccount)
    }
    
    // MARK: - Generic Password Helpers
    
    private func savePassword(_ password: String, account: String) throws {
        guard let data = password.data(using: .utf8) else {
            throw KeychainError.invalidItemFormat
        }
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        
        let status = SecItemAdd(query as CFDictionary, nil)
        
        if status == errSecDuplicateItem {
            let updateQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data
            ]
            let updateStatus = SecItemUpdate(updateQuery as CFDictionary, attributesToUpdate as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw KeychainError.invalidStatus(updateStatus)
            }
        } else if status != errSecSuccess {
            throw KeychainError.invalidStatus(status)
        }
    }
    
    private func retrievePassword(account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        guard status == errSecSuccess else {
            if status == errSecItemNotFound {
                throw KeychainError.itemNotFound
            }
            throw KeychainError.invalidStatus(status)
        }
        
        guard let data = result as? Data,
              let password = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidItemFormat
        }
        
        return password
    }
    
    private func deletePassword(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        
        let status = SecItemDelete(query as CFDictionary)
        
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.invalidStatus(status)
        }
    }
    
    // MARK: - Migration
    
    /// Migrates API key from UserDefaults to Keychain if present.
    /// Call once on app launch.
    func migrateFromUserDefaultsIfNeeded() {
        guard UserDefaults.standard.object(forKey: "GeminiAPIKey") != nil else { return }
        guard let key = UserDefaults.standard.string(forKey: "GeminiAPIKey"), !key.isEmpty else {
            UserDefaults.standard.removeObject(forKey: "GeminiAPIKey")
            return
        }
        
        do {
            try saveGeminiAPIKey(key)
            UserDefaults.standard.removeObject(forKey: "GeminiAPIKey")
        } catch {
            Logger.context.warning("Failed to migrate API key to Keychain: \(error)")
        }
    }
}
