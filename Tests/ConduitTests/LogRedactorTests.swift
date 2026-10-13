import XCTest
import ConduitCore

final class LogRedactorTests: XCTestCase {
    func testRedactsOpenAIStyleKey() {
        XCTAssertEqual(ConduitLog.redact("key sk-abcdefghijklmnop end"), "key [REDACTED] end")
    }

    func testRedactsGoogleKey() {
        XCTAssertFalse(ConduitLog.redact("AIzaSyABCDEFGHIJKLMNOP").contains("AIza"))
    }

    func testRedactsBearerToken() {
        XCTAssertFalse(ConduitLog.redact("Authorization: Bearer abc.def-123").contains("abc.def"))
    }

    func testRedactsApiKeyAssignment() {
        XCTAssertEqual(ConduitLog.redact(#"api_key="hunter2value""#), "[REDACTED]")
    }

    func testLeavesPlainTextAlone() {
        XCTAssertEqual(ConduitLog.redact("sidecar healthy on port 8742"), "sidecar healthy on port 8742")
    }
}
