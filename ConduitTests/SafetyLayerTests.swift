import XCTest
@testable import Conduit

@MainActor
final class SafetyLayerTests: XCTestCase {
    var safetyLayer: SafetyLayer!
    
    override func setUp() {
        safetyLayer = SafetyLayer()
    }
    
    func testSafeToolIsApproved() async {
        let toolCall = ToolCall(
            id: UUID(),
            toolName: "list_files",
            arguments: ["path": .string("/Users/test"), "workspaceId": .string(UUID().uuidString)],
            result: nil,
            status: .pending
        )
        let result = await safetyLayer.validate(toolCall: toolCall)
        XCTAssertEqual(result, .approved)
    }
    
    func testDeleteToolRequiresConfirmation() async {
        let toolCall = ToolCall(
            id: UUID(),
            toolName: "delete_file",
            arguments: ["path": .string("/Users/test/file.txt")],
            result: nil,
            status: .pending
        )
        let result = await safetyLayer.validate(toolCall: toolCall)
        if case .requiresConfirmation = result {
            // expected
        } else {
            XCTFail("Expected .requiresConfirmation for destructive tool")
        }
    }
    
    func testSendEmailRequiresConfirmation() async {
        let toolCall = ToolCall(
            id: UUID(),
            toolName: "send_email",
            arguments: ["to": .string("test@example.com")],
            result: nil,
            status: .pending
        )
        let result = await safetyLayer.validate(toolCall: toolCall)
        if case .requiresConfirmation = result {
            // expected
        } else {
            XCTFail("Expected .requiresConfirmation for send_email")
        }
    }
    
    func testPathTraversalIsBlocked() async {
        let toolCall = ToolCall(
            id: UUID(),
            toolName: "read_file",
            arguments: ["path": .string("/Users/test/../../../etc/passwd")],
            result: nil,
            status: .pending
        )
        let result = await safetyLayer.validate(toolCall: toolCall)
        if case .blocked = result {
            // expected
        } else {
            XCTFail("Expected .blocked for path traversal")
        }
    }
    
    func testMassDeletionRequiresConfirmation() async {
        let toolCall = ToolCall(
            id: UUID(),
            toolName: "delete_files",
            arguments: ["count": .int(100)],
            result: nil,
            status: .pending
        )
        let result = await safetyLayer.validate(toolCall: toolCall)
        if case .requiresConfirmation = result {
            // expected - mass deletion is destructive, not blocked
        } else {
            XCTFail("Expected .requiresConfirmation for mass deletion")
        }
    }
}
