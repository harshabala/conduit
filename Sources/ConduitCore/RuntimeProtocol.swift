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
    public let runId: String?

    public enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case sessionId = "session_id"
        case objectiveId = "objective_id"
        case identityId = "identity_id"
        case messages
        case credentials
        case engine
        case computerUse = "computer_use"
        case runId = "run_id"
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
        runId: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.sessionId = sessionId
        self.objectiveId = objectiveId
        self.identityId = identityId
        self.messages = messages
        self.credentials = credentials
        self.engine = engine
        self.computerUse = computerUse
        self.runId = runId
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
    case agentEvent(ComputerUseRunEvent)
    case done
    case unknown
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
        case "agent.event":
            guard let phaseRaw = body["phase"] as? String,
                  let phase = ComputerUseRunPhase(rawValue: phaseRaw) else {
                return .unknown
            }
            return .agentEvent(ComputerUseRunEvent(
                runID: body["run_id"] as? String ?? "cu_unknown",
                phase: phase,
                sessionID: body["session_id"] as? String ?? "session_unknown",
                objectiveID: body["objective_id"] as? String,
                promptHash: body["prompt_hash"] as? String,
                targetApp: body["target_app"] as? String,
                summary: body["summary"] as? String ?? "Computer use update",
                revocationReason: (body["revocation_reason"] as? String)
                    .flatMap(ComputerUseRevocationReason.init(rawValue:))
            ))
        case "done":
            return .done
        default:
            return .unknown
        }
    }
}
