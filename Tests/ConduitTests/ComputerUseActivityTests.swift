import XCTest
import ConduitCore

final class ComputerUseActivityTests: XCTestCase {
    func testLifecycleAllowsApprovalStartAndCompletion() throws {
        var phase = try ComputerUseLifecycle.transition(.requested, to: .previewed)
        phase = try ComputerUseLifecycle.transition(phase, to: .approved)
        phase = try ComputerUseLifecycle.transition(phase, to: .started)
        phase = try ComputerUseLifecycle.transition(phase, to: .completed)
        XCTAssertEqual(phase, .completed)
    }

    func testTargetChangeAndSecureFieldBlock() {
        XCTAssertEqual(
            ComputerUseSafety.evaluate(ComputerUseSafetyContext(approvalBound: true, targetMatches: false)),
            .blocked(.targetChanged)
        )
        XCTAssertEqual(
            ComputerUseSafety.evaluate(ComputerUseSafetyContext(approvalBound: true, secureFieldActive: true)),
            .blocked(.secureField)
        )
        XCTAssertEqual(
            ComputerUseSafety.evaluate(ComputerUseSafetyContext(approvalBound: true, hardBlocked: true)),
            .blocked(.hardBlocked)
        )
        XCTAssertEqual(
            ComputerUseSafety.evaluate(ComputerUseSafetyContext(approvalBound: true, tccDialogActive: true)),
            .blocked(.tccDialog)
        )
    }

    func testPromptPolicyHardBlocksConsequentialActions() {
        XCTAssertEqual(
            ComputerUsePromptPolicy.hardBlockReason(for: "Delete the selected records"),
            .hardBlocked
        )
        XCTAssertEqual(
            ComputerUsePromptPolicy.hardBlockReason(for: "Open the calendar and find Friday"),
            nil
        )
    }

    func testActivityProjectionNeverIncludesRawPrompt() {
        let event = ComputerUseRunEvent(
            runID: "cu_test",
            phase: .started,
            sessionID: "ses_test",
            promptHash: "hash-only",
            targetApp: "Safari",
            summary: "Started api_key=sk-1234567890"
        )

        let activity = event.activityEvent

        XCTAssertEqual(activity.source, .computerUse)
        XCTAssertEqual(activity.phase, .running)
        XCTAssertEqual(activity.targetApp, "Safari")
        XCTAssertFalse(activity.persistedSummary.contains("sk-1234567890"))
        XCTAssertFalse(activity.persistedSummary.contains("hash-only"))
    }

    func testInvalidLifecycleTransitionIsRejected() {
        XCTAssertThrowsError(try ComputerUseLifecycle.transition(.completed, to: .started)) { error in
            XCTAssertEqual(
                error as? ComputerUseLifecycleError,
                .invalidTransition(from: .completed, to: .started)
            )
        }
    }
}
