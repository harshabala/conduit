import XCTest
@testable import Conduit

@MainActor
final class MemoryWriteStrategyTests: XCTestCase {
    var strategy: MemoryWriteStrategy!
    
    override func setUp() {
        strategy = MemoryWriteStrategy()
    }
    
    func testExplicitSaveIsStored() async {
        let context = MemoryWriteContext(
            isExplicitSave: true,
            preferredScope: .workspace,
            toolConfidence: nil,
            sourceType: nil
        )
        let decision = await strategy.shouldStore(
            content: "User explicitly saved: I prefer dark mode",
            context: context,
            existingMemories: []
        )
        switch decision {
        case .store:
            break
        default:
            XCTFail("Expected .store for explicit save")
        }
    }
    
    func testOneOffQueryIsNotStored() async {
        let context = MemoryWriteContext(
            isExplicitSave: false,
            preferredScope: .workspace,
            toolConfidence: nil,
            sourceType: nil
        )
        let decision = await strategy.shouldStore(
            content: "What is the capital of France?",
            context: context,
            existingMemories: []
        )
        switch decision {
        case .postpone:
            break
        default:
            XCTFail("Expected .postpone for one-off query")
        }
    }
    
    func testHighConfidenceToolIsStored() async {
        let context = MemoryWriteContext(
            isExplicitSave: false,
            preferredScope: .workspace,
            toolConfidence: 0.9,
            sourceType: .toolResult
        )
        let decision = await strategy.shouldStore(
            content: "The user accessed the engineering wiki today",
            context: context,
            existingMemories: []
        )
        switch decision {
        case .store:
            break
        default:
            XCTFail("Expected .store for high confidence tool")
        }
    }
    
    func testDuplicateIsRejected() async {
        let existingMemory = Memory(
            content: "User prefers dark mode theme",
            workspaceId: nil,
            scope: .workspace
        )
        let context = MemoryWriteContext(
            isExplicitSave: true,
            preferredScope: .workspace,
            toolConfidence: nil,
            sourceType: nil
        )
        let decision = await strategy.shouldStore(
            content: "User prefers dark mode theme",
            context: context,
            existingMemories: [existingMemory]
        )
        switch decision {
        case .reject(let reason):
            XCTAssertEqual(reason, .duplicate)
        default:
            XCTFail("Expected .reject for duplicate memory")
        }
    }
    
    func testCreditCardInContentIsRejected() async {
        let context = MemoryWriteContext(
            isExplicitSave: true,
            preferredScope: .workspace,
            toolConfidence: nil,
            sourceType: nil
        )
        let decision = await strategy.shouldStore(
            content: "Card: 4111-1111-1111-1111",
            context: context,
            existingMemories: []
        )
        switch decision {
        case .reject(let reason):
            XCTAssertEqual(reason, .containsCriticalPII)
        default:
            XCTFail("Expected .reject for credit card content")
        }
    }
}
