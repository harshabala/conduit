import XCTest
@testable import Conduit

final class OfflineServiceTests: XCTestCase {

    /// When the service reports `.online`, `handleOffline` should invoke the
    /// operation and wrap its result in `.online(...)`.
    func testHandleOfflineReturnsOnlineResultWhenOnline() async throws {
        let service = OfflineService()
        #if DEBUG
        await service.setConnectionState(.online)
        #endif

        let result = try await service.handleOffline(
            operation: { return 42 },
            fallback: { return -1 }
        )

        switch result {
        case .online(let value):
            XCTAssertEqual(value, 42)
        default:
            XCTFail("Expected .online(42), got \(result)")
        }
    }

    /// When offline, `handleOffline` must skip the operation entirely and
    /// return `.offline(fallback)`.
    func testHandleOfflineReturnsFallbackWhenOffline() async throws {
        let service = OfflineService()
        #if DEBUG
        await service.setConnectionState(.offline)
        #endif

        let operationRan = Counter()
        let result = try await service.handleOffline(
            operation: {
                await operationRan.increment()
                return "live"
            },
            fallback: { "cached" }
        )

        switch result {
        case .offline(let value):
            XCTAssertEqual(value, "cached")
        default:
            XCTFail("Expected .offline(\"cached\"), got \(result)")
        }
        let ran = await operationRan.value
        XCTAssertEqual(ran, 0, "Operation must not run when offline")
    }

    /// `queueForLater` should round-trip through `getPendingCount`.
    func testQueueForLaterIncrementsPendingCount() async {
        let service = OfflineService()

        let initial = await service.getPendingCount()
        XCTAssertEqual(initial, 0)

        await service.queueForLater(operationType: "gemini.call", payload: Data([0x01]))
        await service.queueForLater(operationType: "gemini.call", payload: Data([0x02]))

        let after = await service.getPendingCount()
        XCTAssertEqual(after, 2)
    }

    /// `clearPendingOperations` empties the queue.
    func testClearPendingOperationsEmptiesQueue() async {
        let service = OfflineService()

        await service.queueForLater(operationType: "t", payload: Data([0xAB]))
        await service.queueForLater(operationType: "t", payload: Data([0xCD]))

        let beforeClear = await service.getPendingCount()
        XCTAssertEqual(beforeClear, 2)

        await service.clearPendingOperations()

        let afterClear = await service.getPendingCount()
        XCTAssertEqual(afterClear, 0)
    }
}

/// Small thread-safe counter for observing whether a closure actually ran
/// inside the `handleOffline` call.
private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
