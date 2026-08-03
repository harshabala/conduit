import Foundation

struct ExecutionPlan: Equatable {
    let model: ModelType
    let steps: [ExecutionStep]
    let maxIterations: Int
    let terminationConditions: [TerminationCondition]
    let workspaceId: UUID?

    init(model: ModelType = .flash, workspaceId: UUID? = nil) {
        self.model = model
        self.steps = []
        self.maxIterations = 5
        self.terminationConditions = [.noToolCall, .maxIterations]
        self.workspaceId = workspaceId
    }
}

enum ExecutionStep: Equatable {
    case llm(prompt: Prompt)
    case tool(toolName: String, input: ToolInput)
    case condition(Condition)
    case replan(reason: String)
    case terminate

    static func == (lhs: ExecutionStep, rhs: ExecutionStep) -> Bool {
        switch (lhs, rhs) {
        case (.llm(let p1), .llm(let p2)):
            return p1 == p2
        case (.tool(let n1, let i1), .tool(let n2, let i2)):
            return n1 == n2 && i1 == i2
        case (.condition(let c1), .condition(let c2)):
            return c1 == c2
        case (.replan(let r1), .replan(let r2)):
            return r1 == r2
        case (.terminate, .terminate):
            return true
        default:
            return false
        }
    }
}

struct Condition: Equatable {
    let type: ConditionType
    let threshold: Float?
}

enum ConditionType: Equatable {
    case confidenceBelow
    case maxIterationsReached
    case userRequested
}

enum TerminationCondition: Equatable {
    case noToolCall
    case confidenceReached(threshold: Float)
    case maxIterations
    case userRequested
}

enum ModelType: String, Codable, Equatable {
    case flash
    case pro

    var maxTokens: Int {
        switch self {
        case .flash: return 1_000_000
        case .pro: return 2_000_000
        }
    }
}