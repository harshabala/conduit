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

    func testHermesCancellationCoordinatorCoalescesCleanupRequests() async {
        let recorder = CancellationRecorder()
        let cancellation = HermesRunCancellation {
            await recorder.record()
        }

        async let first: Void = cancellation.cancelAndWait()
        async let second: Void = cancellation.cancelAndWait()
        _ = await (first, second)

        let cancellationCount = await recorder.count
        XCTAssertEqual(cancellationCount, 1)
    }
}

private actor CancellationRecorder {
    private(set) var count = 0

    func record() {
        count += 1
    }
}
