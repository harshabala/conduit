import Foundation

struct ToolCall: Identifiable, Equatable, Codable {
    let id: UUID
    let toolName: String
    let arguments: [String: JSONValue]
    var result: ToolResult?
    var status: ToolStatus

    init(id: UUID = UUID(), toolName: String, arguments: [String: JSONValue] = [:], status: ToolStatus = .pending) {
        self.id = id
        self.toolName = toolName
        self.arguments = arguments
        self.status = status
    }
    
    init(id: UUID = UUID(), toolName: String, arguments: [String: JSONValue] = [:], result: ToolResult? = nil, status: ToolStatus = .pending) {
        self.id = id
        self.toolName = toolName
        self.arguments = arguments
        self.result = result
        self.status = status
    }
}

enum ToolStatus: Equatable, Codable {
    case pending
    case running
    case completed
    case failed
}

struct ToolResult: Equatable, Codable {
    let output: String
    let success: Bool
    let error: String?
}

enum JSONValue: Codable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null
}