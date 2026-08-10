import Foundation

public enum AgentPresenceState: String, Codable, Equatable, Sendable {
    case `default`
    case active
    case thinking
    case responding
    case offline
}

public enum AgentActivitySource: String, Codable, Equatable, Sendable {
    case runtime
    case computerUse = "computer_use"
    case approval
    case capture
    case journal
    case system
}

public enum AgentActivityKind: String, Codable, Equatable, Sendable {
    case chat
    case computerUse = "computer_use"
    case approval
    case capture
    case journal
    case system
}

public enum AgentActivityPhase: String, Codable, Equatable, Sendable {
    case requested
    case waiting
    case running
    case paused
    case blocked
    case completed
    case cancelled
    case failed
}

public struct AgentActivityEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let at: Date
    public let source: AgentActivitySource
    public let kind: AgentActivityKind
    public let phase: AgentActivityPhase
    public let sessionID: String
    public let objectiveID: String?
    public let summary: String
    public let targetApp: String?

    public init(
        id: String = UUID().uuidString,
        at: Date = Date(),
        source: AgentActivitySource,
        kind: AgentActivityKind,
        phase: AgentActivityPhase,
        sessionID: String,
        objectiveID: String?,
        summary: String,
        targetApp: String? = nil
    ) {
        self.id = id
        self.at = at
        self.source = source
        self.kind = kind
        self.phase = phase
        self.sessionID = sessionID
        self.objectiveID = objectiveID
        self.summary = Self.safeSummary(summary)
        self.targetApp = targetApp
    }

    public var persistedSummary: String { summary }

    private static func safeSummary(_ raw: String) -> String {
        String(ConduitLog.redact(raw).prefix(500))
    }
}

public struct AgentPresenceSnapshot: Equatable, Sendable {
    public var state: AgentPresenceState
    public var activity: AgentActivityKind?
    public var phase: AgentActivityPhase?
    public var targetApp: String?
    public var summary: String

    public init(
        state: AgentPresenceState,
        activity: AgentActivityKind?,
        phase: AgentActivityPhase?,
        targetApp: String?,
        summary: String
    ) {
        self.state = state
        self.activity = activity
        self.phase = phase
        self.targetApp = targetApp
        self.summary = summary
    }

    public static let defaultSnapshot = AgentPresenceSnapshot(
        state: .default,
        activity: nil,
        phase: nil,
        targetApp: nil,
        summary: "Ready"
    )

    public static let thinkingSnapshot = AgentPresenceSnapshot(
        state: .thinking,
        activity: .chat,
        phase: .waiting,
        targetApp: nil,
        summary: "Thinking"
    )
}

public enum AgentPresenceReducer {
    public static func reduce(
        _ current: AgentPresenceSnapshot,
        event: AgentActivityEvent
    ) -> AgentPresenceSnapshot {
        let nextState: AgentPresenceState
        switch (event.kind, event.phase) {
        case (.system, .failed):
            nextState = .offline
        case (.approval, .requested), (.approval, .waiting),
             (.computerUse, .requested), (.computerUse, .waiting):
            nextState = .active
        case (.system, .running), (.capture, .running), (.journal, .running),
             (.capture, .paused), (.journal, .paused):
            nextState = .active
        case (.chat, .waiting):
            nextState = .thinking
        case (.chat, .running), (.computerUse, .running):
            nextState = .responding
        case (_, .blocked):
            nextState = .active
        case (_, .completed), (_, .cancelled):
            nextState = .default
        case (_, .failed):
            nextState = .offline
        default:
            nextState = current.state
        }

        return AgentPresenceSnapshot(
            state: nextState,
            activity: event.kind,
            phase: event.phase,
            targetApp: event.targetApp,
            summary: event.persistedSummary
        )
    }
}
