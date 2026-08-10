import XCTest
import ConduitCore

final class AgentActivityTests: XCTestCase {
    func testWaitingChatMapsToThinking() {
        let event = AgentActivityEvent(
            source: .runtime,
            kind: .chat,
            phase: .waiting,
            sessionID: "ses_test",
            objectiveID: nil,
            summary: "Waiting"
        )

        XCTAssertEqual(
            AgentPresenceReducer.reduce(.defaultSnapshot, event: event).state,
            .thinking
        )
    }

    func testRunningChatMapsToResponding() {
        let event = AgentActivityEvent(
            source: .runtime,
            kind: .chat,
            phase: .running,
            sessionID: "ses_test",
            objectiveID: nil,
            summary: "Streaming"
        )

        XCTAssertEqual(
            AgentPresenceReducer.reduce(.thinkingSnapshot, event: event).state,
            .responding
        )
    }

    func testApprovalMapsToActive() {
        let event = AgentActivityEvent(
            source: .approval,
            kind: .approval,
            phase: .requested,
            sessionID: "ses_test",
            objectiveID: nil,
            summary: "Approval needed"
        )

        XCTAssertEqual(
            AgentPresenceReducer.reduce(.defaultSnapshot, event: event).state,
            .active
        )
    }

    func testComputerUseRequestMapsToActive() {
        let event = AgentActivityEvent(
            source: .computerUse,
            kind: .computerUse,
            phase: .requested,
            sessionID: "ses_test",
            objectiveID: nil,
            summary: "Computer use approval needed"
        )

        XCTAssertEqual(
            AgentPresenceReducer.reduce(.defaultSnapshot, event: event).state,
            .active
        )
    }

    func testSystemFailureMapsToOffline() {
        let event = AgentActivityEvent(
            source: .system,
            kind: .system,
            phase: .failed,
            sessionID: "ses_test",
            objectiveID: nil,
            summary: "Runtime unavailable"
        )

        XCTAssertEqual(
            AgentPresenceReducer.reduce(.defaultSnapshot, event: event).state,
            .offline
        )
    }

    func testPersistedSummaryIsRedactedAndBounded() {
        let event = AgentActivityEvent(
            source: .runtime,
            kind: .chat,
            phase: .completed,
            sessionID: "ses_test",
            objectiveID: nil,
            summary: String(repeating: "api_key=sk-1234567890 ", count: 40)
        )

        XCTAssertFalse(event.persistedSummary.contains("sk-1234567890"))
        XCTAssertLessThanOrEqual(event.persistedSummary.count, 500)
    }
}
