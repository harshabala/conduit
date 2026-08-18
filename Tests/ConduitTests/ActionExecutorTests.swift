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

    func testClipboardFallbackSkipsDelayedRestoreAfterUserClipboardChange() throws {
        let target = makeTarget()
        let clipboard = TestClipboard(value: "before")
        var restore: (() -> Bool)?
        let eventPoster = TestPasteEventPoster { true }

        _ = try ActionExecutor.performClipboardFallback(
            text: "inserted",
            appName: "TextEdit",
            target: target,
            clipboard: clipboard,
            targetActivator: TestTargetActivator { _ in true },
            eventPoster: eventPoster,
            scheduleRestore: { restore = $0 }
        )

        clipboard.simulateUserChange(to: "user value")

        XCTAssertFalse(restore?() ?? true)
        XCTAssertEqual(clipboard.value, "user value")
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

    func testClipboardFallbackReportsReplacementWriteFailure() {
        let target = makeTarget()
        let clipboard = TestClipboard(value: "before", failedReplacementAttempts: [1])
        let activator = TestTargetActivator { _ in true }
        var didPostPaste = false
        let eventPoster = TestPasteEventPoster {
            didPostPaste = true
            return true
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
                "Couldn’t update clipboard"
            )
        }

        XCTAssertFalse(didPostPaste)
        XCTAssertEqual(clipboard.value, "before")
    }

    func testClipboardFallbackReportsRestoreFailureAfterPasteAbort() {
        let target = makeTarget()
        let clipboard = TestClipboard(value: "before", failedReplacementAttempts: [2])
        let activator = TestTargetActivator { _ in true }
        let eventPoster = TestPasteEventPoster { false }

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
                "Couldn’t post paste event; couldn’t restore clipboard"
            )
        }

        XCTAssertEqual(clipboard.value, "inserted")
    }

    func testSystemClipboardReportsClearFailureWhenRestoringNil() {
        let pasteboard = TestPasteboard(changeCount: 12, clearAdvancesChangeCount: false)
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertFalse(clipboard.replace(with: nil))
        XCTAssertEqual(pasteboard.events, ["clear"])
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
    private(set) var changeCount: Int
    var events: [String] = []
    private var replacementAttempt = 0
    private let failedReplacementAttempts: Set<Int>

    init(value: String?, failedReplacementAttempts: Set<Int> = [], changeCount: Int = 0) {
        self.value = value
        self.changeCount = changeCount
        self.failedReplacementAttempts = failedReplacementAttempts
    }

    func string() -> String? {
        value
    }

    @discardableResult
    func replace(with value: String?) -> Bool {
        replacementAttempt += 1
        guard !failedReplacementAttempts.contains(replacementAttempt) else {
            events.append("clipboard-failed:\(value ?? "nil")")
            return false
        }
        self.value = value
        changeCount += 1
        events.append("clipboard:\(value ?? "nil")")
        return true
    }

    func simulateUserChange(to value: String?) {
        self.value = value
        changeCount += 1
    }
}

private final class TestPasteboard: ActionExecutorPasteboard {
    var changeCount: Int
    let clearAdvancesChangeCount: Bool
    var events: [String] = []

    init(changeCount: Int, clearAdvancesChangeCount: Bool) {
        self.changeCount = changeCount
        self.clearAdvancesChangeCount = clearAdvancesChangeCount
    }

    func string(forType: NSPasteboard.PasteboardType) -> String? {
        nil
    }

    @discardableResult
    func clearContents() -> Int {
        events.append("clear")
        if clearAdvancesChangeCount {
            changeCount += 1
        }
        return changeCount
    }

    @discardableResult
    func setString(_ string: String, forType: NSPasteboard.PasteboardType) -> Bool {
        events.append("set:\(string)")
        return true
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
