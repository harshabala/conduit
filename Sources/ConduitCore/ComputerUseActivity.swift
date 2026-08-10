import Foundation

public enum ComputerUseRunPhase: String, Codable, Equatable, Sendable {
    case requested
    case previewed
    case approved
    case started
    case completed
    case cancelled
    case blocked
    case failed
}

public enum ComputerUseRevocationReason: String, Codable, Equatable, Sendable {
    case userRejected = "user_rejected"
    case userStopped = "user_stopped"
    case promptChanged = "prompt_changed"
    case targetChanged = "target_changed"
    case secureField = "secure_field"
    case excludedApp = "excluded_app"
    case tccDialog = "tcc_dialog"
    case hardBlocked = "hard_blocked"
    case permissionUnavailable = "permission_unavailable"
    case runtimeFailed = "runtime_failed"
    case preferenceDisabled = "preference_disabled"
    case objectiveChanged = "objective_changed"
    case sessionEnded = "session_ended"
}

public enum ComputerUseLifecycleError: Error, Equatable, Sendable {
    case invalidTransition(from: ComputerUseRunPhase, to: ComputerUseRunPhase)
}

public struct ComputerUseRunEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let at: Date
    public let runID: String
    public let phase: ComputerUseRunPhase
    public let sessionID: String
    public let objectiveID: String?
    public let promptHash: String?
    public let targetApp: String?
    public let summary: String
    public let revocationReason: ComputerUseRevocationReason?

    public init(
        id: String = UUID().uuidString,
        at: Date = Date(),
        runID: String,
        phase: ComputerUseRunPhase,
        sessionID: String,
        objectiveID: String? = nil,
        promptHash: String? = nil,
        targetApp: String? = nil,
        summary: String,
        revocationReason: ComputerUseRevocationReason? = nil
    ) {
        self.id = Self.safeIdentifier(id, fallback: "cu_event")
        self.at = at
        self.runID = Self.safeIdentifier(runID, fallback: "cu_run")
        self.phase = phase
        self.sessionID = Self.safeIdentifier(sessionID, fallback: "session")
        self.objectiveID = objectiveID.map { Self.safeIdentifier($0, fallback: "objective") }
        self.promptHash = promptHash.map { String($0.prefix(128)) }
        self.targetApp = targetApp.map { Self.safeText($0, limit: 160) }
        self.summary = Self.safeText(summary, limit: 500)
        self.revocationReason = revocationReason
    }

    public var activityEvent: AgentActivityEvent {
        AgentActivityEvent(
            id: "activity_\(id)",
            at: at,
            source: .computerUse,
            kind: .computerUse,
            phase: activityPhase,
            sessionID: sessionID,
            objectiveID: objectiveID,
            summary: summary,
            targetApp: targetApp
        )
    }

    private var activityPhase: AgentActivityPhase {
        switch phase {
        case .requested: return .requested
        case .previewed, .approved: return .waiting
        case .started: return .running
        case .completed: return .completed
        case .cancelled: return .cancelled
        case .blocked: return .blocked
        case .failed: return .failed
        }
    }

    private static func safeIdentifier(_ value: String, fallback: String) -> String {
        let cleaned = value.prefix(120).map { character in
            character.isLetter || character.isNumber || character == "_" || character == "-"
                ? character
                : "_"
        }
        return cleaned.isEmpty ? fallback : String(cleaned)
    }

    private static func safeText(_ value: String, limit: Int) -> String {
        String(ConduitLog.redact(value.replacingOccurrences(of: "\0", with: "")).prefix(limit))
    }
}

public struct ComputerUseSafetyContext: Equatable, Sendable {
    public let approvalBound: Bool
    public let promptHashMatches: Bool
    public let targetMatches: Bool
    public let secureFieldActive: Bool
    public let tccDialogActive: Bool
    public let excludedApp: Bool
    public let hardBlocked: Bool

    public init(
        approvalBound: Bool,
        promptHashMatches: Bool = true,
        targetMatches: Bool = true,
        secureFieldActive: Bool = false,
        tccDialogActive: Bool = false,
        excludedApp: Bool = false,
        hardBlocked: Bool = false
    ) {
        self.approvalBound = approvalBound
        self.promptHashMatches = promptHashMatches
        self.targetMatches = targetMatches
        self.secureFieldActive = secureFieldActive
        self.tccDialogActive = tccDialogActive
        self.excludedApp = excludedApp
        self.hardBlocked = hardBlocked
    }
}

public enum ComputerUseSafetyDecision: Equatable, Sendable {
    case allowed
    case blocked(ComputerUseRevocationReason)
}

public enum ComputerUseSafety {
    public static func evaluate(_ context: ComputerUseSafetyContext) -> ComputerUseSafetyDecision {
        if context.hardBlocked { return .blocked(.hardBlocked) }
        if context.tccDialogActive { return .blocked(.tccDialog) }
        if context.secureFieldActive { return .blocked(.secureField) }
        if context.excludedApp { return .blocked(.excludedApp) }
        if !context.targetMatches { return .blocked(.targetChanged) }
        if !context.promptHashMatches { return .blocked(.promptChanged) }
        if !context.approvalBound { return .blocked(.userRejected) }
        return .allowed
    }
}

/// Conservative local classifier for irreversible or externally consequential
/// computer-use prompts. These stay hard-blocked in the alpha even after R3
/// approval; they need a dedicated, action-specific flow later.
public enum ComputerUsePromptPolicy {
    public static func hardBlockReason(for prompt: String) -> ComputerUseRevocationReason? {
        let normalized = prompt
            .lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "-", with: " ")
        let hardBlockedTerms = [
            "delete", "remove", "erase", "purge", "destroy", "uninstall", "empty trash",
            "buy", "purchase", "pay", "payment", "transfer money", "checkout", "place order", "subscribe",
            "send email", "send a message", "send message", "post", "publish", "submit form", "invite",
            "password", "passcode", "one time code", "one-time code", "otp", "security settings",
            "privacy settings", "grant access", "change permissions", "administrator", "admin"
        ]
        return hardBlockedTerms.contains { normalized.contains($0) } ? .hardBlocked : nil
    }
}

public enum ComputerUseLifecycle {
    public static func transition(
        _ from: ComputerUseRunPhase,
        to: ComputerUseRunPhase
    ) throws -> ComputerUseRunPhase {
        let allowed: Bool
        switch (from, to) {
        case (.requested, .previewed), (.requested, .cancelled), (.requested, .blocked),
             (.previewed, .approved), (.previewed, .cancelled), (.previewed, .blocked),
             (.approved, .started), (.approved, .cancelled), (.approved, .blocked),
             (.started, .completed), (.started, .cancelled), (.started, .failed):
            allowed = true
        default:
            allowed = false
        }
        guard allowed else { throw ComputerUseLifecycleError.invalidTransition(from: from, to: to) }
        return to
    }
}
