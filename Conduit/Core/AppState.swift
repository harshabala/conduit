import Foundation

actor AppState {
    var currentWorkspace: Workspace?
    var workspaces: [Workspace] = []
    var chatState: ChatState
    var memoryState: MemoryState
    var toolState: ToolExecutionState
    var authState: AuthState
    var settings: AppSettings
    var debugState: DebugState

    init() {
        self.chatState = ChatState()
        self.memoryState = MemoryState()
        self.toolState = ToolExecutionState()
        self.authState = AuthState()
        self.settings = AppSettings()
        self.debugState = DebugState()
    }

    func switchWorkspace(_ workspace: Workspace) {
        currentWorkspace = workspace
    }

    func addMessage(_ message: Message) {
        chatState.messages.append(message)
    }

    func addToolCallToLastMessage(_ toolCall: ToolCall) {
        if let lastIndex = chatState.messages.indices.last {
            chatState.messages[lastIndex].toolCalls.append(toolCall)
        } else {
            let message = Message(role: .assistant, toolCalls: [toolCall])
            chatState.messages.append(message)
        }
    }

    func updateToolStatus(_ toolCallId: UUID, status: ToolStatus) {
        if let index = chatState.messages.firstIndex(where: { msg in
            msg.toolCalls.contains(where: { $0.id == toolCallId })
        }) {
            chatState.messages[index].toolCalls = chatState.messages[index].toolCalls.map { tc in
                if tc.id == toolCallId {
                    return ToolCall(id: tc.id, toolName: tc.toolName, arguments: tc.arguments, result: tc.result, status: status)
                }
                return tc
            }
        }
    }

    func updateToolResult(_ toolCallId: UUID, output: ToolOutput, status: ToolStatus) {
        if let index = chatState.messages.firstIndex(where: { msg in
            msg.toolCalls.contains(where: { $0.id == toolCallId })
        }) {
            let resultString = jsonValueToString(output.result)
            let result = ToolResult(output: resultString, success: output.success, error: output.error)
            chatState.messages[index].toolCalls = chatState.messages[index].toolCalls.map { tc in
                if tc.id == toolCallId {
                    return ToolCall(id: tc.id, toolName: tc.toolName, arguments: tc.arguments, result: result, status: status)
                }
                return tc
            }
        }
    }

    private func jsonValueToString(_ value: JSONValue) -> String {
        switch value {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return String(b)
        case .array(let arr): return arr.map { jsonValueToString($0) }.joined(separator: ", ")
        case .object(let obj): return obj.map { "\($0.key): \(jsonValueToString($0.value))" }.joined(separator: ", ")
        case .null: return "null"
        }
    }

    func createWorkspace(name: String) -> Workspace {
        let workspace = Workspace(name: name)
        workspaces.append(workspace)
        return workspace
    }

    func deleteWorkspace(_ workspace: Workspace) {
        workspaces.removeAll { $0.id == workspace.id }
        if currentWorkspace?.id == workspace.id {
            currentWorkspace = nil
        }
    }
    
    func updateDebugPlan(_ plan: DebugState.ExecutionPlanSummary) {
        debugState.currentPlan = plan
    }
    
    func updateDebugTokens(_ usage: DebugState.TokenUsage) {
        debugState.tokenUsage = usage
    }
    
    func addDebugToolCall(_ toolCall: DebugState.DebugToolCall) {
        debugState.toolCalls.append(toolCall)
    }
    
    func updateDebugStep(_ step: Int) {
        debugState.currentStep = step
    }
    
    func resetDebugState() {
        debugState = DebugState()
    }
}

struct ChatState: Equatable {
    var messages: [Message] = []
    var isStreaming: Bool = false
}

struct MemoryState: Equatable {
    var recentMemories: [Memory] = []
    var isIndexing: Bool = false
}

struct ToolExecutionState: Equatable {
    var runningTools: Set<String> = []
    var pendingConfirmations: [UUID] = []
}

struct AuthState: Equatable {
    var type: AuthType = .none
    var driveAuthorized: Bool = false
    var gmailAuthorized: Bool = false
    var calendarAuthorized: Bool = false
}

enum AuthType: Equatable {
    case oauth(userId: String)
    case serviceAccount(email: String)
    case none
}

struct AppSettings: Equatable {
    var hotkeyModifiers: UInt = 0x0D00
    var hotkeyKeyCode: UInt32 = 49
    var defaultModel: ModelType = .flash
    var tokenBudget: Int = 100_000
    var debugModeEnabled: Bool = false
    var showTokenCounts: Bool = true
    var showExecutionPlan: Bool = true
}
