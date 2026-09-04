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

struct HermesCancellationResultDTO: Decodable, Equatable, Sendable {
    let runID: String?
    let status: String
    let confirmed: Bool
    let retryable: Bool
    let message: String

    enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case status, confirmed, retryable, message
    }
}

private struct HermesChatResultDTO: Decodable {
    let ok: Bool?
    let text: String?
    let stderr: String?
    let error: String?
    let message: String?
    let termination: HermesCancellationResultDTO?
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
    case runtime(code: String, message: String)
    case interrupted
    case malformedStream(String)
    case streamFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid runtime URL"
        case .unhealthy: return "Runtime sidecar is not healthy"
        case .unauthorized: return "Sidecar rejected auth token"
        case .http(let code, let body): return "Runtime HTTP \(code): \(ConduitLog.redact(body))"
        case .runtime(let code, let message):
            return "Runtime error (\(code)): \(ConduitLog.redact(message))"
        case .interrupted: return "Stream ended before an explicit terminal event"
        case .malformedStream(let message): return ConduitLog.redact(message)
        case .streamFailed(let msg): return ConduitLog.redact(msg)
        }
    }
}

struct HermesExecutionTerminationError: LocalizedError, Sendable {
    let result: HermesCancellationResultDTO
    let executionMessage: String

    init(
        result: HermesCancellationResultDTO,
        executionMessage: String? = nil
    ) {
        self.result = result
        let message = executionMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let message, !message.isEmpty {
            self.executionMessage = message
        } else {
            self.executionMessage = result.message
        }
    }

    var errorDescription: String? {
        executionMessage
    }
}

enum HermesChatResponsePolicy {
    static func output(data: Data, statusCode: Int) throws -> String {
        let decoded = try? JSONDecoder().decode(HermesChatResultDTO.self, from: data)
        if let termination = decoded?.termination,
           !termination.confirmed || !(200...299).contains(statusCode) {
            let executionMessage = [
                decoded?.message,
                decoded?.stderr,
                decoded?.text,
                decoded?.error,
            ]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            throw HermesExecutionTerminationError(
                result: termination,
                executionMessage: executionMessage
            )
        }
        guard (200...299).contains(statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(statusCode)"
            throw RuntimeClientError.http(statusCode, message)
        }
        return decoded?.text
            ?? decoded?.error
            ?? String(data: data, encoding: .utf8)
            ?? "No response"
    }
}

enum SidecarTransportCancellationPolicy {
    static func isCancellation(taskCancelled: Bool, error: Error) -> Bool {
        taskCancelled || (error as? URLError)?.code == .cancelled
    }
}

/// Owns one bounded, idempotent sidecar cancellation request. The nonisolated
/// entry point is safe to call from Swift task cancellation handlers.
actor HermesRunCancellation {
    private let pendingRetryDelaysNanoseconds: [UInt64]
    private let cancelOperation: @Sendable () async throws -> HermesCancellationResultDTO
    private var cancellationTask: Task<HermesCancellationResultDTO, Error>?
    private var cancellationTaskID: UInt64 = 0
    private var confirmedResult: HermesCancellationResultDTO?

    init(
        pendingRetryDelaysNanoseconds: [UInt64] = [150_000_000, 350_000_000, 750_000_000],
        cancelOperation: @escaping @Sendable () async throws -> HermesCancellationResultDTO
    ) {
        self.pendingRetryDelaysNanoseconds = pendingRetryDelaysNanoseconds
        self.cancelOperation = cancelOperation
    }

    func cancelAndWait() async throws -> HermesCancellationResultDTO {
        if let confirmedResult {
            return confirmedResult
        }
        startCancellationIfNeeded()
        guard let cancellationTask else {
            throw RuntimeClientError.streamFailed("Hermes cancellation did not start")
        }
        let taskID = cancellationTaskID

        do {
            let result = try await cancellationTask.value
            if cancellationTaskID == taskID {
                self.cancellationTask = nil
            }
            if result.confirmed {
                confirmedResult = result
            }
            return result
        } catch {
            if cancellationTaskID == taskID {
                self.cancellationTask = nil
            }
            throw error
        }
    }

    private func startCancellationIfNeeded() {
        guard cancellationTask == nil, confirmedResult == nil else { return }
        let operation = cancelOperation
        let retryDelays = pendingRetryDelaysNanoseconds
        cancellationTaskID &+= 1
        cancellationTask = Task {
            var result = try await operation()
            for delay in retryDelays where !result.confirmed && result.status == "pending" {
                if delay > 0 {
                    try await Task.sleep(nanoseconds: delay)
                }
                result = try await operation()
            }
            return result
        }
    }

    private func beginCancellation() {
        startCancellationIfNeeded()
    }

    nonisolated func requestCancellation() {
        Task {
            await beginCancellation()
        }
    }
}

// MARK: - Unified loopback HTTP client

/// Single actor for sidecar loopback HTTP: health, SSE chat, and Super REST.
actor SidecarHTTPClient {
    private let session: URLSession
    private(set) var baseURL: URL
    private var authToken: String = ""
    private var configurationGeneration: UInt64 = 0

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

    func configure(port: Int, authToken: String, generation: UInt64) {
        guard generation >= configurationGeneration else { return }
        configurationGeneration = generation
        baseURL = URL(string: "http://127.0.0.1:\(port)")!
        self.authToken = authToken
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
        return try JSONDecoder().decode(RuntimeHealth.self, from: data)
    }

    func streamMessage(
        request: MessageRequestDTO,
        onEvent: @escaping @Sendable (RuntimeSSEEvent) async -> Void
    ) async throws {
        do {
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
            } else {
                throw RuntimeClientError.unhealthy
            }

            var tracker = RuntimeSSEStreamTracker()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let event: RuntimeSSEEvent
                switch RuntimeSSEParser.parse(line: line) {
                case .ignored:
                    continue
                case .event(let parsedEvent):
                    event = parsedEvent
                }
                await onEvent(event)
                switch tracker.consume(event) {
                case .continueReading:
                    continue
                case .completed:
                    return
                case .runtimeFailed(let code, let message, let termination):
                    if let termination {
                        throw HermesExecutionTerminationError(
                            result: HermesCancellationResultDTO(
                                runID: termination.runID,
                                status: termination.status,
                                confirmed: termination.confirmed,
                                retryable: termination.retryable,
                                message: termination.message
                            ),
                            executionMessage: message
                        )
                    }
                    switch code {
                    case "malformed_stream":
                        throw RuntimeClientError.malformedStream(message)
                    case "incomplete_stream":
                        throw RuntimeClientError.interrupted
                    default:
                        throw RuntimeClientError.runtime(code: code, message: message)
                    }
                case .malformedFrame(let reason):
                    throw RuntimeClientError.malformedStream(reason)
                case .failedBeforeDone:
                    throw RuntimeClientError.interrupted
                }
            }

            if case .failedBeforeDone = tracker.endOfStream() {
                throw RuntimeClientError.interrupted
            }
        } catch {
            if SidecarTransportCancellationPolicy.isCancellation(
                taskCancelled: Task.isCancelled,
                error: error
            ) {
                throw CancellationError()
            }
            throw error
        }
    }

    // MARK: Super REST

    /// Dedicated Super status contract only (`GET /v1/super/status`).
    /// Health may still embed a nested `super` blob for probes; Super UI does not use it.
    func superStatus() async throws -> SuperStatusDTO {
        let data = try await data(path: "/v1/super/status")
        return try JSONDecoder().decode(SuperStatusDTO.self, from: data)
    }

    func dayflowTimeline() async throws -> DayflowTimelineDTO {
        let data = try await data(path: "/v1/super/dayflow")
        return try JSONDecoder().decode(DayflowTimelineDTO.self, from: data)
    }

    func installCUA() async throws -> [String: Any] {
        let data = try await post(path: "/v1/super/cua/install", body: [:])
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func hermesChat(prompt: String, computerUse: Bool, runID: String) async throws -> String {
        let body: [String: Any] = [
            "prompt": prompt,
            "computer_use": computerUse,
            "run_id": runID
        ]
        do {
            let (data, response) = try await postResponse(
                path: "/v1/super/hermes/chat",
                body: body,
                timeoutInterval: 600
            )
            return try HermesChatResponsePolicy.output(
                data: data,
                statusCode: response.statusCode
            )
        } catch {
            if SidecarTransportCancellationPolicy.isCancellation(
                taskCancelled: Task.isCancelled,
                error: error
            ) {
                throw CancellationError()
            }
            throw error
        }
    }

    func cancelHermesRun(runID: String) async throws -> HermesCancellationResultDTO {
        let data = try await post(
            path: "/v1/super/hermes/cancel",
            body: ["run_id": runID],
            timeoutInterval: 7
        )
        return try JSONDecoder().decode(HermesCancellationResultDTO.self, from: data)
    }

    func cancelProviderRun(runID: String) async throws -> HermesCancellationResultDTO {
        let data = try await post(
            path: "/v1/cancel",
            body: ["run_id": runID],
            timeoutInterval: 7
        )
        return try JSONDecoder().decode(HermesCancellationResultDTO.self, from: data)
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

    private func post(
        path: String,
        body: [String: Any],
        timeoutInterval: TimeInterval = 600
    ) async throws -> Data {
        let (data, response) = try await postResponse(
            path: path,
            body: body,
            timeoutInterval: timeoutInterval
        )
        if !(200...299).contains(response.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(response.statusCode)"
            throw RuntimeClientError.http(response.statusCode, msg)
        }
        return data
    }

    private func postResponse(
        path: String,
        body: [String: Any],
        timeoutInterval: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        let full = URL(string: baseURL.absoluteString + path)!
        var req = URLRequest(url: full)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(&req)
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = timeoutInterval
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw RuntimeClientError.unhealthy
        }
        if http.statusCode == 401 {
            throw RuntimeClientError.unauthorized
        }
        return (data, http)
    }
}
