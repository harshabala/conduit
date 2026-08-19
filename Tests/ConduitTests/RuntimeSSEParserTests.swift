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
            tracker.consume(.runtimeError(code: "provider", message: "failed")),
            .runtimeFailed(code: "provider", message: "failed")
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
