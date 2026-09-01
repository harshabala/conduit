import Foundation
import XCTest
import ConduitCore
@testable import Conduit

@MainActor
final class RuntimeTerminationTests: XCTestCase {
    func testWaitUntilExitDoesNotCompleteWhileProcessIsRunning() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 5"]
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
            }
        }

        let waiter = Task {
            await RuntimeProcessTermination.waitUntilExit(process)
        }

        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(process.isRunning)
        XCTAssertFalse(waiter.isCancelled)

        process.terminate()
        await waiter.value

        XCTAssertFalse(process.isRunning)
    }

    func testHermesCancellationCoordinatorCoalescesCleanupRequests() async throws {
        let confirmed = cancellationResult(status: "confirmed_stopped", confirmed: true)
        let recorder = CancellationRecorder(results: [.success(confirmed)])
        let cancellation = HermesRunCancellation(pendingRetryDelaysNanoseconds: []) {
            try await recorder.next()
        }

        async let first = cancellation.cancelAndWait()
        async let second = cancellation.cancelAndWait()
        let results = try await (first, second)

        let cancellationCount = await recorder.count
        XCTAssertEqual(cancellationCount, 1)
        XCTAssertTrue(results.0.confirmed)
        XCTAssertEqual(results.0, results.1)
    }

    func testHermesCancellationRetriesPendingWithBoundedBackoff() async throws {
        let pending = cancellationResult(status: "pending", confirmed: false)
        let confirmed = cancellationResult(status: "confirmed_stopped", confirmed: true)
        let recorder = CancellationRecorder(
            results: [.success(pending), .success(pending), .success(confirmed)]
        )
        let cancellation = HermesRunCancellation(
            pendingRetryDelaysNanoseconds: [0, 0]
        ) {
            try await recorder.next()
        }

        let result = try await cancellation.cancelAndWait()

        XCTAssertTrue(result.confirmed)
        let cancellationCount = await recorder.count
        XCTAssertEqual(cancellationCount, 3)
    }

    func testHermesCancellationFailureCanBeRetried() async throws {
        let failed = cancellationResult(status: "termination_failed", confirmed: false)
        let confirmed = cancellationResult(status: "confirmed_stopped", confirmed: true)
        let recorder = CancellationRecorder(results: [.success(failed), .success(confirmed)])
        let cancellation = HermesRunCancellation(pendingRetryDelaysNanoseconds: []) {
            try await recorder.next()
        }

        let first = try await cancellation.cancelAndWait()
        let second = try await cancellation.cancelAndWait()

        XCTAssertEqual(first.status, "termination_failed")
        XCTAssertFalse(first.confirmed)
        XCTAssertTrue(second.confirmed)
        let cancellationCount = await recorder.count
        XCTAssertEqual(cancellationCount, 2)
    }

    func testHermesCancellationSurfacesRequestFailures() async {
        let recorder = CancellationRecorder(results: [.failure(RuntimeClientError.unauthorized)])
        let cancellation = HermesRunCancellation(pendingRetryDelaysNanoseconds: []) {
            try await recorder.next()
        }

        do {
            _ = try await cancellation.cancelAndWait()
            XCTFail("Expected authentication failure")
        } catch RuntimeClientError.unauthorized {
            // Expected: the owner must present this failure and preserve retry state.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testRestartAndQuitDeferWhileCancellationIsPendingOrFailed() {
        let pending = HermesCancellationOwnershipState(
            runID: "run-pending",
            generation: 1,
            phase: .pending
        )
        let failed = HermesCancellationOwnershipState(
            runID: "run-failed",
            generation: 2,
            phase: .terminationFailed
        )

        XCTAssertEqual(
            HermesOwnedSidecarShutdownPolicy.decision(
                for: .restart,
                owners: [pending]
            ),
            .deferForRetry
        )
        XCTAssertEqual(
            HermesOwnedSidecarShutdownPolicy.decision(
                for: .quit,
                owners: [failed]
            ),
            .deferForRetry
        )
    }

    func testRestartThenStopRejectsObsoleteRestartTransition() {
        var state = RuntimeLifecycleTransitionState()
        let restartToken = state.begin(.restart)
        let stopToken = state.begin(.stop)

        XCTAssertFalse(state.accepts(token: restartToken, taskCancelled: false))
        XCTAssertFalse(state.complete(token: restartToken))
        XCTAssertTrue(state.accepts(token: stopToken, taskCancelled: false))
        XCTAssertTrue(state.complete(token: stopToken))
    }

    func testRestartThenQuitRejectsObsoleteRestartTransition() {
        var state = RuntimeLifecycleTransitionState()
        let restartToken = state.begin(.restart)
        let quitToken = state.begin(.quit)

        XCTAssertFalse(state.accepts(token: restartToken, taskCancelled: false))
        XCTAssertFalse(state.complete(token: restartToken))
        XCTAssertTrue(state.accepts(token: quitToken, taskCancelled: false))
        XCTAssertFalse(state.accepts(token: quitToken, taskCancelled: true))
    }

    func testRepeatedRestartWhileCancellationPendingThenFailsOnlyLatestMayCompleteAfterConfirmation() {
        var transitions = RuntimeLifecycleTransitionState()
        let firstRestart = transitions.begin(.restart)
        let secondRestart = transitions.begin(.restart)
        var owner = HermesCancellationOwnershipState(
            runID: "run-pending-restart",
            generation: 4,
            phase: .pending
        )

        XCTAssertEqual(
            HermesOwnedSidecarShutdownPolicy.decision(
                for: .restart,
                owners: [owner]
            ),
            .deferForRetry
        )
        XCTAssertFalse(transitions.accepts(token: firstRestart, taskCancelled: false))
        XCTAssertTrue(transitions.accepts(token: secondRestart, taskCancelled: false))

        XCTAssertTrue(
            owner.applyExecutionTerminationFailure(
                runID: "run-pending-restart",
                generation: 4,
                currentGeneration: 4
            )
        )
        XCTAssertEqual(owner.phase, .terminationFailed)
        XCTAssertEqual(
            HermesOwnedSidecarShutdownPolicy.decision(
                for: .restart,
                owners: [owner]
            ),
            .deferForRetry
        )

        XCTAssertTrue(
            owner.applyCancellationResult(
                runID: "run-pending-restart",
                status: "confirmed_stopped",
                confirmed: true,
                generation: 4,
                currentGeneration: 4
            )
        )
        XCTAssertEqual(
            HermesOwnedSidecarShutdownPolicy.decision(
                for: .restart,
                owners: [owner]
            ),
            .proceed
        )
        XCTAssertTrue(transitions.complete(token: secondRestart))
    }

    func testAdvancedTimeoutFailureRetainsOwnershipAndExposesRetry() {
        var state = HermesCancellationOwnershipState(
            runID: "advanced-run",
            generation: 7,
            phase: .running
        )

        let accepted = state.applyExecutionTerminationFailure(
            runID: "advanced-run",
            generation: 7,
            currentGeneration: 7
        )

        XCTAssertTrue(accepted)
        XCTAssertEqual(state.phase, .terminationFailed)
        XCTAssertTrue(state.shouldRetainOwnership)
        XCTAssertTrue(state.canRetry)
        XCTAssertFalse(state.permitsOwnedSidecarShutdown)
    }

    func testGenericTransportFailureWithoutCleanupConfirmationRetainsOwnership() {
        var state = HermesCancellationOwnershipState(
            runID: "transport-run",
            generation: 11,
            phase: .running
        )

        XCTAssertTrue(
            state.applyExecutionCleanupResult(
                runID: "transport-run",
                status: nil,
                confirmed: nil,
                generation: 11,
                currentGeneration: 11
            )
        )
        XCTAssertEqual(state.phase, .terminationFailed)
        XCTAssertTrue(state.shouldRetainOwnership)
        XCTAssertTrue(state.canRetry)
    }

    func testGenericExecutionFailureWithUnconfirmedCleanupRetainsOwnership() {
        var state = HermesCancellationOwnershipState(
            runID: "execution-run",
            generation: 12,
            phase: .running
        )

        XCTAssertTrue(
            state.applyExecutionCleanupResult(
                runID: "execution-run",
                status: "termination_failed",
                confirmed: false,
                generation: 12,
                currentGeneration: 12
            )
        )
        XCTAssertEqual(state.phase, .terminationFailed)
        XCTAssertFalse(state.permitsOwnedSidecarShutdown)
    }

    func testCancellationStateRejectsStaleGenerationOutcome() {
        var state = HermesCancellationOwnershipState(
            runID: "run-current",
            generation: 9,
            phase: .cancelling
        )

        let accepted = state.applyCancellationResult(
            runID: "run-current",
            status: "confirmed_stopped",
            confirmed: true,
            generation: 8,
            currentGeneration: 9
        )

        XCTAssertFalse(accepted)
        XCTAssertEqual(state.phase, .cancelling)
        XCTAssertTrue(state.shouldRetainOwnership)
    }

    func testRetryAndLaterConfirmationReleaseShutdownGate() {
        var state = HermesCancellationOwnershipState(
            runID: "run-retry",
            generation: 3,
            phase: .terminationFailed
        )

        XCTAssertTrue(state.requestRetry())
        XCTAssertEqual(state.phase, .cancelling)
        XCTAssertTrue(
            state.applyCancellationResult(
                runID: "run-retry",
                status: "confirmed_stopped",
                confirmed: true,
                generation: 3,
                currentGeneration: 3
            )
        )

        XCTAssertEqual(state.phase, .confirmed)
        XCTAssertFalse(state.shouldRetainOwnership)
        XCTAssertTrue(state.permitsOwnedSidecarShutdown)
        XCTAssertEqual(
            HermesOwnedSidecarShutdownPolicy.decision(
                for: .quit,
                owners: [state]
            ),
            .proceed
        )
    }

    func testAdvancedTimeoutResponseThrowsTypedTerminationFailure() throws {
        let body = Data(
            #"{"ok":false,"error":"termination_failed","text":"","termination":{"run_id":"advanced-run","status":"termination_failed","confirmed":false,"retryable":true,"message":"Hermes survived cleanup."}}"#.utf8
        )

        XCTAssertThrowsError(
            try HermesChatResponsePolicy.output(data: body, statusCode: 502)
        ) { error in
            guard let failure = error as? HermesExecutionTerminationError else {
                return XCTFail("Expected typed Hermes termination failure, got \(error)")
            }
            XCTAssertEqual(failure.result.runID, "advanced-run")
            XCTAssertEqual(failure.result.status, "termination_failed")
            XCTAssertFalse(failure.result.confirmed)
            XCTAssertTrue(failure.result.retryable)
        }
    }

    func testTypedPreLaunchAlreadyExitedReleasesOwnershipAndPreservesSetupError() throws {
        let body = Data(
            #"{"ok":false,"error":"hermes_not_installed","text":"Hermes is not installed.","stderr":"Hermes is not installed.","termination":{"run_id":"prelaunch-run","status":"already_exited","confirmed":true,"retryable":false,"message":"Hermes is not installed."}}"#.utf8
        )
        var owner = HermesCancellationOwnershipState(
            runID: "prelaunch-run",
            generation: 13,
            phase: .running
        )

        XCTAssertThrowsError(
            try HermesChatResponsePolicy.output(data: body, statusCode: 502)
        ) { error in
            guard let failure = error as? HermesExecutionTerminationError else {
                return XCTFail("Expected typed pre-launch termination, got \(error)")
            }
            XCTAssertEqual(failure.localizedDescription, "Hermes is not installed.")
            XCTAssertTrue(
                owner.applyExecutionCleanupResult(
                    runID: failure.result.runID ?? "",
                    status: failure.result.status,
                    confirmed: failure.result.confirmed,
                    generation: 13,
                    currentGeneration: 13
                )
            )
        }

        XCTAssertEqual(owner.phase, .confirmed)
        XCTAssertFalse(owner.shouldRetainOwnership)
        XCTAssertTrue(owner.permitsOwnedSidecarShutdown)
    }

    func testFailedExecutionWithConfirmedCleanupReleasesOwnershipAndPreservesExecutionError() throws {
        let executionError = "Hermes rejected the request configuration."
        let body = Data(
            #"{"ok":false,"code":1,"error":"hermes_failed","text":"","stderr":"Hermes rejected the request configuration.","termination":{"run_id":"failed-run","status":"already_exited","confirmed":true,"retryable":false,"message":"Hermes had already exited."}}"#.utf8
        )
        var owner = HermesCancellationOwnershipState(
            runID: "failed-run",
            generation: 14,
            phase: .running
        )

        XCTAssertThrowsError(
            try HermesChatResponsePolicy.output(data: body, statusCode: 502)
        ) { error in
            guard let failure = error as? HermesExecutionTerminationError else {
                return XCTFail("Expected typed failed-execution cleanup, got \(error)")
            }
            XCTAssertEqual(failure.localizedDescription, executionError)
            XCTAssertTrue(
                owner.applyExecutionCleanupResult(
                    runID: failure.result.runID ?? "",
                    status: failure.result.status,
                    confirmed: failure.result.confirmed,
                    generation: 14,
                    currentGeneration: 14
                )
            )
        }

        XCTAssertEqual(owner.phase, .confirmed)
        XCTAssertFalse(owner.shouldRetainOwnership)
        XCTAssertTrue(owner.permitsOwnedSidecarShutdown)
    }

    func testConfirmedTimeoutPrefersCanonicalMessageOverCapturedDiagnostics() throws {
        let body = Data(
            #"{"ok":false,"code":124,"error":"timeout","message":"Hermes execution timed out.","text":"complete output","stderr":"complete stderr","termination":{"run_id":"timeout-run","status":"confirmed_stopped","confirmed":true,"retryable":false,"message":"Hermes execution timed out."}}"#.utf8
        )

        XCTAssertThrowsError(
            try HermesChatResponsePolicy.output(data: body, statusCode: 502)
        ) { error in
            guard let failure = error as? HermesExecutionTerminationError else {
                return XCTFail("Expected typed timeout cleanup, got \(error)")
            }
            XCTAssertEqual(failure.localizedDescription, "Hermes execution timed out.")
            XCTAssertEqual(failure.result.status, "confirmed_stopped")
            XCTAssertTrue(failure.result.confirmed)
        }
    }

    func testAdvancedTransportCancellationUsesCancellationOwnershipPath() {
        XCTAssertTrue(
            SidecarTransportCancellationPolicy.isCancellation(
                taskCancelled: true,
                error: URLError(.cancelled)
            )
        )
        XCTAssertTrue(
            SidecarTransportCancellationPolicy.isCancellation(
                taskCancelled: false,
                error: URLError(.cancelled)
            )
        )
        XCTAssertFalse(
            SidecarTransportCancellationPolicy.isCancellation(
                taskCancelled: false,
                error: URLError(.timedOut)
            )
        )
    }
}

private func cancellationResult(
    status: String,
    confirmed: Bool
) -> HermesCancellationResultDTO {
    HermesCancellationResultDTO(
        runID: "run-1",
        status: status,
        confirmed: confirmed,
        retryable: !confirmed,
        message: confirmed ? "Hermes stopped." : "Stopping Hermes."
    )
}

private actor CancellationRecorder {
    private var results: [Result<HermesCancellationResultDTO, Error>]
    private(set) var count = 0

    init(results: [Result<HermesCancellationResultDTO, Error>]) {
        self.results = results
    }

    func next() async throws -> HermesCancellationResultDTO {
        count += 1
        try await Task.sleep(nanoseconds: 10_000_000)
        return try results.removeFirst().get()
    }
}
