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

    func testEngineStreamMapsExplicitTerminalEvent() async {
        let engine = makeEngine { _, emit in
            await emit(.assistantDelta("partial"))
            await emit(.assistantCompleted("complete"))
            await emit(.done)
        }

        let events = await collect(engine.start(makeRequest()))

        XCTAssertEqual(
            events,
            [
                .preparing,
                .thinking,
                .contentDelta("partial"),
                .contentCompleted("complete"),
                .completed,
            ]
        )
    }

    func testEngineStreamTurnsEOFIntoInterruptedFailure() async {
        let engine = makeEngine { _, _ in }

        let events = await collect(engine.start(makeRequest()))

        XCTAssertEqual(events, [.preparing, .thinking, .failed(.interrupted)])
    }

    func testEngineStreamTurnsMalformedTransportIntoTypedFailure() async {
        let engine = makeEngine { _, emit in
            await emit(.malformed("invalid frame"))
        }

        let events = await collect(engine.start(makeRequest()))

        XCTAssertEqual(
            events,
            [.preparing, .thinking, .failed(.malformedStream("invalid frame"))]
        )
    }

    func testGenericCancellationRemainsUnconfirmedAfterTransportCancellation() async throws {
        let engine = makeEngine { _, _ in
            try await Task.sleep(nanoseconds: 60_000_000_000)
        }
        let request = makeRequest()
        let streamTask = Task { await collect(engine.start(request)) }
        try await Task.sleep(nanoseconds: 10_000_000)

        let result = await engine.cancel(runID: request.runID)
        let events = await streamTask.value

        XCTAssertEqual(result.status, .pending)
        XCTAssertTrue(result.retryable)
        XCTAssertFalse(events.contains { $0.isTerminal && $0 != .failed(.interrupted) })
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: result))
    }

    func testHermesCancellationUsesConfirmedSidecarResult() async throws {
        let request = makeRequest()
        let cancellation = HermesRunCancellation {
            HermesCancellationResultDTO(
                runID: request.runID.uuidString,
                status: "confirmed_stopped",
                confirmed: true,
                retryable: false,
                message: "Stopped."
            )
        }
        let engine = makeEngine(
            hermesCancellation: cancellation,
            streamOperation: { _, _ in
                try await Task.sleep(nanoseconds: 60_000_000_000)
            }
        )
        let streamTask = Task { await collect(engine.start(request)) }
        try await Task.sleep(nanoseconds: 10_000_000)

        let result = await engine.cancel(runID: request.runID)
        _ = await streamTask.value

        XCTAssertEqual(result.status, .confirmedStopped)
        XCTAssertTrue(result.isConfirmed)
        XCTAssertEqual(
            SidecarExecutionEngine.cancelledEvent(for: result),
            .cancelled(.confirmedStopped)
        )
    }

    func testRetryPolicyReusesExistingTranscriptAndBoundedContext() {
        let userID = UUID()
        let assistantID = UUID()
        let prompt = "Continue the task"
        let messages = [
            ChatMessage(id: userID, role: .user, content: prompt),
            ChatMessage(id: assistantID, role: .assistant, content: ""),
        ]
        let retry = InterruptedEngineRequest(
            prompt: prompt,
            contextDigest: EngineContextDigest.make(from: "bounded context")
        )

        XCTAssertTrue(messages.contains { $0.id == userID })
        XCTAssertTrue(messages.contains { $0.id == assistantID })
        XCTAssertFalse(
            RuntimeChatRetryPolicy.shouldAppendUserMessage(
                submittedPrompt: prompt,
                retryPrompt: retry.prompt,
                hasRetryUserMessage: true
            )
        )

        let oversized = String(repeating: "x", count: 8_000)
        let bounded = RuntimeManager.boundedContext(oversized)
        XCTAssertEqual(bounded?.count, 4_000)
        XCTAssertEqual(
            retry.contextDigest,
            EngineContextDigest.make(from: "bounded context")
        )
    }

    private func makeRequest() -> EngineRequest {
        EngineRequest(
            objectiveID: "objective",
            runID: UUID(),
            sessionID: "session",
            identityID: "work_fast",
            conversationTurns: [ChatTurnDTO(role: "user", content: "hello")],
            contextDigest: "digest",
            providerConfigurationReference: "test"
        )
    }

    private func makeEngine(
        hermesCancellation: HermesRunCancellation? = nil,
        streamOperation: SidecarExecutionEngine.StreamOperation? = nil
    ) -> SidecarExecutionEngine {
        SidecarExecutionEngine(
            id: hermesCancellation == nil ? "work_fast" : "hermes",
            client: SidecarHTTPClient(port: 8742),
            hermesCancellation: hermesCancellation,
            credentials: CredentialsDTO(
                openaiApiKey: nil,
                openaiBaseUrl: nil,
                openaiModel: nil,
                geminiApiKey: nil,
                geminiModel: nil
            ),
            providerEngine: hermesCancellation == nil ? nil : "hermes",
            streamOperation: streamOperation
        )
    }

    private func collect(_ stream: AsyncStream<EngineEvent>) async -> [EngineEvent] {
        var events: [EngineEvent] = []
        for await event in stream {
            events.append(event)
        }
        return events
    }
}
