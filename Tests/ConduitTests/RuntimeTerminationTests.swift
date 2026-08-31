import Foundation
import XCTest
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
