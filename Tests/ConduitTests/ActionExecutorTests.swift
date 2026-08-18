import XCTest
@testable import Conduit

final class ActionExecutorTests: XCTestCase {
    func testCapturedTargetValidityRejectsMissingOrReusedProcess() {
        let target = FocusedAppTarget(
            context: FocusedAppContext(
                bundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: "Notes",
                secureFieldActive: false,
                isExcluded: false,
                axTrusted: true,
                updatedAt: Date(),
                processID: 42
            ),
            processID: 42
        )

        XCTAssertTrue(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: "com.apple.TextEdit",
            isTerminated: false
        ))
        XCTAssertFalse(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: nil,
            isTerminated: true
        ))
        XCTAssertFalse(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: "com.apple.Notes",
            isTerminated: false
        ))
    }

    func testCapturedTargetValidityRejectsMismatchedCapturedProcessID() {
        let target = FocusedAppTarget(
            context: FocusedAppContext(
                bundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: "Notes",
                secureFieldActive: false,
                isExcluded: false,
                axTrusted: true,
                updatedAt: Date(),
                processID: 42
            ),
            processID: 43
        )

        XCTAssertFalse(ActionExecutor.isValidCapturedTarget(
            target,
            runningBundleID: "com.apple.TextEdit",
            isTerminated: false
        ))
    }

    func testClipboardFallbackReactivatesCapturedTargetBeforePostingPaste() throws {
        let target = makeTarget()
        let clipboard = TestClipboard(value: "before")
        let activator = TestTargetActivator { processID in
            clipboard.events.append("activate:\(processID)")
            return true
        }
        let eventPoster = TestPasteEventPoster {
            clipboard.events.append("paste")
            return true
        }

        let evidence = try ActionExecutor.performClipboardFallback(
            text: "inserted",
            appName: "TextEdit",
            target: target,
            clipboard: clipboard,
            targetActivator: activator,
            eventPoster: eventPoster,
            scheduleRestore: { _ in }
        )

        XCTAssertEqual(evidence, "Pasted 8 characters into TextEdit (clipboard bridge)")
        XCTAssertEqual(clipboard.events, ["activate:42", "clipboard:inserted", "paste"])
        XCTAssertEqual(clipboard.value, "inserted")
    }

    func testClipboardFallbackAbortRestoresClipboardWithoutLeavingMutation() {
        let target = makeTarget()
        let clipboard = TestClipboard(value: "before")
        let activator = TestTargetActivator { processID in
            clipboard.events.append("activate:\(processID)")
            return true
        }
        let eventPoster = TestPasteEventPoster {
            clipboard.events.append("paste")
            return false
        }

        XCTAssertThrowsError(try ActionExecutor.performClipboardFallback(
            text: "inserted",
            appName: "TextEdit",
            target: target,
            clipboard: clipboard,
            targetActivator: activator,
            eventPoster: eventPoster,
            scheduleRestore: { _ in }
        )) { error in
            XCTAssertEqual(
                (error as? ActionExecutorError)?.errorDescription,
                "Couldn’t post paste event"
            )
        }

        XCTAssertEqual(
            clipboard.events,
            ["activate:42", "clipboard:inserted", "paste", "clipboard:before"]
        )
        XCTAssertEqual(clipboard.value, "before")
    }

    private func makeTarget() -> FocusedAppTarget {
        FocusedAppTarget(
            context: FocusedAppContext(
                bundleID: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: "Notes",
                secureFieldActive: false,
                isExcluded: false,
                axTrusted: true,
                updatedAt: Date(),
                processID: 42
            ),
            processID: 42
        )
    }
}

private final class TestClipboard: ActionExecutorClipboard {
    var value: String?
    var events: [String] = []

    init(value: String?) {
        self.value = value
    }

    func string() -> String? {
        value
    }

    func replace(with value: String?) {
        self.value = value
        events.append("clipboard:\(value ?? "nil")")
    }
}

private struct TestTargetActivator: ActionExecutorTargetActivator {
    let handler: (Int32) -> Bool

    func activate(processID: Int32) -> Bool {
        handler(processID)
    }
}

private struct TestPasteEventPoster: ActionExecutorPasteEventPoster {
    let handler: () -> Bool

    func postPaste() -> Bool {
        handler()
    }
}
