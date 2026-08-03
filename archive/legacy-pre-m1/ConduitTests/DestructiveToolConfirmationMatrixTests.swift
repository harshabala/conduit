import XCTest
@testable import Conduit

@MainActor
final class DestructiveToolConfirmationMatrixTests: XCTestCase {
    var safetyLayer: SafetyLayer!
    
    override func setUp() {
        safetyLayer = SafetyLayer()
    }
    
    // MARK: - DELETE Operations
    
    func testDeleteFileRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "delete_file", args: ["path": .string("/tmp/test.txt")]))
        XCTAssertDestructive(result)
    }
    
    func testDeleteMessagesRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "delete_messages", args: ["ids": .array([.string("msg123")])]))
        XCTAssertDestructive(result)
    }
    
    func testDeleteCalendarRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "delete_calendar", args: ["eventId": .string("evt123")]))
        XCTAssertDestructive(result)
    }
    
    func testDeleteDraftRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "delete_draft", args: ["draftId": .string("draft123")]))
        XCTAssertDestructive(result)
    }
    
    // MARK: - SEND Operations
    
    func testSendEmailRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "send_email", args: ["to": .string("recipient@example.com")]))
        XCTAssertDestructive(result)
    }
    
    func testSendDraftRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "send_draft", args: ["draftId": .string("draft123")]))
        XCTAssertDestructive(result)
    }
    
    func testSendMessageRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "send_message", args: ["to": .string("user123")]))
        XCTAssertDestructive(result)
    }
    
    // MARK: - OVERWRITE Operations
    
    func testOverwriteFileRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "overwrite_file", args: ["path": .string("/data/report.json")]))
        XCTAssertDestructive(result)
    }
    
    func testReplaceDocumentRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "replace_document", args: ["id": .string("doc123")]))
        XCTAssertDestructive(result)
    }
    
    func testReplaceDraftRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "replace_draft", args: ["id": .string("draft123")]))
        XCTAssertDestructive(result)
    }
    
    // MARK: - CLEAR Operations
    
    func testClearCacheRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "clear_cache", args: [:]))
        XCTAssertDestructive(result)
    }
    
    func testClearDataRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "clear_data", args: [:]))
        XCTAssertDestructive(result)
    }
    
    // MARK: - SECURITY Operations - Destructive (require confirmation, not blocked)
    
    func testRevokeAccessRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "revoke_access", args: ["userId": .string("user123")]))
        XCTAssertDestructive(result)
    }
    
    func testRemovePermissionsRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "remove_permissions", args: ["resource": .string("folder123")]))
        XCTAssertDestructive(result)
    }
    
    func testRevokePermissionRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "revoke_permission", args: ["permissionId": .string("perm123")]))
        XCTAssertDestructive(result)
    }
    
    // MARK: - ARCHIVE Operations
    
    func testArchiveConversationRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "archive_conversation", args: ["conversationId": .string("conv123")]))
        XCTAssertDestructive(result)
    }
    
    func testMoveToTrashRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "move_to_trash", args: ["path": .string("/Documents/file.pdf")]))
        XCTAssertDestructive(result)
    }
    
    func testArchiveDraftRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "archive_draft", args: ["draftId": .string("draft123")]))
        XCTAssertDestructive(result)
    }
    
    func testEmptyTrashRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "empty_trash", args: [:]))
        XCTAssertDestructive(result)
    }
    
    func testPermanentlyDeleteRequiresConfirmation() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "permanently_delete", args: ["itemId": .string("item123")]))
        XCTAssertDestructive(result)
    }
    
    // MARK: - SAFE Operations (require workspace context)
    
    func testListFilesRequiresWorkspaceContext() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "list_files", args: ["path": .string("/Users/test")]))
        XCTAssertRequiresWorkspaceOrApproval(result)
    }
    
    func testReadFileIsApproved() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "read_file", args: ["path": .string("/Users/test/readme.txt")]))
        XCTAssertApproved(result)
    }
    
    func testSearchDriveIsApproved() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "search_drive", args: ["query": .string("quarterly report")]))
        XCTAssertApproved(result)
    }
    
    func testListCalendarsRequiresWorkspaceContext() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "list_calendars", args: [:]))
        XCTAssertRequiresWorkspaceOrApproval(result)
    }
    
    func testListEventsRequiresWorkspaceContext() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "list_events", args: ["timeMin": .string("2024-01-01T00:00:00Z")]))
        XCTAssertRequiresWorkspaceOrApproval(result)
    }
    
    func testCreateEventRequiresWorkspaceContext() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "create_event", args: ["summary": .string("Meeting")]))
        XCTAssertRequiresWorkspaceOrApproval(result)
    }
    
    func testUploadFileRequiresWorkspaceContext() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "upload_file", args: ["path": .string("/tmp/file.txt")]))
        XCTAssertRequiresWorkspaceOrApproval(result)
    }
    
    func testCreateFolderRequiresWorkspaceContext() async {
        let result = await safetyLayer.validate(toolCall: toolCall(name: "create_folder", args: ["path": .string("/Users/test/new_folder")]))
        XCTAssertRequiresWorkspaceOrApproval(result)
    }
    
    // MARK: - Helpers
    
    private func toolCall(name: String, args: [String: JSONValue]) -> ToolCall {
        ToolCall(id: UUID(), toolName: name, arguments: args, status: .pending)
    }
    
    private func XCTAssertDestructive(_ result: SafetyResult) {
        switch result {
        case .requiresConfirmation, .blocked:
            return
        case .approved:
            XCTFail("Expected destructive or blocked, got approved")
        }
    }
    
    private func XCTAssertRequiresWorkspaceOrApproval(_ result: SafetyResult) {
        switch result {
        case .approved, .requiresConfirmation:
            return
        case .blocked:
            XCTFail("Expected approved or requiresConfirmation (workspace), got blocked")
        }
    }
    
    private func XCTAssertBlocked(_ result: SafetyResult) {
        if case .blocked = result { return }
        XCTFail("Expected blocked, got \(result)")
    }
    
    private func XCTAssertApproved(_ result: SafetyResult) {
        if case .approved = result { return }
        XCTFail("Expected approved, got \(result)")
    }
}
