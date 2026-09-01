import Foundation

public struct RuntimeHealth: Decodable, Sendable {
    public let protocolVersion: String
    public let status: String
    public let sidecarVersion: String
    public let providers: [String]
    /// Process identity echoed from spawn env `CONDUIT_SIDECAR_NONCE` (anti-hijack).
    public let nonce: String?

    public enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case status
        case sidecarVersion = "sidecar_version"
        case providers
        case nonce
    }
}

public struct ProviderListResponse: Decodable, Sendable {
    public let identities: [ProviderIdentityDTO]
}

public struct ProviderIdentityDTO: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let provider: String
    public let model: String
    public let configured: Bool
}

public struct ChatTurnDTO: Encodable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct MessageRequestDTO: Encodable, Sendable {
    public let protocolVersion: String
    public let sessionId: String
    public let objectiveId: String?
    public let identityId: String
    public let messages: [ChatTurnDTO]
    public let credentials: CredentialsDTO
    public let engine: String?
    public let computerUse: Bool?
    public let runID: String?

    public enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case sessionId = "session_id"
        case objectiveId = "objective_id"
        case identityId = "identity_id"
        case messages
        case credentials
        case engine
        case computerUse = "computer_use"
        case runID = "run_id"
    }

    public init(
        protocolVersion: String,
        sessionId: String,
        objectiveId: String?,
        identityId: String,
        messages: [ChatTurnDTO],
        credentials: CredentialsDTO,
        engine: String? = nil,
        computerUse: Bool? = nil,
        runID: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.sessionId = sessionId
        self.objectiveId = objectiveId
        self.identityId = identityId
        self.messages = messages
        self.credentials = credentials
        self.engine = engine
        self.computerUse = computerUse
        self.runID = runID
    }
}

public struct CredentialsDTO: Encodable, Sendable {
    public let openaiApiKey: String?
    public let openaiBaseUrl: String?
    public let openaiModel: String?
    public let geminiApiKey: String?
    public let geminiModel: String?

    public enum CodingKeys: String, CodingKey {
        case openaiApiKey = "openai_api_key"
        case openaiBaseUrl = "openai_base_url"
        case openaiModel = "openai_model"
        case geminiApiKey = "gemini_api_key"
        case geminiModel = "gemini_model"
    }

    public init(
        openaiApiKey: String?,
        openaiBaseUrl: String?,
        openaiModel: String?,
        geminiApiKey: String?,
        geminiModel: String?
    ) {
        self.openaiApiKey = openaiApiKey
        self.openaiBaseUrl = openaiBaseUrl
        self.openaiModel = openaiModel
        self.geminiApiKey = geminiApiKey
        self.geminiModel = geminiModel
    }
}

public struct RuntimeSSETermination: Equatable, Sendable {
    public let runID: String?
    public let status: String
    public let confirmed: Bool
    public let retryable: Bool
    public let message: String

    public init(
        runID: String?,
        status: String,
        confirmed: Bool,
        retryable: Bool,
        message: String
    ) {
        self.runID = runID
        self.status = status
        self.confirmed = confirmed
        self.retryable = retryable
        self.message = message
    }
}

public enum RuntimeSSEEvent: Sendable {
    case assistantDelta(String)
    case assistantCompleted(String)
    case runtimeError(
        code: String,
        message: String,
        termination: RuntimeSSETermination?
    )
    case done
    case unknown
    case malformed(String)
}

public enum RuntimeSSEParseResult: Sendable {
    case ignored
    case event(RuntimeSSEEvent)
}

/// Delivers stream events in the same order they are received and waits for each
/// consumer application before allowing the next event through.
public struct RuntimeSSEOrderedDelivery: Sendable {
    private let onEvent: @Sendable (RuntimeSSEEvent) async -> Void

    public init(_ onEvent: @escaping @Sendable (RuntimeSSEEvent) async -> Void) {
        self.onEvent = onEvent
    }

    public func deliver(_ event: RuntimeSSEEvent) async {
        await onEvent(event)
    }
}

public enum RuntimeSSEStreamDecision: Equatable, Sendable {
    case continueReading
    case completed
    case failedBeforeDone
    case runtimeFailed(
        code: String,
        message: String,
        termination: RuntimeSSETermination?
    )
    case malformedFrame(String)
}

/// Tracks the protocol-level terminal event independently from transport EOF.
/// A stream is successful only after the sidecar sends an explicit `done` event.
public struct RuntimeSSEStreamTracker: Sendable {
    public private(set) var didReceiveDone = false

    public init() {}

    public mutating func consume(_ event: RuntimeSSEEvent) -> RuntimeSSEStreamDecision {
        guard !didReceiveDone else { return .completed }
        switch event {
        case .done:
            didReceiveDone = true
            return .completed
        case .runtimeError(let code, let message, let termination):
            return .runtimeFailed(
                code: code,
                message: message,
                termination: termination
            )
        case .malformed(let reason):
            return .malformedFrame(reason)
        default:
            return .continueReading
        }
    }

    public func endOfStream() -> RuntimeSSEStreamDecision {
        didReceiveDone ? .completed : .failedBeforeDone
    }
}

public enum RuntimeLifecyclePolicy {
    public enum HealthLoopAction: Equatable, Sendable {
        case wait
        case restart
    }

    public static func shouldStart(
        startupInFlight: Bool,
        processRunning: Bool,
        statusIsReady: Bool
    ) -> Bool {
        !startupInFlight && !(processRunning && statusIsReady)
    }

    public static func acceptsCallback(
        generation: UInt64,
        currentGeneration: UInt64,
        taskCancelled: Bool
    ) -> Bool {
        !taskCancelled && generation == currentGeneration
    }

    public static func healthLoopAction(
        isStreaming: Bool,
        healthSucceeded: Bool
    ) -> HealthLoopAction {
        guard !isStreaming, !healthSucceeded else { return .wait }
        return .restart
    }
}

public enum HermesCancellationPhase: Equatable, Sendable {
    case running
    case cancelling
    case pending
    case terminationFailed
    case confirmed
}

public struct HermesCancellationOwnershipState: Equatable, Sendable {
    public let runID: String
    public let generation: UInt64
    public private(set) var phase: HermesCancellationPhase

    public init(
        runID: String,
        generation: UInt64,
        phase: HermesCancellationPhase
    ) {
        self.runID = runID
        self.generation = generation
        self.phase = phase
    }

    public var shouldRetainOwnership: Bool {
        phase != .confirmed
    }

    public var canRetry: Bool {
        phase == .pending || phase == .terminationFailed
    }

    public var permitsOwnedSidecarShutdown: Bool {
        phase == .confirmed
    }

    @discardableResult
    public mutating func requestRetry() -> Bool {
        guard canRetry else { return false }
        phase = .cancelling
        return true
    }

    @discardableResult
    public mutating func requestCancellation() -> Bool {
        guard phase != .confirmed else { return false }
        phase = .cancelling
        return true
    }

    @discardableResult
    public mutating func applyExecutionTerminationFailure(
        runID: String,
        generation: UInt64,
        currentGeneration: UInt64
    ) -> Bool {
        applyExecutionCleanupResult(
            runID: runID,
            status: "termination_failed",
            confirmed: false,
            generation: generation,
            currentGeneration: currentGeneration
        )
    }

    @discardableResult
    public mutating func applyExecutionCleanupResult(
        runID: String,
        status: String?,
        confirmed: Bool?,
        generation: UInt64,
        currentGeneration: UInt64
    ) -> Bool {
        guard accepts(
            runID: runID,
            generation: generation,
            currentGeneration: currentGeneration
        ) else { return false }
        if confirmed == true {
            phase = .confirmed
        } else if status == "pending" {
            phase = .pending
        } else {
            phase = .terminationFailed
        }
        return true
    }

    @discardableResult
    public mutating func applyCancellationResult(
        runID: String?,
        status: String,
        confirmed: Bool,
        generation: UInt64,
        currentGeneration: UInt64
    ) -> Bool {
        guard let runID,
              accepts(
                runID: runID,
                generation: generation,
                currentGeneration: currentGeneration
              ) else { return false }
        if confirmed {
            phase = .confirmed
        } else if status == "pending" {
            phase = .pending
        } else {
            phase = .terminationFailed
        }
        return true
    }

    private func accepts(
        runID: String,
        generation: UInt64,
        currentGeneration: UInt64
    ) -> Bool {
        self.runID == runID
            && self.generation == generation
            && generation == currentGeneration
    }
}

public enum HermesOwnedSidecarLifecycleIntent: Equatable, Sendable {
    case restart
    case quit
}

public enum HermesOwnedSidecarShutdownDecision: Equatable, Sendable {
    case proceed
    case deferForRetry
}

public enum HermesOwnedSidecarShutdownPolicy {
    public static func decision(
        for intent: HermesOwnedSidecarLifecycleIntent,
        owners: [HermesCancellationOwnershipState]
    ) -> HermesOwnedSidecarShutdownDecision {
        _ = intent
        return owners.allSatisfy(\.permitsOwnedSidecarShutdown)
            ? .proceed
            : .deferForRetry
    }
}

public enum RuntimeChatRetryPolicy {
    public static func shouldAppendUserMessage(
        submittedPrompt: String,
        retryPrompt: String?,
        hasRetryUserMessage: Bool
    ) -> Bool {
        !(hasRetryUserMessage && retryPrompt == submittedPrompt)
    }
}

public enum HermesReadiness: Equatable, Sendable {
    case unknown
    case ready(version: String?)
    case unavailable(detail: String)
    case checkFailed(detail: String)

    public var isUsable: Bool {
        if case .ready = self { return true }
        return false
    }

    public var detail: String {
        switch self {
        case .unknown:
            return "Checking Hermes availability…"
        case .ready(let version):
            if let version {
                return "Hermes \(version) is ready"
            }
            return "Hermes is ready"
        case .unavailable(let detail), .checkFailed(let detail):
            return detail
        }
    }

    public static func fromStatus(
        installed: Bool?,
        version: String?,
        detail: String?
    ) -> HermesReadiness {
        guard installed == true else {
            return .unavailable(
                detail: detail ?? "Hermes is not installed. Install it to use Full agent."
            )
        }
        guard let version else {
            return .unavailable(
                detail: detail ?? "Hermes version could not be verified."
            )
        }
        let usableVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !usableVersion.isEmpty else {
            return .unavailable(
                detail: detail ?? "Hermes version could not be verified."
            )
        }
        return .ready(version: usableVersion)
    }
}

public enum RuntimeSSEParser {
    public static func parse(line: String) -> RuntimeSSEParseResult {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .ignored }
        guard !trimmed.hasPrefix(":") else { return .ignored }

        let knownNonDataFields = ["event", "id", "retry"]
        if knownNonDataFields.contains(where: { field in
            trimmed == field || trimmed.hasPrefix("\(field):")
        }) {
            return .ignored
        }

        let payload: String
        if trimmed == "data" {
            payload = ""
        } else if trimmed.hasPrefix("data:") {
            payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        } else {
            return .event(.malformed("Unexpected SSE field"))
        }

        guard !payload.isEmpty else {
            return .event(.malformed("SSE data frame is empty"))
        }
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data),
              let obj = json as? [String: Any],
              let type = obj["type"] as? String,
              !type.isEmpty else {
            return .event(.malformed("SSE data frame is not a typed JSON object"))
        }

        let body = obj["payload"] as? [String: Any]
        switch type {
        case "assistant.delta":
            guard let text = body?["text"] as? String else {
                return .event(.malformed("assistant.delta payload is missing text"))
            }
            return .event(.assistantDelta(text))
        case "assistant.completed":
            guard let text = body?["text"] as? String else {
                return .event(.malformed("assistant.completed payload is missing text"))
            }
            return .event(.assistantCompleted(text))
        case "runtime.error":
            guard let code = body?["code"] as? String,
                  let message = body?["message"] as? String else {
                return .event(.malformed("runtime.error payload is incomplete"))
            }
            let terminationKeys = ["status", "confirmed", "retryable"]
            let hasTermination = terminationKeys.contains { body?[$0] != nil }
            let termination: RuntimeSSETermination?
            if hasTermination {
                guard let status = body?["status"] as? String,
                      let confirmed = body?["confirmed"] as? Bool,
                      let retryable = body?["retryable"] as? Bool else {
                    return .event(.malformed("runtime.error termination payload is incomplete"))
                }
                termination = RuntimeSSETermination(
                    runID: body?["run_id"] as? String,
                    status: status,
                    confirmed: confirmed,
                    retryable: retryable,
                    message: message
                )
            } else {
                termination = nil
            }
            return .event(
                .runtimeError(
                    code: code,
                    message: message,
                    termination: termination
                )
            )
        case "done":
            return .event(.done)
        default:
            // Valid extension events are forward-compatible even when this client
            // does not understand their type yet.
            return .event(.unknown)
        }
    }

    public static func parse(dataLine: String) -> RuntimeSSEEvent {
        switch parse(line: dataLine) {
        case .ignored:
            return .unknown
        case .event(let event):
            return event
        }
    }
}
