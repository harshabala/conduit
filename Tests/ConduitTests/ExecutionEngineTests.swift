import Foundation
import XCTest
import ConduitCore
@testable import Conduit

final class ExecutionEngineTests: XCTestCase {
    func testAllowedResponseTransitionsReachCompletedOnlyAfterTerminalEvent() throws {
        var machine = EngineRunStateMachine()

        try machine.consume(.preparing)
        XCTAssertEqual(machine.state, .preparing)
        try machine.consume(.thinking)
        XCTAssertEqual(machine.state, .thinking)
        try machine.consume(.contentDelta("Hello"))
        XCTAssertEqual(machine.state, .responding)
        try machine.consume(.contentCompleted("Hello there"))
        XCTAssertEqual(machine.state, .responding)
        try machine.consume(.completed)
        XCTAssertEqual(machine.state, .completed)
    }

    func testApprovalAndActionProgressFollowTheApprovedPath() throws {
        var machine = EngineRunStateMachine(initial: .responding)
        let requirement = ApprovalRequirement(
            digest: "approval-digest",
            actionKind: "computer-use",
            targetSummary: "Selected window",
            riskSummary: "May change external state"
        )
        let progress = ActionProgress(
            completedUnits: 1,
            totalUnits: 3,
            summary: "Opened the target"
        )

        try machine.consume(.approvalRequired(requirement))
        XCTAssertEqual(machine.state, .awaitingApproval)
        try machine.consume(.actionProgress(progress))
        XCTAssertEqual(machine.state, .awaitingApproval)
        try machine.consume(.completed)
        XCTAssertEqual(machine.state, .completed)
    }

    func testIllegalTransitionReturnsTypedErrorAndPreservesState() {
        var machine = EngineRunStateMachine()

        XCTAssertThrowsError(try machine.consume(.completed)) { error in
            XCTAssertEqual(
                error as? EngineRunStateMachineError,
                .invalidTransition(from: .idle, event: .completed)
            )
        }
        XCTAssertEqual(machine.state, .idle)
    }

    func testActiveStatesMayFailOrBeginCancellation() throws {
        for state in [
            EngineRunState.preparing,
            .thinking,
            .responding,
            .awaitingApproval,
        ] {
            var failing = EngineRunStateMachine(initial: state)
            try failing.consume(.failed(.provider(code: "provider", message: "failed")))
            XCTAssertEqual(failing.state, .failed)

            var cancelling = EngineRunStateMachine(initial: state)
            try cancelling.consume(.cancelling)
            XCTAssertEqual(cancelling.state, .cancelling)
        }
    }

    func testCancellingRequiresConfirmedCancellation() throws {
        var machine = EngineRunStateMachine(initial: .responding)
        try machine.consume(.cancelling)
        XCTAssertEqual(machine.state, .cancelling)

        XCTAssertThrowsError(try machine.consume(.completed))
        XCTAssertThrowsError(try machine.consume(.cancelled(.pending)))
        XCTAssertThrowsError(try machine.consume(.cancelled(.terminationFailed)))
        XCTAssertEqual(machine.state, .cancelling)

        try machine.consume(.cancelled(.confirmedStopped))
        XCTAssertEqual(machine.state, .cancelled)
    }

    func testAlreadyExitedIsAConfirmedCancellation() throws {
        var machine = EngineRunStateMachine(initial: .cancelling)

        try machine.consume(.cancelled(.alreadyExited))

        XCTAssertEqual(machine.state, .cancelled)
    }

    func testEOFWithoutTerminalEventBecomesInterruptedFailure() {
        var tracker = EngineEventTracker()
        tracker.consume(.contentDelta("partial"))

        XCTAssertEqual(tracker.endOfStream(), .failed(.interrupted))
    }

    func testExplicitTerminalEventSurvivesEndOfStream() {
        var tracker = EngineEventTracker()
        tracker.consume(.completed)

        XCTAssertEqual(tracker.endOfStream(), .completed)
    }

    func testInterruptedRequestKeepsTheOriginalBoundedContextDigest() {
        let context = "Active objective: Ship the typed engine"
        let digest = EngineContextDigest.make(from: context)
        let interrupted = InterruptedEngineRequest(
            prompt: "Continue the task",
            contextDigest: digest
        )

        XCTAssertEqual(interrupted.prompt, "Continue the task")
        XCTAssertEqual(interrupted.contextDigest, digest)
        XCTAssertEqual(digest, EngineContextDigest.make(from: context))
    }

    func testSidecarAdapterMapsSSEIntoTypedEvents() {
        XCTAssertEqual(
            SidecarExecutionEngine.engineEvent(for: .assistantDelta("partial")),
            .contentDelta("partial")
        )
        XCTAssertEqual(
            SidecarExecutionEngine.engineEvent(for: .assistantCompleted("answer")),
            .contentCompleted("answer")
        )
        XCTAssertEqual(
            SidecarExecutionEngine.engineEvent(for: .done),
            .completed
        )
    }

    func testSidecarAdapterEmitsCancelledOnlyForConfirmedResults() {
        let pendingDTO = HermesCancellationResultDTO(
            runID: "run-1",
            status: "pending",
            confirmed: false,
            retryable: true,
            message: "Cancellation is pending."
        )
        let pending = SidecarExecutionEngine.cancellationResult(from: pendingDTO)

        XCTAssertEqual(pending.status, .pending)
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: pending))
        XCTAssertEqual(
            SidecarExecutionEngine.cancelledEvent(for: .confirmedStopped),
            .cancelled(.confirmedStopped)
        )
        XCTAssertEqual(
            SidecarExecutionEngine.cancelledEvent(for: .alreadyExited),
            .cancelled(.alreadyExited)
        )
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: .pending))
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: .terminationFailed))
    }

    func testSidecarAdapterRejectsCancellationForAnotherRun() {
        let expectedRunID = UUID()
        let mismatched = HermesCancellationResultDTO(
            runID: UUID().uuidString,
            status: "confirmed_stopped",
            confirmed: true,
            retryable: false,
            message: "Stopped."
        )

        let result = SidecarExecutionEngine.cancellationResult(
            from: mismatched,
            expectedRunID: expectedRunID
        )

        XCTAssertEqual(result.status, .terminationFailed)
        XCTAssertFalse(result.isConfirmed)
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: result))
    }
}
