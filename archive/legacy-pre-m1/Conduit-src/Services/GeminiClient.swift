import Foundation

actor GeminiClient {
    private let apiKey: String
    private let baseURL = "https://generativelanguage.googleapis.com/v1beta"
    private var rateLimitService: RateLimitService?

    /// Safety cap to avoid unbounded retry loops even if the backoff service
    /// misbehaves. RateLimitService itself caps at 5 retries internally.
    private let maxRetryAttempts = 6

    init(apiKey: String, rateLimitService: RateLimitService? = nil) {
        self.apiKey = apiKey
        self.rateLimitService = rateLimitService
    }

    func call(prompt: Prompt, model: ModelType, streaming: Bool = true) async throws -> AsyncStream<StreamEvent> {
        if let rateLimitService = rateLimitService {
            let canProceed = await rateLimitService.acquire(key: "gemini", tier: .perMinute(limit: 60))
            if !canProceed {
                throw GeminiError.rateLimited
            }
        }

        let modelName: String
        switch model {
        case .flash: modelName = "gemini-2.0-flash"
        case .pro: modelName = "gemini-2.0-pro"
        }

        let endpoint = "\(baseURL)/models/\(modelName):generateContent?key=\(apiKey)"

        guard let url = URL(string: endpoint) else {
            throw GeminiError.invalidRequest
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

        let requestBody = buildRequestBody(prompt: prompt)
        request.httpBody = try? JSONSerialization.data(withJSONObject: requestBody)

        // Retry loop: on HTTP 429, consult RateLimitService for a backoff delay
        // and retry until we either succeed, exceed the retry budget, or hit
        // a non-retryable error.
        var attempt = 0
        while attempt < maxRetryAttempts {
            attempt += 1

            let (bytes, response) = try await URLSession.shared.bytes(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw NetworkError.connectionFailed
            }

            if httpResponse.statusCode == 429 {
                guard let rateLimitService = rateLimitService else {
                    throw GeminiError.rateLimited
                }
                let delay = await rateLimitService.recordFailure(key: "gemini")
                guard let delay = delay else {
                    // Retry budget exhausted.
                    throw GeminiError.rateLimited
                }
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                continue
            }

            if httpResponse.statusCode != 200 {
                throw GeminiError.modelError("HTTP \(httpResponse.statusCode)")
            }

            if let rateLimitService = rateLimitService {
                await rateLimitService.recordSuccess(key: "gemini")
            }

            return AsyncStream { continuation in
                Task {
                    do {
                        for try await line in bytes.lines {
                            if line.hasPrefix("data: ") {
                                let jsonString = String(line.dropFirst(6))
                                if let event = try? parseSSE(jsonString) {
                                    continuation.yield(event)
                                }
                            }
                        }
                        continuation.yield(.done)
                        continuation.finish()
                    } catch {
                        continuation.yield(.error(.gemini(.modelError(error.localizedDescription))))
                        continuation.finish()
                    }
                }
            }
        }

        // Fell out of the retry loop.
        throw GeminiError.rateLimited
    }

    func generateEmbedding(text: String) async throws -> [Float] {
        let endpoint = "\(baseURL)/models/embedding-001:predict?key=\(apiKey)"

        struct EmbedRequest: Encodable {
            let input: Input
            struct Input: Encodable {
                let text: String
            }
        }

        let body = EmbedRequest(input: EmbedRequest.Input(text: text))

        guard let url = URL(string: endpoint) else {
            throw GeminiError.invalidRequest
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw GeminiError.embeddingFailed
        }

        struct EmbedResponse: Decodable {
            let embedding: Embedding
        }
        struct Embedding: Decodable {
            let values: [Float]
        }

        let result = try JSONDecoder().decode(EmbedResponse.self, from: data)
        return result.embedding.values
    }

    private func buildRequestBody(prompt: Prompt) -> [String: Any] {
        var contents: [[String: Any]] = []

        for block in prompt.contextBlocks {
            contents.append([
                "role": "user",
                "parts": [["text": block.content]]
            ])
        }

        contents.append([
            "role": "user",
            "parts": [["text": prompt.user]]
        ])

        var generationConfig: [String: Any] = [
            "temperature": 0.9,
            "topK": 40,
            "topP": 0.95,
            "maxOutputTokens": 8192
        ]

        var body: [String: Any] = [
            "contents": contents,
            "generationConfig": generationConfig
        ]

        if !prompt.tools.isEmpty {
            body["tools"] = [
                "functionDeclarations": prompt.tools.map { tool -> [String: Any] in
                    var params: [String: Any] = [:]
                    for param in tool.parameters {
                        params[param.name] = [
                            "type": param.type,
                            "description": param.description
                        ]
                    }
                    return [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": [
                            "type": "object",
                            "properties": params
                        ]
                    ]
                }
            ]
        }

        return body
    }

    private func parseSSE(_ jsonString: String) throws -> StreamEvent? {
        guard let data = jsonString.data(using: .utf8) else { return nil }

        struct GeminiResponse: Decodable {
            let candidates: [Candidate]?
            struct Candidate: Decodable {
                let content: Content?
                struct Content: Decodable {
                    let parts: [Part]?
                    struct Part: Decodable {
                        let text: String?
                    }
                }
            }
        }

        let response = try JSONDecoder().decode(GeminiResponse.self, from: data)

        if let text = response.candidates?.first?.content?.parts?.first?.text {
            return .token(text)
        }

        return nil
    }
}
