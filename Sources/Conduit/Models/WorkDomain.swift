import Foundation

// MARK: - Objective

enum ObjectiveStatus: String, Codable, CaseIterable, Identifiable {
    case draft
    case active
    case blocked
    case awaitingApproval = "awaiting_approval"
    case completed
    case abandoned
    case archived

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .draft: return "Draft"
        case .active: return "Active"
        case .blocked: return "Blocked"
        case .awaitingApproval: return "Awaiting approval"
        case .completed: return "Completed"
        case .abandoned: return "Abandoned"
        case .archived: return "Archived"
        }
    }
}

struct Objective: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var desiredOutcome: String
    var status: ObjectiveStatus
    var createdAt: Date
    var lastActiveAt: Date
    var updatedAt: Date
    var relatedPeople: [String]
    var relatedApps: [String]
    var constraints: String
    var successCondition: String
    var plan: WorkPlan
    var sessionIDs: [String]

    init(
        id: String,
        title: String,
        desiredOutcome: String,
        status: ObjectiveStatus,
        createdAt: Date,
        lastActiveAt: Date,
        relatedPeople: [String],
        relatedApps: [String],
        constraints: String,
        successCondition: String,
        plan: WorkPlan,
        sessionIDs: [String],
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.desiredOutcome = desiredOutcome
        self.status = status
        self.createdAt = createdAt
        self.lastActiveAt = lastActiveAt
        self.updatedAt = updatedAt ?? lastActiveAt
        self.relatedPeople = relatedPeople
        self.relatedApps = relatedApps
        self.constraints = constraints
        self.successCondition = successCondition
        self.plan = plan
        self.sessionIDs = sessionIDs
    }

    enum CodingKeys: String, CodingKey {
        case id, title, desiredOutcome, status, createdAt, lastActiveAt, updatedAt
        case relatedPeople, relatedApps, constraints, successCondition, plan, sessionIDs
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let lastActiveAt = try values.decode(Date.self, forKey: .lastActiveAt)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            title: try values.decode(String.self, forKey: .title),
            desiredOutcome: try values.decode(String.self, forKey: .desiredOutcome),
            status: try values.decode(ObjectiveStatus.self, forKey: .status),
            createdAt: try values.decode(Date.self, forKey: .createdAt),
            lastActiveAt: lastActiveAt,
            relatedPeople: try values.decode([String].self, forKey: .relatedPeople),
            relatedApps: try values.decode([String].self, forKey: .relatedApps),
            constraints: try values.decode(String.self, forKey: .constraints),
            successCondition: try values.decode(String.self, forKey: .successCondition),
            plan: try values.decode(WorkPlan.self, forKey: .plan),
            sessionIDs: try values.decode([String].self, forKey: .sessionIDs),
            updatedAt: try values.decodeIfPresent(Date.self, forKey: .updatedAt)
        )
    }

    static func create(title: String, outcome: String = "") -> Objective {
        let id = "obj_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))"
        let now = Date()
        return Objective(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            desiredOutcome: outcome.trimmingCharacters(in: .whitespacesAndNewlines),
            status: .active,
            createdAt: now,
            lastActiveAt: now,
            relatedPeople: [],
            relatedApps: [],
            constraints: "",
            successCondition: "",
            plan: WorkPlan.seedPlan(for: title),
            sessionIDs: [],
            updatedAt: now
        )
    }
}

// MARK: - Plan

enum PlanStepStatus: String, Codable, CaseIterable {
    case pending
    case inProgress = "in_progress"
    case done
    case skipped
    case blocked
}

enum PlanStepOwner: String, Codable {
    case user
    case conduit
    case external
}

enum RiskClass: String, Codable, CaseIterable {
    case r0Observe = "R0"
    case r1Prepare = "R1"
    case r2Reversible = "R2"
    case r3External = "R3"
    case r4High = "R4"

    /// Plain-language title for UI. Storage keeps R0-R4 rawValue.
    var plainTitle: String {
        switch self {
        case .r0Observe: return "Observe only"
        case .r1Prepare: return "Prepare locally"
        case .r2Reversible: return "Reversible action"
        case .r3External: return "Needs your approval"
        case .r4High: return "Blocked by policy"
        }
    }

    /// One short sentence explaining the risk class to the user.
    var plainDetail: String {
        switch self {
        case .r0Observe:
            return "Reads context only. Nothing is changed."
        case .r1Prepare:
            return "Prepares something on this Mac. Easy to undo or ignore."
        case .r2Reversible:
            return "May change another app or file. Usually reversible."
        case .r3External:
            return "Touches mail, the web, or another system. You approve first."
        case .r4High:
            return "Not allowed in Conduit. Policy blocks this class of action."
        }
    }

    /// Shown in pills and audit rows: code plus plain title.
    var displayName: String { "\(rawValue) · \(plainTitle)" }

    /// Shared policy banner copy for Actions (and anywhere else that explains allowlisting).
    static var policyBannerText: String {
        "Conduit only runs allowlisted actions. Anything that changes another app or leaves this Mac asks for approval first. Email is draft-only - you send."
    }
}

struct PlanStep: Identifiable, Codable, Equatable {
    var id: String
    var description: String
    var status: PlanStepStatus
    var owner: PlanStepOwner
    var riskClass: RiskClass
    var expectedOutput: String
    var evidence: String

    static func make(
        description: String,
        owner: PlanStepOwner = .conduit,
        risk: RiskClass = .r1Prepare
    ) -> PlanStep {
        PlanStep(
            id: "stp_\(UUID().uuidString.prefix(8))",
            description: description,
            status: .pending,
            owner: owner,
            riskClass: risk,
            expectedOutput: "",
            evidence: ""
        )
    }
}

struct WorkPlan: Codable, Equatable {
    var revision: Int
    var steps: [PlanStep]
    var updatedAt: Date

    var currentStep: PlanStep? {
        steps.first(where: { $0.status == .inProgress })
            ?? steps.first(where: { $0.status == .pending })
    }

    var nextStep: PlanStep? {
        guard let current = currentStep,
              let idx = steps.firstIndex(where: { $0.id == current.id }) else {
            return steps.first(where: { $0.status == .pending })
        }
        return steps.dropFirst(idx + 1).first(where: { $0.status == .pending || $0.status == .inProgress })
    }

    var completedCount: Int { steps.filter { $0.status == .done || $0.status == .skipped }.count }

    mutating func bumpRevision() {
        revision += 1
        updatedAt = Date()
    }

    /// Seed helper: first step becomes in-progress (W4/W6).
    mutating func markFirstInProgress() {
        guard !steps.isEmpty else { return }
        steps[0].status = .inProgress
    }

    static func seedPlan(for title: String) -> WorkPlan {
        let label = title.isEmpty ? "this objective" : title
        let steps = [
            PlanStep.make(description: "Clarify success criteria for “\(label)”", owner: .user, risk: .r0Observe),
            PlanStep.make(description: "Inspect current app context and notes", owner: .conduit, risk: .r0Observe),
            PlanStep.make(description: "Draft the primary artefact", owner: .conduit, risk: .r1Prepare),
            PlanStep.make(description: "Review and refine with the user", owner: .user, risk: .r1Prepare),
            PlanStep.make(description: "Deliver or hand off (approval if external)", owner: .conduit, risk: .r3External)
        ]
        return WorkPlan(revision: 1, steps: steps, updatedAt: Date())
    }
}

// MARK: - Session

struct WorkSessionRecord: Identifiable, Codable, Equatable {
    var id: String
    var objectiveID: String
    var startedAt: Date
    var endedAt: Date?
    var summary: String
    var appTimeline: [AppFocusEvent]
    var outcomeSummary: String

    static func start(objectiveID: String, sessionID: String) -> WorkSessionRecord {
        WorkSessionRecord(
            id: sessionID,
            objectiveID: objectiveID,
            startedAt: Date(),
            endedAt: nil,
            summary: "",
            appTimeline: [],
            outcomeSummary: ""
        )
    }
}

struct AppFocusEvent: Codable, Equatable, Identifiable {
    var id: String
    var at: Date
    var bundleID: String
    var appName: String
    var windowTitle: String
    var secureFieldActive: Bool

    init(bundleID: String, appName: String, windowTitle: String, secureFieldActive: Bool) {
        self.init(
            id: UUID().uuidString,
            at: Date(),
            bundleID: bundleID,
            appName: appName,
            windowTitle: windowTitle,
            secureFieldActive: secureFieldActive
        )
    }

    init(id: String, at: Date, bundleID: String, appName: String, windowTitle: String, secureFieldActive: Bool) {
        self.id = id
        self.at = at
        self.bundleID = bundleID
        self.appName = appName
        self.windowTitle = windowTitle
        self.secureFieldActive = secureFieldActive
    }
}

// MARK: - Focus context

struct FocusedAppContext: Equatable {
    var bundleID: String
    var appName: String
    var windowTitle: String
    var secureFieldActive: Bool
    var isExcluded: Bool
    var axTrusted: Bool
    var updatedAt: Date
    /// Process used by allowlisted insert-text actions. It is ephemeral and
    /// never persisted with work-session data.
    var processID: Int32?

    static let empty = FocusedAppContext(
        bundleID: "",
        appName: "—",
        windowTitle: "",
        secureFieldActive: false,
        isExcluded: false,
        axTrusted: false,
        updatedAt: Date(),
        processID: nil
    )

    var displayLine: String {
        if isExcluded { return "\(appName) (excluded)" }
        if secureFieldActive { return "\(appName) · secure field (hidden)" }
        if windowTitle.isEmpty { return appName }
        return "\(appName) — \(windowTitle)"
    }

    /// Context safe to send to a model (never includes secure field contents).
    var promptSnippet: String {
        if isExcluded { return "Focused app is excluded from sensing." }
        if secureFieldActive {
            return "User is in \(appName) with a secure text field active; do not request or assume password contents."
        }
        var parts = ["Focused app: \(appName) (\(bundleID))"]
        if !windowTitle.isEmpty { parts.append("Window: \(windowTitle)") }
        return parts.joined(separator: ". ")
    }
}

struct FocusedAppTarget: Equatable {
    let context: FocusedAppContext
    let processID: Int32
}

// MARK: - Work tile targets

struct WorkAppTarget: Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let systemImage: String

    static let catalog: [WorkAppTarget] = [
        WorkAppTarget(bundleID: "com.apple.finder", name: "Finder", systemImage: "folder"),
        WorkAppTarget(bundleID: "com.apple.Safari", name: "Safari", systemImage: "safari"),
        WorkAppTarget(bundleID: "com.google.Chrome", name: "Chrome", systemImage: "globe"),
        WorkAppTarget(bundleID: "com.apple.Notes", name: "Notes", systemImage: "note.text"),
        WorkAppTarget(bundleID: "com.apple.TextEdit", name: "TextEdit", systemImage: "doc.text"),
        WorkAppTarget(bundleID: "com.apple.mail", name: "Mail", systemImage: "envelope"),
        WorkAppTarget(bundleID: "com.microsoft.Outlook", name: "Outlook", systemImage: "envelope.open"),
        WorkAppTarget(bundleID: "com.microsoft.Word", name: "Word", systemImage: "doc.richtext"),
        WorkAppTarget(bundleID: "com.microsoft.Powerpoint", name: "PowerPoint", systemImage: "rectangle.on.rectangle")
    ]
}
