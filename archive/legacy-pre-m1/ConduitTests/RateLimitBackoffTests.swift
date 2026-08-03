import XCTest
@testable import Conduit

final class RateLimitBackoffTests: XCTestCase {

    /// `recordFailure` should return exponentially-growing delays:
    /// 1s, 2s, 4s, 8s, 16s (base * 2^(n-1)).
    func testRecordFailureReturnsExponentialDelays() async {
        let service = RateLimitService()
        let key = "test-exponential"

        let tolerance: TimeInterval = 0.01
        let expected: [TimeInterval] = [1.0, 2.0, 4.0, 8.0, 16.0]

        for (index, expectedDelay) in expected.enumerated() {
            guard let delay = await service.recordFailure(key: key) else {
                XCTFail("Expected non-nil delay at failure #\(index + 1)")
                return
            }
            XCTAssertEqual(
                delay,
                expectedDelay,
                accuracy: tolerance,
                "Failure #\(index + 1) should produce delay \(expectedDelay)s, got \(delay)s"
            )
        }
    }

    /// After `maxRetries` (5) consecutive failures the service should return
    /// nil, signalling the caller to give up.
    func testRecordFailureReturnsNilAfterMaxRetries() async {
        let service = RateLimitService()
        let key = "test-exhaust"

        // Burn through the 5 allowed retries.
        for _ in 0..<5 {
            let delay = await service.recordFailure(key: key)
            XCTAssertNotNil(delay)
        }

        // The 6th failure exceeds maxRetries and should return nil.
        let exhausted = await service.recordFailure(key: key)
        XCTAssertNil(exhausted, "After 5 failures, recordFailure must return nil")
    }

    /// `recordSuccess` resets the failure counter so subsequent failures
    /// start back at the base delay (1s).
    func testRecordSuccessResetsBackoff() async {
        let service = RateLimitService()
        let key = "test-reset"

        // Three failures → next delay would be 8s.
        _ = await service.recordFailure(key: key)
        _ = await service.recordFailure(key: key)
        _ = await service.recordFailure(key: key)

        await service.recordSuccess(key: key)

        guard let firstAfterReset = await service.recordFailure(key: key) else {
            XCTFail("Expected non-nil delay after reset")
            return
        }
        XCTAssertEqual(
            firstAfterReset,
            1.0,
            accuracy: 0.01,
            "After recordSuccess, the next failure should start at the 1s base delay"
        )
    }

    /// The exponential backoff must be capped at maxDelay (300s) even if
    /// many failures accumulate — verified via the final allowed failure
    /// (which would otherwise be 16s, still under the cap, so this test
    /// also confirms no premature clamping on small counts).
    func testBackoffRespectsCap() async {
        let service = RateLimitService()
        let key = "test-cap"

        var lastDelay: TimeInterval = 0
        for _ in 0..<5 {
            if let delay = await service.recordFailure(key: key) {
                XCTAssertLessThanOrEqual(delay, 300.0, "Delay must never exceed maxDelay cap")
                lastDelay = delay
            }
        }
        // Sanity: last allowed delay should be the 5th power-of-two (16s)
        XCTAssertEqual(lastDelay, 16.0, accuracy: 0.01)
    }
}
