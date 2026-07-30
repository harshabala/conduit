import XCTest
@testable import Conduit

final class ContextOrchestratorIntegrationTests: XCTestCase {
    
    func testIntentClassifierRoutesCorrectly() async {
        let classifier = IntentClassifier()
        
        let gmailIntent = await classifier.classify(UserInput(text: "Send an email to John", workspaceId: nil))
        XCTAssertEqual(gmailIntent, .gmailTask)
        
        let calendarIntent = await classifier.classify(UserInput(text: "Schedule a meeting for tomorrow", workspaceId: nil))
        XCTAssertEqual(calendarIntent, .calendarTask)
        
        let fileIntent = await classifier.classify(UserInput(text: "Read the README file", workspaceId: nil))
        XCTAssertEqual(fileIntent, .fileTask)
    }
    
    func testIntentClassifierReturnsGeneralForUnknown() async {
        let classifier = IntentClassifier()
        
        let generalIntent = await classifier.classify(UserInput(text: "Hello how are you", workspaceId: nil))
        XCTAssertEqual(generalIntent, .general)
    }
    
    func testIntentClassifierDetectsResearch() async {
        let classifier = IntentClassifier()
        
        let researchIntent = await classifier.classify(UserInput(text: "What is the capital of France?", workspaceId: nil))
        XCTAssertEqual(researchIntent, .research)
    }
    
    func testIntentClassifierFileTaskTakesPrecedence() async {
        let classifier = IntentClassifier()
        
        let fileIntent = await classifier.classify(UserInput(text: "Show me files in my Drive folder", workspaceId: nil))
        XCTAssertEqual(fileIntent, .fileTask)
        
        let workflowIntent = await classifier.classify(UserInput(text: "Automate my workflow process", workspaceId: nil))
        XCTAssertEqual(workflowIntent, .workflow)
    }
    
    func testExecutionPlanModelSelection() {
        let planComplex = ExecutionPlan(model: .pro, workspaceId: nil)
        XCTAssertEqual(planComplex.model, .pro)
        
        let planSimple = ExecutionPlan(model: .flash, workspaceId: nil)
        XCTAssertEqual(planSimple.model, .flash)
    }
    
    func testExecutionPlanDefaults() {
        let plan = ExecutionPlan()
        XCTAssertEqual(plan.model, .flash)
        XCTAssertEqual(plan.maxIterations, 5)
        XCTAssertTrue(plan.terminationConditions.contains(.noToolCall))
        XCTAssertTrue(plan.terminationConditions.contains(.maxIterations))
    }
    
    func testStreamEventTypes() {
        let tokenEvent = StreamEvent.token("hello")
        let thinkingEvent = StreamEvent.thinking("Thinking...")
        let doneEvent = StreamEvent.done
        
        let toolCall = ToolCall(id: UUID(), toolName: "test_tool", arguments: [:], status: .pending)
        let toolCallEvent = StreamEvent.toolCall(toolCall)
        let toolResultEvent = StreamEvent.toolResult(UUID(), ToolOutput(toolName: "test", result: .null, success: true))
        
        XCTAssertEqual(tokenEvent, StreamEvent.token("hello"))
        XCTAssertEqual(thinkingEvent, StreamEvent.thinking("Thinking..."))
        XCTAssertEqual(doneEvent, StreamEvent.done)
        
        let toolCall2 = ToolCall(id: toolCall.id, toolName: "test_tool", arguments: [:], status: .pending)
        XCTAssertEqual(toolCallEvent, StreamEvent.toolCall(toolCall2))
    }
    
    func testStreamEventConfirmationRequired() {
        let toolCall = ToolCall(id: UUID(), toolName: "delete_file", arguments: ["path": .string("/test.txt")], status: .pending)
        let reason = "Test reason"
        let event = StreamEvent.confirmationRequired(toolCall, reason: reason)
        
        if case .confirmationRequired(let tc, let r) = event {
            XCTAssertEqual(tc.toolName, "delete_file")
            XCTAssertEqual(r, reason)
        } else {
            XCTFail("Expected confirmationRequired event")
        }
    }
    
    func testStreamEventBlocked() {
        let toolCall = ToolCall(id: UUID(), toolName: "dangerous_tool", arguments: [:], status: .pending)
        let reason = "Blocked for safety"
        let event = StreamEvent.blocked(toolCall, reason: reason)
        
        if case .blocked(let tc, let r) = event {
            XCTAssertEqual(tc.toolName, "dangerous_tool")
            XCTAssertEqual(r, reason)
        } else {
            XCTFail("Expected blocked event")
        }
    }
    
    func testContextAssemblerWithFullPrompt() {
        let assembler = ContextAssembler(maxTokens: 100_000)
        let workspaceId = UUID()
        let memories = [
            Memory(id: UUID(), content: "User prefers dark mode", embedding: nil, workspaceId: workspaceId, scope: .workspace),
            Memory(id: UUID(), content: "User works on macOS", embedding: nil, workspaceId: workspaceId, scope: .workspace)
        ]
        
        let context = assembler.assemble(
            systemPrompt: "You are Conduit, an AI assistant.",
            recentMessages: [
                Message(role: .user, parts: [.text("What is my preferred theme?")])
            ],
            memories: memories,
            files: [],
            workspaceId: workspaceId
        )
        
        XCTAssertFalse(context.fullPrompt.isEmpty)
        XCTAssertTrue(context.fullPrompt.contains("Conduit"))
        XCTAssertTrue(context.memoryBlocks.contains { $0.content.contains("dark mode") })
    }
    
    func testContextAssemblerTokenBudget() {
        let assembler = ContextAssembler(maxTokens: 100_000)
        let workspaceId = UUID()
        
        let context = assembler.assemble(
            systemPrompt: "You are Conduit.",
            recentMessages: [],
            memories: [],
            files: [],
            workspaceId: workspaceId
        )
        
        XCTAssertEqual(context.tokenBudget.systemPercent, 0.10)
        XCTAssertEqual(context.tokenBudget.messagesPercent, 0.30)
        XCTAssertEqual(context.tokenBudget.memoryPercent, 0.20)
        XCTAssertEqual(context.tokenBudget.filesPercent, 0.30)
        XCTAssertEqual(context.tokenBudget.reservePercent, 0.10)
    }
    
    func testContextAssemblerUtilization() {
        let assembler = ContextAssembler(maxTokens: 100_000)
        let workspaceId = UUID()
        
        let context = assembler.assemble(
            systemPrompt: "You are Conduit, an AI assistant.",
            recentMessages: [],
            memories: [
                Memory(id: UUID(), content: "Short memory", embedding: nil, workspaceId: workspaceId, scope: .workspace)
            ],
            files: [],
            workspaceId: workspaceId
        )
        
        XCTAssertGreaterThanOrEqual(context.utilization, 0.0)
        XCTAssertLessThanOrEqual(context.utilization, 1.0)
    }
    
    func testMemoryScopeFiltering() {
        let assembler = ContextAssembler(maxTokens: 100_000)
        let workspaceId = UUID()
        let memories = [
            Memory(id: UUID(), content: "Workspace memory", embedding: nil, workspaceId: workspaceId, scope: .workspace),
            Memory(id: UUID(), content: "Global memory", embedding: nil, workspaceId: nil, scope: .global),
            Memory(id: UUID(), content: "Different workspace", embedding: nil, workspaceId: UUID(), scope: .workspace)
        ]
        
        let context = assembler.assemble(
            systemPrompt: "Test",
            recentMessages: [],
            memories: memories,
            files: [],
            workspaceId: workspaceId
        )
        
        XCTAssertTrue(context.memoryBlocks.contains { $0.content.contains("Workspace memory") })
        XCTAssertTrue(context.memoryBlocks.contains { $0.content.contains("Global memory") })
        XCTAssertFalse(context.memoryBlocks.contains { $0.content.contains("Different workspace") })
    }
    
    func testToolCallEquatable() {
        let id = UUID()
        let args: [String: JSONValue] = ["key": .string("value")]
        
        let toolCall1 = ToolCall(id: id, toolName: "test_tool", arguments: args, status: .pending)
        let toolCall2 = ToolCall(id: id, toolName: "test_tool", arguments: args, status: .pending)
        
        XCTAssertEqual(toolCall1, toolCall2)
    }
    
    func testToolCallDifferentIdsAreNotEqual() {
        let args: [String: JSONValue] = [:]
        
        let toolCall1 = ToolCall(id: UUID(), toolName: "test_tool", arguments: args, status: .pending)
        let toolCall2 = ToolCall(id: UUID(), toolName: "test_tool", arguments: args, status: .pending)
        
        XCTAssertNotEqual(toolCall1, toolCall2)
    }
    
    func testModelTypeMaxTokens() {
        XCTAssertEqual(ModelType.flash.maxTokens, 1_000_000)
        XCTAssertEqual(ModelType.pro.maxTokens, 2_000_000)
    }
    
    func testSafetyResultEquatable() {
        let result1: SafetyResult = .approved
        let result2: SafetyResult = .approved
        XCTAssertEqual(result1, result2)
        
        let reason1 = BlockingReason(title: "Test", description: "Desc", affectedResources: [])
        let reason2 = BlockingReason(title: "Test", description: "Desc", affectedResources: [])
        let confirmResult1 = SafetyResult.requiresConfirmation(reason1)
        let confirmResult2 = SafetyResult.requiresConfirmation(reason2)
        XCTAssertEqual(confirmResult1, confirmResult2)
    }
}
