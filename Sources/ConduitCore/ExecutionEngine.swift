import Foundation

public protocol ExecutionEngine: Sendable {
    var id: String { get }
    func readiness() async -> EngineReadiness
    func start(_ request: EngineRequest) -> AsyncStream<EngineEvent>
    func cancel(runID: UUID) async -> CancellationResult
}

public enum EngineReadiness: Equatable, Sendable {
    case ready
    case unavailable(String)
}

public enum EngineCapability: String, Codable, Hashable, Sendable {
    case computerUse
}

public struct EngineRequest: Sendable {
    public let objectiveID: String?
    public let runID: UUID
    public let sessionID: String
    public let identityID: String
    public let conversationTurns: [ChatTurnDTO]
    public let contextDigest: String
    public let requestedCapabilities: Set<EngineCapability>
    public let approvalDigest: String?
    public let providerConfigurationReference: String

    public init(
        objectiveID: String?,
        runID: UUID,
        sessionID: String,
        identityID: String,
        conversationTurns: [ChatTurnDTO],
        contextDigest: String,
        requestedCapabilities: Set<EngineCapability> = [],
        approvalDigest: String? = nil,
        providerConfigurationReference: String
    ) {
        self.objectiveID = objectiveID
        self.runID = runID
        self.sessionID = sessionID
        self.identityID = identityID
        self.conversationTurns = conversationTurns
        self.contextDigest = contextDigest
        self.requestedCapabilities = requestedCapabilities
        self.approvalDigest = approvalDigest
        self.providerConfigurationReference = providerConfigurationReference
    }
}

public enum EngineContextDigest {
    /// Stable digest for the already-bounded context pack. This is an integrity
    /// identifier, not a cryptographic secret or authorization primitive.
    public static func make(from context: String?) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (context ?? "").utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }
}

public struct InterruptedEngineRequest: Equatable, Sendable {
    public let prompt: String
    public let contextDigest: String

    public init(prompt: String, contextDigest: String) {
        self.prompt = prompt
        self.contextDigest = contextDigest
    }
}

public enum EngineRunState: String, Codable, Sendable {
    case idle
    case preparing
    case thinking
    case responding
    case awaitingApproval
    case cancelling
    case cancelled
    case completed
    case failed

    public var isActive: Bool {
        switch self {
        case .preparing, .thinking, .responding, .awaitingApproval, .cancelling:
            return true
        case .idle, .cancelled, .completed, .failed:
            return false
        }
    }
}

public struct CancellationResult: Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case confirmedStopped
        case alreadyExited
        case pending
        case terminationFailed
        case notFound
    }

    public let status: Status
    public let message: String?
    public let retryable: Bool

    public init(status: Status, message: String? = nil, retryable: Bool = false) {
        self.status = status
        self.message = message
        self.retryable = retryable
    }

    public static let confirmedStopped = CancellationResult(status: .confirmedStopped)
    public static let alreadyExited = CancellationResult(status: .alreadyExited)
    public static let pending = CancellationResult(status: .pending, retryable: true)
    public static let terminationFailed = CancellationResult(
        status: .terminationFailed,
        retryable: true
    )
    public static let notFound = CancellationResult(
        status: .notFound,
        message: "The provider no longer has this run.",
        retryable: false
    )

    public var isConfirmed: Bool {
        status == .confirmedStopped || status == .alreadyExited
    }
}

public enum EngineFailure: Equatable, Sendable {
    case interrupted
    case transport(String)
    case provider(code: String, message: String)
    case malformedStream(String)

    public var message: String {
        switch self {
        case .interrupted:
            return "The run was interrupted before completion."
        case .transport(let message), .malformedStream(let message):
            return message
        case .provider(_, let message):
            return message
        }
    }
}

public struct ApprovalRequirement: Sendable, Equatable {
    public let digest: String
    public let actionKind: String
    public let targetSummary: String
    public let riskSummary: String

    public init(
        digest: String,
        actionKind: String,
        targetSummary: String,
        riskSummary: String
    ) {
        self.digest = digest
        self.actionKind = actionKind
        self.targetSummary = targetSummary
        self.riskSummary = riskSummary
    }
}

public struct ActionProgress: Sendable, Equatable {
    public let completedUnits: Int
    public let totalUnits: Int?
    public let summary: String

    public init(completedUnits: Int, totalUnits: Int?, summary: String) {
        self.completedUnits = completedUnits
        self.totalUnits = totalUnits
        self.summary = summary
    }
}

public enum EngineEvent: Sendable, Equatable {
    case preparing
    case thinking
    case contentDelta(String)
    case contentCompleted(String)
    case approvalRequired(ApprovalRequirement)
    case actionProgress(ActionProgress)
    case completed
    case failed(EngineFailure)
    case cancelling
    case cancelled(CancellationResult)

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed:
            return true
        case .cancelled(let result):
            return result.isConfirmed
        case .preparing, .thinking, .contentDelta, .contentCompleted,
             .approvalRequired, .actionProgress, .cancelling:
            return false
        }
    }
}

public enum EngineRunStateMachineError: Error, Equatable, Sendable {
    case invalidTransition(from: EngineRunState, event: EngineEvent)
}

public struct EngineRunStateMachine: Sendable {
    public private(set) var state: EngineRunState

    public init(initial: EngineRunState = .idle) {
        state = initial
    }

    public mutating func consume(_ event: EngineEvent) throws {
        guard let nextState = Self.nextState(from: state, event: event) else {
            throw EngineRunStateMachineError.invalidTransition(from: state, event: event)
        }
        state = nextState
    }

    private static func nextState(
        from state: EngineRunState,
        event: EngineEvent
    ) -> EngineRunState? {
        switch (state, event) {
        case (.idle, .preparing):
            return .preparing
        case (.preparing, .thinking):
            return .thinking
        case (.thinking, .contentDelta), (.thinking, .contentCompleted):
            return .responding
        case (.responding, .contentDelta), (.responding, .contentCompleted):
            return .responding
        case (.responding, .approvalRequired):
            return .awaitingApproval
        case (.awaitingApproval, .actionProgress):
            return .awaitingApproval
        case (.responding, .completed), (.awaitingApproval, .completed):
            return .completed
        case (.preparing, .failed), (.thinking, .failed),
             (.responding, .failed), (.awaitingApproval, .failed),
             (.cancelling, .failed):
            return .failed
        case (.preparing, .cancelling), (.thinking, .cancelling),
             (.responding, .cancelling), (.awaitingApproval, .cancelling),
             (.failed, .cancelling):
            return .cancelling
        case (.cancelling, .cancelled(let result)) where result.isConfirmed:
            return .cancelled
        default:
            return nil
        }
    }
}

public struct EngineEventTracker: Sendable {
    private var terminalEvent: EngineEvent?

    public init() {}

    public mutating func consume(_ event: EngineEvent) {
        guard terminalEvent == nil, event.isTerminal else { return }
        terminalEvent = event
    }

    public func endOfStream() -> EngineEvent {
        terminalEvent ?? .failed(.interrupted)
    }
}
