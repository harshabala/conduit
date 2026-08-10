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

    func testAgentEventParsesTypedComputerUseLifecycle() {
        let line = #"data: {"type":"agent.event","payload":{"run_id":"cu_1","phase":"started","session_id":"ses_1","summary":"Computer use started","target_app":"Safari"}}"#
        let event = RuntimeSSEParser.parse(dataLine: line)
        if case .agentEvent(let runEvent) = event {
            XCTAssertEqual(runEvent.runID, "cu_1")
            XCTAssertEqual(runEvent.phase, .started)
            XCTAssertEqual(runEvent.sessionID, "ses_1")
            XCTAssertEqual(runEvent.targetApp, "Safari")
        } else {
            XCTFail("expected agent event")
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

    func testRedactsAPIKeyAssignmentWithoutTrailingQuote() {
        let out = ConduitLog.redact(#"api_key="sk-secret-value-123""#)
        XCTAssertEqual(out, "[REDACTED]")
    }
}
