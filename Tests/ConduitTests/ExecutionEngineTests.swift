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

        XCTAssertEqual(result.status, .terminationFailed)
        XCTAssertFalse(result.retryable)
        XCTAssertFalse(events.contains { $0.isTerminal && $0 != .failed(.interrupted) })
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: result))
    }

    func testGenericCancellationAfterLocalEOFIsNotReportedAsAlreadyExited() async {
        let engine = makeEngine { _, _ in }
        let request = makeRequest()

        _ = await collect(engine.start(request))
        let result = await engine.cancel(runID: request.runID)

        XCTAssertEqual(result.status, .terminationFailed)
        XCTAssertFalse(result.isConfirmed)
        XCTAssertFalse(result.retryable)
        XCTAssertNil(SidecarExecutionEngine.cancelledEvent(for: result))
    }

    func testCancellingMayBecomeInterruptedFailureWhenStopCannotBeConfirmed() throws {
        var machine = EngineRunStateMachine(initial: .cancelling)

        try machine.consume(.failed(.interrupted))

        XCTAssertEqual(machine.state, .failed)
    }

    func testFailedCleanupCanReenterCancellingForRetry() throws {
        var machine = EngineRunStateMachine(initial: .failed)

        try machine.consume(.cancelling)

        XCTAssertEqual(machine.state, .cancelling)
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

    func testHermesCancellationQueriesSidecarAfterLocalStreamEnded() async {
        let request = makeRequest()
        let cancellation = HermesRunCancellation {
            HermesCancellationResultDTO(
                runID: request.runID.uuidString,
                status: "already_exited",
                confirmed: true,
                retryable: false,
                message: "Hermes had already exited."
            )
        }
        let engine = makeEngine(
            hermesCancellation: cancellation,
            streamOperation: { _, _ in }
        )

        _ = await collect(engine.start(request))
        let result = await engine.cancel(runID: request.runID)

        XCTAssertEqual(result.status, .alreadyExited)
        XCTAssertTrue(result.isConfirmed)
    }

    func testEngineStreamMapsMalformedTransportErrorToMalformedFailure() async {
        let engine = makeEngine { _, _ in
            throw RuntimeClientError.malformedStream("invalid frame")
        }

        let events = await collect(engine.start(makeRequest()))

        XCTAssertEqual(
            events,
            [.preparing, .thinking, .failed(.malformedStream("invalid frame"))]
        )
    }

    @MainActor
    func testRuntimeRetryReusesTranscriptAndBoundedContext() async throws {
        let firstAttempt = [EngineEvent.preparing, .thinking, .failed(.interrupted)]
        let secondAttempt = [
            EngineEvent.preparing,
            .thinking,
            .contentCompleted("completed"),
            .completed,
        ]
        let engine = RecordingExecutionEngine(
            id: IdentityID.workFast.rawValue,
            eventSequences: [firstAttempt, secondAttempt]
        )
        let appModel = AppModel(
            credentialsDefaults: UserDefaults(suiteName: "Conduit.ExecutionEngineTests")!
        )
        appModel.openaiAPIKey = "test-key"
        appModel.sensingPaused = true
        let runtime = RuntimeManager(
            engineFactory: { _, _, _, _, _ in engine }
        )
        runtime.attach(appModel: appModel)

        appModel.draft = "Continue the task"
        XCTAssertTrue(runtime.sendCurrentDraft())
        try await waitForEngineState(appModel, .failed)

        let firstRequest = try XCTUnwrap(engine.request(at: 0))
        XCTAssertEqual(
            appModel.interruptedEngineRequest?.contextDigest ?? "",
            firstRequest.contextDigest
        )
        XCTAssertEqual(appModel.messages.filter { $0.role == .user }.count, 1)

        XCTAssertTrue(runtime.sendCurrentDraft())
        try await waitForEngineState(appModel, .completed)

        let secondRequest = try XCTUnwrap(engine.request(at: 1))
        XCTAssertNotEqual(firstRequest.runID, secondRequest.runID)
        XCTAssertEqual(firstRequest.contextDigest, secondRequest.contextDigest)
        XCTAssertEqual(
            firstRequest.conversationTurns.map { "\($0.role):\($0.content)" },
            secondRequest.conversationTurns.map { "\($0.role):\($0.content)" }
        )
        XCTAssertEqual(appModel.messages.filter { $0.role == .user }.count, 1)
        XCTAssertEqual(appModel.messages.filter { $0.role == .assistant }.count, 1)
        XCTAssertEqual(appModel.messages.last?.content, "completed")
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

    @MainActor
    private func waitForEngineState(
        _ appModel: AppModel,
        _ expected: EngineRunState
    ) async throws {
        for _ in 0..<100 {
            if appModel.engineRunState == expected { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Timed out waiting for engine state \(expected)")
    }
}

private final class RecordingExecutionEngine: ExecutionEngine, @unchecked Sendable {
    let id: String
    private let lock = NSLock()
    private var requests: [EngineRequest] = []
    private var eventSequences: [[EngineEvent]]

    init(id: String, eventSequences: [[EngineEvent]]) {
        self.id = id
        self.eventSequences = eventSequences
    }

    func readiness() async -> EngineReadiness { .ready }

    func start(_ request: EngineRequest) -> AsyncStream<EngineEvent> {
        lock.lock()
        requests.append(request)
        let events = eventSequences.isEmpty ? [] : eventSequences.removeFirst()
        lock.unlock()

        return AsyncStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    func cancel(runID: UUID) async -> CancellationResult {
        .terminationFailed
    }

    func request(at index: Int) -> EngineRequest? {
        lock.lock()
        defer { lock.unlock() }
        guard requests.indices.contains(index) else { return nil }
        return requests[index]
    }
}
