import ConduitCore
import Testing

@Suite struct LogRedactorTests {
    @Test func redactsOpenAIStyleKey() {
        #expect(ConduitLog.redact("key sk-abcdefghijklmnop end") == "key [REDACTED] end")
        let out = ConduitLog.redact("using sk-abcDEF1234567890xyz")
        #expect(!out.contains("sk-abc"))
        #expect(out.contains("[REDACTED]"))
    }

    @Test func redactsGoogleKey() {
        #expect(!ConduitLog.redact("AIzaSyABCDEFGHIJKLMNOP").contains("AIza"))
    }

    @Test func redactsBearerToken() {
        #expect(!ConduitLog.redact("Authorization: Bearer abc.def-123").contains("abc.def"))
    }

    @Test(arguments: [#"api_key="hunter2value""#, #"api_key="sk-secret-value-123""#])
    func redactsApiKeyAssignment(raw: String) {
        #expect(ConduitLog.redact(raw) == "[REDACTED]")
    }

    @Test func leavesPlainTextAlone() {
        #expect(ConduitLog.redact("sidecar healthy on port 8742") == "sidecar healthy on port 8742")
    }
}

@Suite struct RuntimeSSEParserTests {
    @Test func assistantDelta() {
        let event = RuntimeSSEParser.parse(dataLine: #"data: {"type":"assistant.delta","payload":{"text":"Hi"}}"#)
        guard case .assistantDelta(let text) = event else {
            Issue.record("expected delta, got \(event)")
            return
        }
        #expect(text == "Hi")
    }

    @Test func done() {
        let event = RuntimeSSEParser.parse(dataLine: #"data: {"type":"done","payload":{}}"#)
        guard case .done = event else {
            Issue.record("expected done, got \(event)")
            return
        }
    }

    @Test func runtimeError() {
        let line = #"data: {"type":"runtime.error","payload":{"code":"x","message":"nope"}}"#
        guard case .runtimeError(let code, let message) = RuntimeSSEParser.parse(dataLine: line) else {
            Issue.record("expected error")
            return
        }
        #expect(code == "x")
        #expect(message == "nope")
    }
}
