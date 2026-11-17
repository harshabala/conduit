import Foundation
import ConduitCore

// MARK: - Super DTOs

struct SuperStatusDTO: Decodable {
    let protocolVersion: String?
    let superFlag: Bool?
    let hermes: HermesStatusDTO?
    let cua: CUAStatusDTO?
    let dayflow: DayflowMetaDTO?
    let vendor: VendorDTO?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case superFlag = "super"
        case hermes, cua, dayflow, vendor
    }
}

struct HermesStatusDTO: Decodable {
    let installed: Bool?
    let path: String?
    let version: String?
    let detail: String?
}

struct CUAStatusDTO: Decodable {
    let installed: Bool?
    let path: String?
    let hermesStatus: String?

    enum CodingKeys: String, CodingKey {
        case installed, path
        case hermesStatus = "hermes_status"
    }
}

struct DayflowMetaDTO: Decodable {
    let dbExists: Bool?
    let dbPath: String?
    let vendorPath: String?

    enum CodingKeys: String, CodingKey {
        case dbExists = "db_exists"
        case dbPath = "db_path"
        case vendorPath = "vendor_path"
    }
}

struct VendorDTO: Decodable {
    let hermesAgent: String?
    let dayflow: String?
    let cua: String?
    let forks: [String: String]?

    enum CodingKeys: String, CodingKey {
        case hermesAgent = "hermes_agent"
        case dayflow, cua, forks
    }
}

struct DayflowTimelineDTO: Decodable {
    let ok: Bool?
    let path: String?
    let message: String?
    let cards: [DayflowCardDTO]?
}

struct DayflowCardDTO: Decodable, Identifiable {
    var id: Int { cardId ?? UUID().hashValue }
    let cardId: Int?
    let day: String?
    let start: String?
    let end: String?
    let title: String?
    let summary: String?
    let category: String?

    enum CodingKeys: String, CodingKey {
        case cardId = "id"
        case day, start, end, title, summary, category
    }
}

// MARK: - Errors

enum RuntimeClientError: LocalizedError {
    case invalidURL
    case unhealthy
    case unauthorized
    case http(Int, String)
    case streamFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid runtime URL"
        case .unhealthy: return "Runtime sidecar is not healthy"
        case .unauthorized: return "Sidecar rejected auth token"
        case .http(let code, let body): return "Runtime HTTP \(code): \(ConduitLog.redact(body))"
        case .streamFailed(let msg): return ConduitLog.redact(msg)
        }
    }
}

// MARK: - Unified loopback HTTP client

/// Single actor for sidecar loopback HTTP: health, SSE chat, and Super REST.
actor SidecarHTTPClient {
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private(set) var baseURL: URL
    private var authToken: String = ""

    init(port: Int) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config)
    }

    func updatePort(_ port: Int) {
        baseURL = URL(string: "http://127.0.0.1:\(port)")!
    }

    func setAuthToken(_ token: String) {
        authToken = token
    }

    private func applyAuth(_ request: inout URLRequest) {
        guard !authToken.isEmpty else { return }
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.setValue(authToken, forHTTPHeaderField: "X-Conduit-Token")
    }

    // MARK: Runtime (health + SSE)

    func health() async throws -> RuntimeHealth {
        let url = baseURL.appendingPathComponent("health")
        var req = URLRequest(url: url)
        applyAuth(&req)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw RuntimeClientError.unhealthy
        }
        if http.statusCode == 401 {
            throw RuntimeClientError.unauthorized
        }
        guard http.statusCode == 200 else {
            throw RuntimeClientError.unhealthy
        }
        return try decoder.decode(RuntimeHealth.self, from: data)
    }

    func streamMessage(
        request: MessageRequestDTO,
        onEvent: @escaping @Sendable (RuntimeSSEEvent) -> Void
    ) async throws {
        let url = baseURL.appendingPathComponent("v1/message")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        applyAuth(&urlRequest)
        urlRequest.httpBody = try encoder.encode(request)

        let (bytes, response) = try await session.bytes(for: urlRequest)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 {
                throw RuntimeClientError.unauthorized
            }
            if !(200...299).contains(http.statusCode) {
                var errorBody = ""
                for try await line in bytes.lines {
                    errorBody += line
                    if errorBody.count > 500 { break }
                }
                throw RuntimeClientError.http(http.statusCode, errorBody)
            }
        }

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix(":") { continue }
            if trimmed.hasPrefix("data:") || trimmed.hasPrefix("{") {
                let event = RuntimeSSEParser.parse(dataLine: trimmed)
                onEvent(event)
                if case .done = event { break }
                if case .runtimeError = event { break }
            }
        }
    }

    // MARK: Super REST

    /// Dedicated Super status contract (`GET /v1/super/status`). The sidecar caches engine
    /// probes for 30 s; `refresh` bypasses the cache (explicit user Refresh).
    func superStatus(refresh: Bool = false) async throws -> SuperStatusDTO {
        let data = try await data(path: refresh ? "/v1/super/status?refresh=1" : "/v1/super/status")
        return try decoder.decode(SuperStatusDTO.self, from: data)
    }

    func dayflowTimeline() async throws -> DayflowTimelineDTO {
        let data = try await data(path: "/v1/super/dayflow")
        return try decoder.decode(DayflowTimelineDTO.self, from: data)
    }

    func installCUA() async throws -> [String: Any] {
        let data = try await post(path: "/v1/super/cua/install", body: [:])
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func hermesChat(prompt: String, computerUse: Bool) async throws -> String {
        let body: [String: Any] = [
            "prompt": prompt,
            "computer_use": computerUse
        ]
        let data = try await post(path: "/v1/super/hermes/chat", body: body)
        if let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (obj["text"] as? String) ?? (obj["error"] as? String) ?? "No response"
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: Goals

    func goalInbox() async throws -> [InboxItemDTO] {
        let data = try await data(path: "/v1/goals/inbox")
        return try decoder.decode(GoalInboxResponse.self, from: data).items
    }

    func createGoal(body: [String: Any]) async throws {
        _ = try await post(path: "/v1/goals", body: body)
    }

    /// `body` carries `decision` plus `approval_ref`/`fingerprint` (approve) or `answer`.
    func resolveGoalStep(goalID: String, stepID: String, body: [String: Any]) async throws {
        _ = try await post(path: "/v1/goals/\(goalID)/steps/\(stepID)/resolve", body: body)
    }

    // MARK: Private HTTP helpers (custom session)

    private func data(path: String) async throws -> Data {
        let full = URL(string: baseURL.absoluteString + path)!
        var req = URLRequest(url: full)
        applyAuth(&req)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw RuntimeClientError.unhealthy
        }
        if http.statusCode == 401 {
            throw RuntimeClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw RuntimeClientError.http(http.statusCode, msg)
        }
        return data
    }

    private func post(path: String, body: [String: Any]) async throws -> Data {
        let full = URL(string: baseURL.absoluteString + path)!
        var req = URLRequest(url: full)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(&req)
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 600
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw RuntimeClientError.unhealthy
        }
        if http.statusCode == 401 {
            throw RuntimeClientError.unauthorized
        }
        if !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw RuntimeClientError.http(http.statusCode, msg)
        }
        return data
    }
}
