import Foundation

struct DebugState: Equatable {
    var currentPlan: ExecutionPlanSummary?
    var tokenUsage: TokenUsage?
    var toolCalls: [DebugToolCall] = []
    var currentStep: Int = 0
    
    struct ExecutionPlanSummary: Equatable {
        let model: ModelType
        let maxIterations: Int
        let estimatedTokens: Int
    }
    
    struct TokenUsage: Equatable {
        var systemPrompt: Int
        var recentMessages: Int
        var memory: Int
        var files: Int
        var reserve: Int
        var total: Int { systemPrompt + recentMessages + memory + files + reserve }
    }
    
    struct DebugToolCall: Equatable, Identifiable {
        let id: UUID
        let toolName: String
        let arguments: String
        let status: ToolStatus
        let duration: TimeInterval?
    }
}