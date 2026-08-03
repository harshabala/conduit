import XCTest
@testable import Conduit

@MainActor
final class IntentClassifierTests: XCTestCase {
    var classifier: IntentClassifier!
    
    override func setUp() {
        classifier = IntentClassifier()
    }
    
    func testDriveTaskClassification() async {
        let intent = await classifier.classify(UserInput(text: "List files in Google Drive", workspaceId: nil))
        XCTAssertEqual(intent, .driveTask)
    }
    
    func testGmailTaskClassification() async {
        let intent = await classifier.classify(UserInput(text: "Send an email to john", workspaceId: nil))
        XCTAssertEqual(intent, .gmailTask)
    }
    
    func testCalendarTaskClassification() async {
        let intent = await classifier.classify(UserInput(text: "Schedule a meeting for tomorrow", workspaceId: nil))
        XCTAssertEqual(intent, .calendarTask)
    }
    
    func testFileTaskClassification() async {
        let intent = await classifier.classify(UserInput(text: "Create a new folder", workspaceId: nil))
        XCTAssertEqual(intent, .fileTask)
    }
    
    func testResearchClassification() async {
        let intent = await classifier.classify(UserInput(text: "Look up information about Solana", workspaceId: nil))
        XCTAssertEqual(intent, .research)
    }
    
    func testGeneralQuestionClassification() async {
        let intent = await classifier.classify(UserInput(text: "Hello there", workspaceId: nil))
        XCTAssertEqual(intent, .general)
    }
}
