import Foundation
import ConduitCore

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

actor RuntimeClient {
    private let session: URLSession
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
        return try JSONDecoder().decode(RuntimeHealth.self, from: data)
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
        urlRequest.httpBody = try JSONEncoder().encode(request)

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

    private func applyAuth(_ request: inout URLRequest) {
        guard !authToken.isEmpty else { return }
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        request.setValue(authToken, forHTTPHeaderField: "X-Conduit-Token")
    }
}
