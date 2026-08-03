import Foundation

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

actor SuperClient {
    private let session = URLSession.shared
    var baseURL: URL
    private var authToken: String = ""

    init(port: Int = 8742) {
        baseURL = URL(string: "http://127.0.0.1:\(port)")!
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

    func superStatus() async throws -> SuperStatusDTO {
        // Prefer nested super from health, else dedicated endpoint
        if let healthData = try? await data(path: "/health"),
           let obj = try? JSONSerialization.jsonObject(with: healthData) as? [String: Any],
           let superObj = obj["super"],
           let superData = try? JSONSerialization.data(withJSONObject: superObj) {
            return try JSONDecoder().decode(SuperStatusDTO.self, from: superData)
        }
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

    /// Authenticated GET helper used by Super UI.
    func dataPublic(path: String) async throws -> Data {
        try await data(path: path)
    }

    private func data(path: String) async throws -> Data {
        let full = URL(string: baseURL.absoluteString + path)!
        var req = URLRequest(url: full)
        applyAuth(&req)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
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
            throw URLError(.badServerResponse)
        }
        if !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "SuperClient", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return data
    }
}
