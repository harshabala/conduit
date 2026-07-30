import XCTest
@testable import Conduit

final class ContextAssemblerTests: XCTestCase {
    var assembler: ContextAssembler!
    
    override func setUp() {
        assembler = ContextAssembler(maxTokens: 100_000)
    }
    
    func testEmptyContext() {
        let workspaceId = UUID()
        let context = assembler.assemble(
            systemPrompt: "You are a helpful assistant.",
            recentMessages: [],
            memories: [],
            files: [],
            workspaceId: workspaceId
        )
        XCTAssertGreaterThanOrEqual(context.totalTokens, 0)
        XCTAssertLessThanOrEqual(context.utilization, 1.0)
    }
    
    func testBudgetAllocation() {
        let context = assembler.assemble(
            systemPrompt: String(repeating: "x", count: 4000),
            recentMessages: [Message(role: .user, parts: [.text(String(repeating: "y", count: 4000))])],
            memories: [],
            files: [],
            workspaceId: UUID()
        )
        XCTAssertGreaterThan(context.totalTokens, 0)
        XCTAssertLessThanOrEqual(context.totalTokens, assembler.maxTokens)
    }
    
    func testReserveEnforcement() {
        let longContent = String(repeating: "a", count: 50_000)
        let workspaceId = UUID()
        let context = assembler.assemble(
            systemPrompt: longContent,
            recentMessages: [Message(role: .user, parts: [.text(longContent)])],
            memories: (0..<10).map { _ in Memory(content: longContent, workspaceId: workspaceId, scope: .workspace) },
            files: [FileContext(id: UUID(), path: "/test", content: longContent, workspaceId: workspaceId)],
            workspaceId: workspaceId
        )
        XCTAssertLessThanOrEqual(Double(context.totalTokens), Double(assembler.maxTokens) * 0.95)
    }
    
    func testMemoryLimitEnforced() {
        let workspaceId = UUID()
        let memories = (0..<10).map { i in
            Memory(content: "Memory \(i): " + String(repeating: "x", count: 500), workspaceId: workspaceId, scope: .workspace)
        }
        let context = assembler.assemble(
            systemPrompt: "System",
            recentMessages: [],
            memories: memories,
            files: [],
            workspaceId: workspaceId
        )
        XCTAssertLessThanOrEqual(context.memoryBlocks.count, 5)
    }
    
    func testFileChunkLimitEnforced() {
        let longFile = String(repeating: "content ", count: 10_000)
        let workspaceId = UUID()
        let files = [FileContext(id: UUID(), path: "/large", content: longFile, workspaceId: workspaceId)]
        let context = assembler.assemble(
            systemPrompt: "System",
            recentMessages: [],
            memories: [],
            files: files,
            workspaceId: workspaceId
        )
        for block in context.fileBlocks {
            XCTAssertLessThanOrEqual(block.tokens, 2500)
        }
    }
}
