import Foundation

actor ToolRegistry {
    private var tools: [String: any Tool] = [:]

    func register(_ tool: any Tool) {
        tools[tool.name] = tool
    }

    func execute(input: ToolInput, workspaceId: UUID?) async throws -> ToolOutput {
        guard let tool = tools[input.toolName] else {
            throw ToolError.toolNotFound
        }
        
        return try await tool.execute(input: input, workspaceId: workspaceId)
    }

    func requestConfirmation(input: ToolInput, workspaceId: UUID?) async -> Bool {
        guard let tool = tools[input.toolName] else {
            return false
        }
        
        return await tool.requestUserConfirmation(input: input, workspaceId: workspaceId)
    }

    func getToolDefinitions() -> [ToolDefinition] {
        return tools.values.map { tool in
            ToolDefinition(
                name: tool.name,
                description: tool.description,
                parameters: tool.parameters
            )
        }
    }

    func getTool(name: String) -> (any Tool)? {
        return tools[name]
    }
}
