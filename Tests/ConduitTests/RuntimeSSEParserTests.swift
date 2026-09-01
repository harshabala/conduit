import Foundation
import XCTest
import ConduitCore
@testable import Conduit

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
        if case .runtimeError(let code, let message, let termination) = event {
            XCTAssertEqual(code, "x")
            XCTAssertEqual(message, "nope")
            XCTAssertNil(termination)
        } else {
            XCTFail("expected error")
        }
    }

    func testPreLaunchErrorCarriesConfirmedTermination() {
        let line = #"data: {"type":"runtime.error","payload":{"code":"hermes_not_installed","message":"Hermes is not installed.","run_id":"run-missing","status":"already_exited","confirmed":true,"retryable":false}}"#
        let event = RuntimeSSEParser.parse(dataLine: line)

        guard case .runtimeError(let code, let message, let termination) = event,
              let termination else {
            return XCTFail("expected typed pre-launch termination")
        }
        XCTAssertEqual(code, "hermes_not_installed")
        XCTAssertEqual(message, "Hermes is not installed.")
        XCTAssertEqual(termination.runID, "run-missing")
        XCTAssertEqual(termination.status, "already_exited")
        XCTAssertTrue(termination.confirmed)
        XCTAssertFalse(termination.retryable)

        var tracker = RuntimeSSEStreamTracker()
        XCTAssertEqual(
            tracker.consume(event),
            .runtimeFailed(
                code: code,
                message: message,
                termination: termination
            )
        )
    }

    func testFailedExecutionCarriesConfirmedCleanupAndExecutionError() {
        let executionError = "Hermes rejected the request configuration."
        let line = #"data: {"type":"runtime.error","payload":{"code":"hermes_failed","message":"Hermes rejected the request configuration.","run_id":"run-nonzero","status":"already_exited","confirmed":true,"retryable":false}}"#
        let event = RuntimeSSEParser.parse(dataLine: line)

        guard case .runtimeError(let code, let message, let termination) = event,
              let termination else {
            return XCTFail("expected typed failed-execution cleanup")
        }
        XCTAssertEqual(code, "hermes_failed")
        XCTAssertEqual(message, executionError)
        XCTAssertEqual(termination.runID, "run-nonzero")
        XCTAssertEqual(termination.status, "already_exited")
        XCTAssertTrue(termination.confirmed)
        XCTAssertFalse(termination.retryable)
        XCTAssertEqual(termination.message, executionError)
    }

    func testMalformedDataFrameIsTerminal() {
        let result = RuntimeSSEParser.parse(line: "data: {not-json}")
        guard case .event(let event) = result else {
            return XCTFail("expected an event")
        }
        guard case .malformed(let reason) = event else {
            return XCTFail("expected malformed event")
        }
        XCTAssertFalse(reason.isEmpty)

        var tracker = RuntimeSSEStreamTracker()
        XCTAssertEqual(
            tracker.consume(event),
            .malformedFrame(reason)
        )
    }

    func testRejectsBareJSONWithoutSSEDataField() {
        let result = RuntimeSSEParser.parse(
            line: #"{"type":"assistant.delta","payload":{"text":"unsafe"}}"#
        )
        guard case .event(.malformed("Unexpected SSE field")) = result else {
            return XCTFail("Bare JSON must not be accepted as SSE")
        }
    }

    func testValidUnknownExtensionEventRemainsNonTerminal() {
        let result = RuntimeSSEParser.parse(
            line: #"data: {"type":"runtime.metrics","payload":{"tokens":12}}"#
        )
        guard case .event(let event) = result else {
            return XCTFail("expected an event")
        }
        guard case .unknown = event else {
            return XCTFail("expected a valid unknown event")
        }

        var tracker = RuntimeSSEStreamTracker()
        XCTAssertEqual(tracker.consume(event), .continueReading)
    }

    func testIgnoresOnlySSECommentsBlanksAndKnownNonDataFields() {
        for line in ["", ": keepalive", "event: message", "id: 42", "retry: 1000"] {
            guard case .ignored = RuntimeSSEParser.parse(line: line) else {
                return XCTFail("expected ignored line: \(line)")
            }
        }

        guard case .event(.malformed(_)) = RuntimeSSEParser.parse(line: "bogus: value") else {
            return XCTFail("unexpected non-data fields must be malformed")
        }
    }

    func testStreamEndingBeforeDoneIsAProtocolFailure() {
        var tracker = RuntimeSSEStreamTracker()

        XCTAssertEqual(
            tracker.consume(.assistantDelta("partial")),
            .continueReading
        )
        XCTAssertEqual(tracker.endOfStream(), .failedBeforeDone)
    }

    func testRuntimeErrorIsDistinctFromSuccessfulCompletion() {
        var tracker = RuntimeSSEStreamTracker()

        XCTAssertEqual(
            tracker.consume(
                .runtimeError(
                    code: "provider",
                    message: "failed",
                    termination: nil
                )
            ),
            .runtimeFailed(
                code: "provider",
                message: "failed",
                termination: nil
            )
        )
        XCTAssertNotEqual(tracker.endOfStream(), .completed)
    }

    func testDoneIsTheOnlySuccessfulTerminalEvent() {
        var tracker = RuntimeSSEStreamTracker()

        XCTAssertEqual(tracker.consume(.done), .completed)
        XCTAssertEqual(tracker.endOfStream(), .completed)
    }
}

final class RuntimeLifecyclePolicyTests: XCTestCase {
    func testDoesNotStartAnotherRuntimeWhileStartupIsInFlight() {
        XCTAssertFalse(
            RuntimeLifecyclePolicy.shouldStart(
                startupInFlight: true,
                processRunning: false,
                statusIsReady: false
            )
        )
    }

    func testDoesNotRestartAHealthyReadyProcessFromStartIfNeeded() {
        XCTAssertFalse(
            RuntimeLifecyclePolicy.shouldStart(
                startupInFlight: false,
                processRunning: true,
                statusIsReady: true
            )
        )
    }

    func testOldGenerationCallbacksAreRejectedAfterStopOrRestart() {
        XCTAssertFalse(
            RuntimeLifecyclePolicy.acceptsCallback(
                generation: 4,
                currentGeneration: 5,
                taskCancelled: false
            )
        )
        XCTAssertFalse(
            RuntimeLifecyclePolicy.acceptsCallback(
                generation: 5,
                currentGeneration: 5,
                taskCancelled: true
            )
        )
        XCTAssertTrue(
            RuntimeLifecyclePolicy.acceptsCallback(
                generation: 5,
                currentGeneration: 5,
                taskCancelled: false
            )
        )
    }

    func testHealthyHealthLoopProbeDoesNotPublishRecoveryByItself() {
        XCTAssertEqual(
            RuntimeLifecyclePolicy.healthLoopAction(
                isStreaming: false,
                healthSucceeded: true
            ),
            .wait
        )
    }
}

final class RuntimeSSEDeliveryTests: XCTestCase {
    func testOrderedDeliveryAwaitsAsyncEventApplication() async {
        let recorder = DeliveryRecorder()
        let delivery = RuntimeSSEOrderedDelivery { event in
            try? await Task.sleep(nanoseconds: 1_000_000)
            await recorder.append(event)
        }

        await delivery.deliver(.assistantDelta("first"))
        await delivery.deliver(.assistantCompleted("complete"))

        let events = await recorder.events
        XCTAssertEqual(events.count, 2)
        if case .assistantDelta(let text) = events[0] {
            XCTAssertEqual(text, "first")
        } else {
            XCTFail("expected delta first")
        }
        if case .assistantCompleted(let text) = events[1] {
            XCTAssertEqual(text, "complete")
        } else {
            XCTFail("expected completion second")
        }
    }
}

private actor DeliveryRecorder {
    private(set) var events: [RuntimeSSEEvent] = []

    func append(_ event: RuntimeSSEEvent) {
        events.append(event)
    }
}

final class RuntimeChatRetryPolicyTests: XCTestCase {
    func testRetryWithThePreservedPromptReusesTheExistingUserMessage() {
        XCTAssertFalse(
            RuntimeChatRetryPolicy.shouldAppendUserMessage(
                submittedPrompt: "try again",
                retryPrompt: "try again",
                hasRetryUserMessage: true
            )
        )
        XCTAssertTrue(
            RuntimeChatRetryPolicy.shouldAppendUserMessage(
                submittedPrompt: "new prompt",
                retryPrompt: "try again",
                hasRetryUserMessage: true
            )
        )
    }
}

final class RuntimeMessageRequestTests: XCTestCase {
    func testHermesRunIDIsEncodedForSidecarCancellation() throws {
        let request = MessageRequestDTO(
            protocolVersion: "1.0",
            sessionId: "session",
            objectiveId: nil,
            identityId: "hermes",
            messages: [ChatTurnDTO(role: "user", content: "hello")],
            credentials: CredentialsDTO(
                openaiApiKey: nil,
                openaiBaseUrl: nil,
                openaiModel: nil,
                geminiApiKey: nil,
                geminiModel: nil
            ),
            engine: "hermes",
            computerUse: true,
            runID: "chat-run-1"
        )

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )
        XCTAssertEqual(object["run_id"] as? String, "chat-run-1")
    }

    func testHermesCancellationResultDecodesTypedPayload() throws {
        let data = Data(
            #"{"run_id":"run-1","status":"confirmed_stopped","confirmed":true,"retryable":false,"message":"Hermes stopped."}"#.utf8
        )

        let result = try JSONDecoder().decode(HermesCancellationResultDTO.self, from: data)

        XCTAssertEqual(
            result,
            HermesCancellationResultDTO(
                runID: "run-1",
                status: "confirmed_stopped",
                confirmed: true,
                retryable: false,
                message: "Hermes stopped."
            )
        )
    }
}

final class HermesReadinessTests: XCTestCase {
    func testSidecarReadyDoesNotMakeMissingHermesUsable() {
        let readiness = HermesReadiness.fromStatus(
            installed: false,
            version: nil,
            detail: "Install Hermes to use Full agent"
        )

        XCTAssertFalse(readiness.isUsable)
        XCTAssertEqual(readiness.detail, "Install Hermes to use Full agent")
    }

    func testInstalledHermesIsUsable() {
        let readiness = HermesReadiness.fromStatus(
            installed: true,
            version: "hermes 1.2.3",
            detail: nil
        )

        XCTAssertTrue(readiness.isUsable)
    }

    func testHermesWithoutUsableVersionIsUnavailable() {
        let readiness = HermesReadiness.fromStatus(
            installed: true,
            version: nil,
            detail: "Hermes version check failed"
        )

        XCTAssertFalse(readiness.isUsable)
        XCTAssertEqual(readiness.detail, "Hermes version check failed")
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
