import XCTest
import ConduitCore

final class RuntimeSSEParserTests: XCTestCase {
    func testAssistantDelta() {
        let line = #"data: {"type":"assistant.delta","payload":{"text":"Hi"}}"#
        let event = RuntimeSSEParser.parse(dataLine: line)
        if case .assistantDelta(let text) = event {
            XCTAssertEqual(text, "Hi")
        } else {
            XCTFail("expected delta")
        }
    }

    func testDone() {
        let line = #"data: {"type":"done","payload":{}}"#
        let event = RuntimeSSEParser.parse(dataLine: line)
        if case .done = event {
            // ok
        } else {
            XCTFail("expected done")
        }
    }

    func testError() {
        let line = #"data: {"type":"runtime.error","payload":{"code":"x","message":"nope"}}"#
        let event = RuntimeSSEParser.parse(dataLine: line)
        if case .runtimeError(let code, let message) = event {
            XCTAssertEqual(code, "x")
            XCTAssertEqual(message, "nope")
        } else {
            XCTFail("expected error")
        }
    }
}

final class LogRedactorTests: XCTestCase {
    func testRedactsOpenAIStyleKey() {
        let raw = "using sk-abcDEF1234567890xyz"
        let out = ConduitLog.redact(raw)
        XCTAssertFalse(out.contains("sk-abc"))
        XCTAssertTrue(out.contains("[REDACTED]"))
    }

    func testRedactsGeminiStyleKey() {
        let raw = "using AIzaSyAbcdEFGH1234567890"
        let out = ConduitLog.redact(raw)
        XCTAssertFalse(out.contains("AIzaSy"))
        XCTAssertTrue(out.contains("[REDACTED]"))
    }
}
