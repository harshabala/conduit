import XCTest
import ConduitCore

final class WorkJournalPolicyTests: XCTestCase {
    func testCaptureLifecycle() throws {
        var state: JournalCaptureState = .off
        state = try WorkJournalPolicy.transition(state, command: .enable)
        XCTAssertEqual(state, .armed)
        state = try WorkJournalPolicy.transition(state, command: .start)
        XCTAssertEqual(state, .capturing)
        state = try WorkJournalPolicy.transition(state, command: .pause)
        XCTAssertEqual(state, .paused)
        state = try WorkJournalPolicy.transition(state, command: .resume)
        XCTAssertEqual(state, .capturing)
        state = try WorkJournalPolicy.transition(state, command: .end)
        XCTAssertEqual(state, .ended)
    }

    func testInvalidTransitionsDoNotAdvanceState() {
        XCTAssertThrowsError(try WorkJournalPolicy.transition(.off, command: .pause)) { error in
            XCTAssertEqual(
                error as? JournalPolicyError,
                .invalidTransition(from: .off, command: .pause)
            )
        }
        XCTAssertThrowsError(try WorkJournalPolicy.transition(.capturing, command: .enable))
        XCTAssertThrowsError(try WorkJournalPolicy.transition(.capturing, command: .disable))
    }

    func testProtectedContextsProduceVisibleGaps() {
        let secure = JournalCaptureContext(state: .capturing, secureFieldActive: true)
        let excluded = JournalCaptureContext(state: .capturing, isExcluded: true)
        let tccDialog = JournalCaptureContext(state: .capturing, isTCCDialog: true)
        let paused = JournalCaptureContext(state: .paused)
        let targetChanged = JournalCaptureContext(state: .capturing, targetBundleMatchesFocus: false)

        XCTAssertEqual(WorkJournalPolicy.frameDecision(secure), .gap(.secureField))
        XCTAssertEqual(WorkJournalPolicy.frameDecision(excluded), .gap(.excludedApp))
        XCTAssertEqual(WorkJournalPolicy.frameDecision(tccDialog), .gap(.tccDialog))
        XCTAssertEqual(WorkJournalPolicy.frameDecision(paused), .gap(.paused))
        XCTAssertEqual(WorkJournalPolicy.frameDecision(targetChanged), .gap(.targetChanged))
    }

    func testEventRedactsAndBoundsPersistedFields() {
        let event = JournalEvent(
            source: .screenCapture,
            kind: .screenshot,
            appName: "Sensitive\nApp",
            summary: String(repeating: "api_key=sk-1234567890 ", count: 40)
        )

        XCTAssertEqual(event.appName, "Sensitive App")
        XCTAssertFalse(event.summary.contains("sk-1234567890"))
        XCTAssertLessThanOrEqual(event.summary.count, 500)
    }
}
