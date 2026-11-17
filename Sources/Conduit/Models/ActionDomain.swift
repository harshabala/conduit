import Foundation

// MARK: - Action kinds (allowlist)

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case openApp
    case openURL
    case revealInFinder
    case createTextEditDocument
    case insertTextFrontApp
    case prepareMailto
    case copyToClipboard
    /// R3 consent gate for Hermes computer-use; never executed by ActionExecutor.
    case computerUseConsent
    /// Approval of one background goal step; never executed by ActionExecutor (the sidecar runs it).
    case goalStep
    /// R3: owner consents to Conduit reading one browser's tabs. Never executed by ActionExecutor.
    case browserConsent
    /// R1 audit row for one tab read (counts only, never content). Written by the tab sensor.
    case readBrowserTabs

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openApp: return "Open application"
        case .openURL: return "Open URL"
        case .revealInFinder: return "Reveal in Finder"
        case .createTextEditDocument: return "Create TextEdit document"
        case .insertTextFrontApp: return "Insert text (safe apps)"
        case .prepareMailto: return "Prepare email draft"
        case .copyToClipboard: return "Copy to clipboard"
        case .computerUseConsent: return "Computer use consent"
        case .goalStep: return "Goal step approval"
        case .browserConsent: return "Browser tab access consent"
        case .readBrowserTabs: return "Read browser tabs"
        }
    }

    var defaultRisk: RiskClass {
        switch self {
        case .copyToClipboard: return .r1Prepare
        case .openApp: return .r1Prepare
        case .openURL: return .r2Reversible
        case .revealInFinder: return .r2Reversible
        case .createTextEditDocument: return .r2Reversible
        case .insertTextFrontApp: return .r2Reversible
        case .prepareMailto: return .r3External // external compose surface
        case .computerUseConsent: return .r3External
        case .browserConsent: return .r3External // grants standing read access to browsing data
        case .readBrowserTabs: return .r1Prepare // observe only, after consent; audited
        case .goalStep: return .r3External // real tier comes from the step's declaration
        }
    }

    var systemImage: String {
        switch self {
        case .openApp: return "app.badge"
        case .openURL: return "link"
        case .revealInFinder: return "folder"
        case .createTextEditDocument: return "doc.badge.plus"
        case .insertTextFrontApp: return "text.insert"
        case .prepareMailto: return "envelope"
        case .copyToClipboard: return "doc.on.clipboard"
        case .computerUseConsent: return "desktopcomputer"
        case .goalStep: return "checklist"
        case .browserConsent: return "lock.open"
        case .readBrowserTabs: return "safari"
        }
    }
}

enum ActionRunStatus: String, Codable {
    case proposed
    case awaitingApproval
    case approved
    case executing
    case succeeded
    case failed
    case cancelled
    case blocked
}

struct ActionPayload: Codable, Equatable {
    var bundleID: String?
    var urlString: String?
    var path: String?
    var text: String?
    var emailTo: String?
    var emailSubject: String?
    var emailBody: String?
    var appName: String?
    /// Rail tab that proposed computer-use consent (`RailTab.rawValue`).
    var originTab: String?

    enum CodingKeys: String, CodingKey {
        case bundleID, urlString, path, text
        case emailTo, emailSubject, emailBody, appName
        case originTab = "origin_tab"
    }

    static func openApp(bundleID: String, name: String) -> ActionPayload {
        ActionPayload(bundleID: bundleID, appName: name)
    }

    static func url(_ s: String) -> ActionPayload {
        ActionPayload(urlString: s)
    }

    static func path(_ s: String) -> ActionPayload {
        ActionPayload(path: s)
    }

    static func text(_ s: String) -> ActionPayload {
        ActionPayload(text: s)
    }

    static func mailto(to: String, subject: String, body: String) -> ActionPayload {
        ActionPayload(emailTo: to, emailSubject: subject, emailBody: body)
    }

    static func computerUseConsent(promptPreview: String, originTab: String) -> ActionPayload {
        ActionPayload(text: promptPreview, originTab: originTab)
    }
}

struct ConduitAction: Identifiable, Codable, Equatable {
    var id: String
    var kind: ActionKind
    var risk: RiskClass
    var status: ActionRunStatus
    var title: String
    var detail: String
    var payload: ActionPayload
    var objectiveID: String?
    var planStepID: String?
    var sessionID: String
    var createdAt: Date
    var decidedAt: Date?
    var completedAt: Date?
    var evidence: String
    var errorMessage: String?
    /// Fingerprint of target at proposal time — changes invalidate approval
    var targetFingerprint: String

    static func propose(
        kind: ActionKind,
        title: String,
        detail: String,
        payload: ActionPayload,
        risk: RiskClass? = nil,
        objectiveID: String?,
        planStepID: String?,
        sessionID: String,
        fingerprint: String
    ) -> ConduitAction {
        let r = risk ?? kind.defaultRisk
        let needsApproval = ActionPolicy.requiresImmediateApproval(r)
        let blocked = ActionPolicy.isHardBlocked(r)
        return ConduitAction(
            id: "act_\(UUID().uuidString.prefix(10))",
            kind: kind,
            risk: r,
            status: blocked ? .blocked : (needsApproval ? .awaitingApproval : .approved),
            title: title,
            detail: detail,
            payload: payload,
            objectiveID: objectiveID,
            planStepID: planStepID,
            sessionID: sessionID,
            createdAt: Date(),
            decidedAt: needsApproval || blocked ? nil : Date(),
            completedAt: nil,
            evidence: "",
            errorMessage: blocked ? "Blocked by policy" : nil,
            targetFingerprint: fingerprint
        )
    }
}

enum ActionPolicy {
    /// Whether this risk may run without a fresh user approval.
    static func requiresImmediateApproval(_ risk: RiskClass) -> Bool {
        switch risk {
        case .r0Observe, .r1Prepare: return false
        case .r2Reversible, .r3External, .r4High: return true
        }
    }

    static func isHardBlocked(_ risk: RiskClass) -> Bool {
        risk == .r4High
    }
}
