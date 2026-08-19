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

    public enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case sessionId = "session_id"
        case objectiveId = "objective_id"
        case identityId = "identity_id"
        case messages
        case credentials
        case engine
        case computerUse = "computer_use"
    }

    public init(
        protocolVersion: String,
        sessionId: String,
        objectiveId: String?,
        identityId: String,
        messages: [ChatTurnDTO],
        credentials: CredentialsDTO,
        engine: String? = nil,
        computerUse: Bool? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.sessionId = sessionId
        self.objectiveId = objectiveId
        self.identityId = identityId
        self.messages = messages
        self.credentials = credentials
        self.engine = engine
        self.computerUse = computerUse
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

public enum RuntimeSSEEvent: Sendable {
    case assistantDelta(String)
    case assistantCompleted(String)
    case runtimeError(code: String, message: String)
    case done
    case unknown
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
    case runtimeFailed(code: String, message: String)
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
        case .runtimeError(let code, let message):
            return .runtimeFailed(code: code, message: message)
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
    public static func parse(dataLine: String) -> RuntimeSSEEvent {
        let payload = dataLine.hasPrefix("data:")
            ? String(dataLine.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            : dataLine.trimmingCharacters(in: .whitespaces)
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            return .unknown
        }
        let body = obj["payload"] as? [String: Any] ?? [:]
        switch type {
        case "assistant.delta":
            return .assistantDelta(body["text"] as? String ?? "")
        case "assistant.completed":
            return .assistantCompleted(body["text"] as? String ?? "")
        case "runtime.error":
            return .runtimeError(
                code: body["code"] as? String ?? "error",
                message: body["message"] as? String ?? "Unknown error"
            )
        case "done":
            return .done
        default:
            return .unknown
        }
    }
}
