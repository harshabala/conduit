import Foundation

protocol Tool {
    var name: String { get }
    var description: String { get }
    var parameters: [ToolParameter] { get }
    var requiresConfirmation: Bool { get }
    
    func execute(input: ToolInput, workspaceId: UUID?) async throws -> ToolOutput
    func requestUserConfirmation(input: ToolInput, workspaceId: UUID?) async -> Bool
}

extension Tool {
    var requiresConfirmation: Bool { false }
    
    func requestUserConfirmation(input: ToolInput, workspaceId: UUID?) async -> Bool {
        return true
    }
}

struct ToolInput: Codable, Equatable {
    let toolName: String
    let arguments: [String: JSONValue]
    let workspaceId: UUID?

    init(toolName: String, arguments: [String: JSONValue] = [:], workspaceId: UUID? = nil) {
        self.toolName = toolName
        self.arguments = arguments
        self.workspaceId = workspaceId
    }
}

struct ToolOutput: Codable, Equatable {
    let toolName: String
    let result: JSONValue
    let success: Bool
    let error: String?
    let confidence: Float?
    let tokenCount: Int

    init(toolName: String, result: JSONValue, success: Bool, error: String? = nil, confidence: Float? = nil, tokenCount: Int = 0) {
        self.toolName = toolName
        self.result = result
        self.success = success
        self.error = error
        self.confidence = confidence
        self.tokenCount = tokenCount
    }

    static func success(toolName: String, result: JSONValue) -> ToolOutput {
        return ToolOutput(toolName: toolName, result: result, success: true)
    }

    static func failure(toolName: String, error: String) -> ToolOutput {
        return ToolOutput(toolName: toolName, result: .null, success: false, error: error)
    }
}
