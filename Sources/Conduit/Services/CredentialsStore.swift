import Foundation

enum CredentialsStoreError: Error {
    case keychainReadFailed(account: KeychainAccount, underlying: any Error)
    case rollbackFailed
}

/// UserDefaults keys + Keychain load/save for identity, models, port, onboarding, Hermes toggles.
enum CredentialsStore {
    static let sessionKey = "conduit.session_id"
    static let identityKey = "conduit.selected_identity"
    static let openaiBaseKey = "conduit.openai_base_url"
    static let openaiModelKey = "conduit.openai_model"
    static let geminiModelKey = "conduit.gemini_model"
    static let portKey = "conduit.runtime_port"
    static let onboardingKey = "conduit.onboarding_completed_v1"
    static let hermesEngineKey = "conduit.use_hermes_engine"
    static let hermesCUKey = "conduit.hermes_computer_use"

    /// Load settings/credentials into the AppModel façade.
    @discardableResult
    static func loadInto(
        _ model: AppModel,
        defaults: UserDefaults = .standard,
        keychain: KeychainStoreProtocol = KeychainStore.shared
    ) -> CredentialsStoreError? {
        if let raw = defaults.string(forKey: identityKey),
           let identity = IdentityID(rawValue: raw) {
            model.selectedIdentity = identity
        }
        model.openaiBaseURL = defaults.string(forKey: openaiBaseKey) ?? model.openaiBaseURL
        model.openaiModel = defaults.string(forKey: openaiModelKey) ?? model.openaiModel
        model.geminiModel = defaults.string(forKey: geminiModelKey) ?? model.geminiModel
        let port = defaults.integer(forKey: portKey)
        if port > 0 { model.runtimePort = port }

        var keychainReadError: CredentialsStoreError?
        do {
            model.openaiAPIKey = try keychain.read(account: .openai) ?? ""
        } catch {
            keychainReadError = .keychainReadFailed(account: .openai, underlying: error)
        }
        do {
            model.geminiAPIKey = try keychain.read(account: .gemini) ?? ""
        } catch {
            if keychainReadError == nil {
                keychainReadError = .keychainReadFailed(account: .gemini, underlying: error)
            }
        }

        model.hasCompletedOnboarding = defaults.bool(forKey: onboardingKey)
        model.useHermesEngine = defaults.bool(forKey: hermesEngineKey)
        model.hermesComputerUse = defaults.bool(forKey: hermesCUKey)
        // Computer-use never defaults on from stale prefs without explicit opt-in each session
        model.computerUseApprovedForNextRun = false
        model.computerUseApprovedActionID = nil
        model.computerUseApprovedPromptHash = nil

        return keychainReadError
    }

    /// Persist non-keychain settings + Keychain API keys from the model.
    static func save(
        from model: AppModel,
        defaults: UserDefaults = .standard,
        keychain: KeychainStoreProtocol = KeychainStore.shared
    ) throws {
        let previousOpenAI = try readKeychainValue(account: .openai, keychain: keychain)
        let previousGemini = try readKeychainValue(account: .gemini, keychain: keychain)

        do {
            try writeKeychainValue(
                model.openaiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
                account: .openai,
                keychain: keychain
            )
            try writeKeychainValue(
                model.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
                account: .gemini,
                keychain: keychain
            )
        } catch {
            var rollbackFailed = false
            do {
                try restoreKeychainValue(previousGemini, account: .gemini, keychain: keychain)
            } catch {
                rollbackFailed = true
            }
            do {
                try restoreKeychainValue(previousOpenAI, account: .openai, keychain: keychain)
            } catch {
                rollbackFailed = true
            }
            if rollbackFailed {
                throw CredentialsStoreError.rollbackFailed
            }
            throw error
        }

        defaults.set(model.selectedIdentity.rawValue, forKey: identityKey)
        defaults.set(model.openaiBaseURL, forKey: openaiBaseKey)
        defaults.set(model.openaiModel, forKey: openaiModelKey)
        defaults.set(model.geminiModel, forKey: geminiModelKey)
        defaults.set(model.runtimePort, forKey: portKey)
        defaults.set(model.useHermesEngine, forKey: hermesEngineKey)
        defaults.set(model.hermesComputerUse, forKey: hermesCUKey)
    }

    private static func readKeychainValue(
        account: KeychainAccount,
        keychain: KeychainStoreProtocol
    ) throws -> String? {
        do {
            return try keychain.read(account: account)
        } catch {
            throw CredentialsStoreError.keychainReadFailed(account: account, underlying: error)
        }
    }

    private static func writeKeychainValue(
        _ value: String,
        account: KeychainAccount,
        keychain: KeychainStoreProtocol
    ) throws {
        if value.isEmpty {
            try keychain.delete(account: account)
        } else {
            try keychain.set(value, account: account)
        }
    }

    private static func restoreKeychainValue(
        _ value: String?,
        account: KeychainAccount,
        keychain: KeychainStoreProtocol
    ) throws {
        if let value {
            try keychain.set(value, account: account)
        } else {
            try keychain.delete(account: account)
        }
    }

    static func setHermesEngine(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: hermesEngineKey)
    }

    static func setHermesComputerUse(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: hermesCUKey)
    }

    static func setOnboardingCompleted(_ value: Bool, defaults: UserDefaults = .standard) {
        defaults.set(value, forKey: onboardingKey)
    }

    static func setSelectedIdentity(_ id: IdentityID, defaults: UserDefaults = .standard) {
        defaults.set(id.rawValue, forKey: identityKey)
    }

    static func identityConfigured(
        _ id: IdentityID,
        openaiKey: String,
        geminiKey: String
    ) -> Bool {
        switch id {
        case .workFast: return !openaiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .deepWork: return !geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .hermes: return true // CLI auth is Hermes-side; readiness checked at send
        }
    }

    /// Mint a new chat session id (`ses_` + 12 hex chars from UUID).
    static func mintSessionID() -> String {
        "ses_" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
    }

    /// Ensure a stable chat session id exists; returns the active id.
    static func ensureSessionID(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: sessionKey), !existing.isEmpty {
            return existing
        }
        let id = mintSessionID()
        defaults.set(id, forKey: sessionKey)
        return id
    }

    static func setSessionID(_ id: String, defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: sessionKey)
    }
}
