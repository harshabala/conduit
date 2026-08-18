import Foundation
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

    func testClipboardFallbackInjectedSchedulerObservesDelayedRestoreFailure() throws {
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

        let schedulerObservedFailure = !(restore?() ?? true)

        XCTAssertTrue(schedulerObservedFailure)
        XCTAssertEqual(clipboard.value, "user value")
    }

    func testClipboardFallbackDoesNotRestoreUserChangeThatArrivedBeforeScheduling() throws {
        let target = makeTarget()
        let clipboard = TestClipboard(
            value: "before",
            userChangeDuringReplacement: "user value"
        )
        var restore: (() -> Bool)?

        _ = try ActionExecutor.performClipboardFallback(
            text: "inserted",
            appName: "TextEdit",
            target: target,
            clipboard: clipboard,
            targetActivator: TestTargetActivator { _ in true },
            eventPoster: TestPasteEventPoster { true },
            scheduleRestore: { restore = $0 }
        )

        XCTAssertFalse(restore?() ?? true)
        XCTAssertEqual(clipboard.value, "user value")
    }

    func testClipboardFallbackAbortDoesNotRestoreUserChangeBeforeSynchronousRestore() {
        let target = makeTarget()
        let clipboard = TestClipboard(
            value: "before",
            userChangeDuringReplacement: "user value"
        )

        XCTAssertThrowsError(try ActionExecutor.performClipboardFallback(
            text: "inserted",
            appName: "TextEdit",
            target: target,
            clipboard: clipboard,
            targetActivator: TestTargetActivator { _ in true },
            eventPoster: TestPasteEventPoster { false },
            scheduleRestore: { _ in }
        )) { error in
            XCTAssertEqual(
                (error as? ActionExecutorError)?.errorDescription,
                "Couldn’t post paste event; clipboard changed before restore"
            )
        }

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

        XCTAssertFalse(clipboard.replace(with: nil).succeeded)
        XCTAssertEqual(pasteboard.events, ["clear"])
    }

    func testSystemClipboardSnapshotRestoresAllRepresentations() {
        let original = ActionExecutorPasteboardSnapshot(items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data("before".utf8)
                ),
                ActionExecutorPasteboardRepresentation(
                    type: "public.png",
                    data: Data([0x89, 0x50, 0x4E, 0x47])
                )
            ])
        ])
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearAdvancesChangeCount: true,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(clipboard.snapshot(), original)
        let replacement = clipboard.replace(with: "bridge")
        XCTAssertTrue(replacement.succeeded)
        XCTAssertEqual(replacement.beforeChangeCount, 12)
        XCTAssertEqual(replacement.afterChangeCount, 13)
        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: replacement.afterChangeCount),
            .restored
        )
        XCTAssertEqual(pasteboard.items, original.items)
    }

    func testSystemClipboardSnapshotRetainsMissingRepresentationAndReportsRestoreFailure() {
        let original = ActionExecutorPasteboardSnapshot(items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(type: "public.file-url", data: nil)
            ])
        ])
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearAdvancesChangeCount: true,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(clipboard.snapshot(), original)
        XCTAssertFalse(clipboard.snapshot().isRestorable)

        let replacement = clipboard.replace(with: "bridge")
        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: replacement.afterChangeCount),
            .failed
        )
        XCTAssertEqual(
            pasteboard.items,
            [ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data("bridge".utf8)
                )
            ])]
        )
    }

    func testSystemClipboardRestoreRejectsChangedPasteboardBeforeClearing() {
        let original = ActionExecutorPasteboardSnapshot(items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data("before".utf8)
                )
            ])
        ])
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearAdvancesChangeCount: true,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)
        let replacement = clipboard.replace(with: "bridge")
        pasteboard.simulateUserChange(to: "user value")

        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: replacement.afterChangeCount),
            .clipboardChanged
        )
        XCTAssertEqual(
            pasteboard.items,
            [ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data("user value".utf8)
                )
            ])]
        )
        XCTAssertEqual(pasteboard.events, ["clear", "set:bridge"])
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
    private let userChangeDuringReplacement: String?
    private var snapshotValue: ActionExecutorPasteboardSnapshot

    init(
        value: String?,
        failedReplacementAttempts: Set<Int> = [],
        changeCount: Int = 0,
        userChangeDuringReplacement: String? = nil,
        snapshot: ActionExecutorPasteboardSnapshot? = nil
    ) {
        self.value = value
        self.changeCount = changeCount
        self.failedReplacementAttempts = failedReplacementAttempts
        self.userChangeDuringReplacement = userChangeDuringReplacement
        self.snapshotValue = snapshot ?? Self.snapshot(for: value)
    }

    func snapshot() -> ActionExecutorPasteboardSnapshot {
        snapshotValue
    }

    @discardableResult
    func replace(with value: String?) -> ActionExecutorClipboardMutationResult {
        replacementAttempt += 1
        guard !failedReplacementAttempts.contains(replacementAttempt) else {
            events.append("clipboard-failed:\(value ?? "nil")")
            return ActionExecutorClipboardMutationResult(
                succeeded: false,
                beforeChangeCount: changeCount,
                afterChangeCount: changeCount
            )
        }
        let beforeChangeCount = changeCount
        self.value = value
        snapshotValue = Self.snapshot(for: value)
        changeCount += 1
        let afterChangeCount = changeCount
        events.append("clipboard:\(value ?? "nil")")
        if let userChangeDuringReplacement {
            simulateUserChange(to: userChangeDuringReplacement)
        }
        return ActionExecutorClipboardMutationResult(
            succeeded: true,
            beforeChangeCount: beforeChangeCount,
            afterChangeCount: afterChangeCount
        )
    }

    @discardableResult
    func restore(
        _ snapshot: ActionExecutorPasteboardSnapshot,
        expectedChangeCount: Int
    ) -> ActionExecutorClipboardRestoreResult {
        guard changeCount == expectedChangeCount else {
            events.append("clipboard-restore-skipped")
            return .clipboardChanged
        }
        replacementAttempt += 1
        guard !failedReplacementAttempts.contains(replacementAttempt) else {
            events.append("clipboard-restore-failed")
            return .failed
        }
        snapshotValue = snapshot
        value = Self.stringValue(from: snapshot)
        changeCount += 1
        events.append("clipboard:\(value ?? "nil")")
        return .restored
    }

    func simulateUserChange(to value: String?) {
        self.value = value
        snapshotValue = Self.snapshot(for: value)
        changeCount += 1
    }

    private static func snapshot(for value: String?) -> ActionExecutorPasteboardSnapshot {
        guard let value else { return ActionExecutorPasteboardSnapshot(items: []) }
        return ActionExecutorPasteboardSnapshot(items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data(value.utf8)
                )
            ])
        ])
    }

    private static func stringValue(from snapshot: ActionExecutorPasteboardSnapshot) -> String? {
        guard let representation = snapshot.items.first?.representations.first(where: {
            $0.type == NSPasteboard.PasteboardType.string.rawValue
        }) else {
            return nil
        }
        return String(data: representation.data, encoding: .utf8)
    }
}

private final class TestPasteboard: ActionExecutorPasteboard {
    var changeCount: Int
    let clearAdvancesChangeCount: Bool
    var events: [String] = []
    private(set) var items: [ActionExecutorPasteboardItemSnapshot]

    init(
        changeCount: Int,
        clearAdvancesChangeCount: Bool,
        items: [ActionExecutorPasteboardItemSnapshot] = []
    ) {
        self.changeCount = changeCount
        self.clearAdvancesChangeCount = clearAdvancesChangeCount
        self.items = items
    }

    func actionExecutorItems() -> [ActionExecutorPasteboardItemSnapshot] {
        items
    }

    @discardableResult
    func clearContents() -> Int {
        events.append("clear")
        items = []
        if clearAdvancesChangeCount {
            changeCount += 1
        }
        return changeCount
    }

    @discardableResult
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool {
        events.append("set:\(string)")
        items = [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: type.rawValue,
                    data: Data(string.utf8)
                )
            ])
        ]
        return true
    }

    @discardableResult
    func write(_ items: [ActionExecutorPasteboardItemSnapshot]) -> Bool {
        self.items = items
        events.append("write:\(items.count)")
        return true
    }

    func simulateUserChange(to value: String) {
        items = [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data(value.utf8)
                )
            ])
        ]
        changeCount += 1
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
