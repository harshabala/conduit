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

    func testClipboardFallbackRefusesToReplaceWhenSnapshotIsUnstable() {
        let target = makeTarget()
        let clipboard = TestClipboard(
            value: "before",
            snapshot: ActionExecutorPasteboardSnapshot(
                items: TestClipboard.snapshot(for: "before").items,
                changeCount: 0,
                isStable: false
            )
        )

        XCTAssertThrowsError(try ActionExecutor.performClipboardFallback(
            text: "inserted",
            appName: "TextEdit",
            target: target,
            clipboard: clipboard,
            targetActivator: TestTargetActivator { _ in true },
            eventPoster: TestPasteEventPoster { true },
            scheduleRestore: { _ in }
        )) { error in
            XCTAssertEqual(
                (error as? ActionExecutorError)?.errorDescription,
                "Couldn’t read clipboard safely; it changed during snapshot"
            )
        }

        XCTAssertEqual(clipboard.replaceCallCount, 0)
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
        let pasteboard = TestPasteboard(changeCount: 12, clearChangeCount: 0)
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertFalse(
            clipboard.replace(with: nil, expectedChangeCount: 12).succeeded
        )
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
        ], changeCount: 12)
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 1,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(clipboard.snapshot(), original)
        let replacement = clipboard.replace(
            with: "bridge",
            expectedChangeCount: original.changeCount
        )
        XCTAssertTrue(replacement.succeeded)
        XCTAssertEqual(replacement.beforeChangeCount, 12)
        XCTAssertEqual(replacement.afterChangeCount, 13)
        XCTAssertEqual(pasteboard.changeCount, 13)
        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: replacement.afterChangeCount),
            .restored
        )
        XCTAssertEqual(pasteboard.items, original.items)
        XCTAssertEqual(pasteboard.changeCount, 14)
    }

    func testSystemClipboardSnapshotMarksEnumerationRaceUnstable() {
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 1,
            changesDuringEnumeration: true,
            items: TestClipboard.snapshot(for: "before").items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        let snapshot = clipboard.snapshot()

        XCTAssertFalse(snapshot.isStable)
        XCTAssertEqual(snapshot.changeCount, 12)
    }

    func testSystemClipboardReplacementRejectsChangedSnapshotBeforeClearing() {
        let original = ActionExecutorPasteboardSnapshot(
            items: TestClipboard.snapshot(for: "before").items,
            changeCount: 12
        )
        let pasteboard = TestPasteboard(
            changeCount: 13,
            clearChangeCount: 1,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        let replacement = clipboard.replace(
            with: "bridge",
            expectedChangeCount: original.changeCount
        )

        XCTAssertFalse(replacement.succeeded)
        XCTAssertEqual(replacement.beforeChangeCount, 13)
        XCTAssertEqual(replacement.afterChangeCount, 13)
        XCTAssertEqual(pasteboard.events, [])
        XCTAssertEqual(pasteboard.items, original.items)
    }

    func testSystemClipboardSnapshotRetainsMissingRepresentationAndReportsRestoreFailure() {
        let original = ActionExecutorPasteboardSnapshot(items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(type: "public.file-url", data: nil)
            ])
        ], changeCount: 12)
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 1,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(clipboard.snapshot(), original)
        XCTAssertFalse(clipboard.snapshot().isRestorable)

        let replacement = clipboard.replace(
            with: "bridge",
            expectedChangeCount: original.changeCount
        )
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

    func testSystemClipboardRestoreRequiresExactClearProgression() {
        let original = ActionExecutorPasteboardSnapshot(
            items: TestClipboard.snapshot(for: "before").items,
            changeCount: 12
        )
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 2,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: original.changeCount),
            .clipboardChanged
        )
        XCTAssertEqual(pasteboard.events, ["clear"])
    }

    func testSystemClipboardRestoreDetectsChangeAfterWrite() {
        let original = ActionExecutorPasteboardSnapshot(
            items: TestClipboard.snapshot(for: "before").items,
            changeCount: 12
        )
        let pasteboard = TestPasteboard(
            changeCount: 14,
            clearChangeCount: 1,
            changesDuringWrite: true,
            items: TestClipboard.snapshot(for: "bridge").items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: 14),
            .clipboardChanged
        )
        XCTAssertEqual(pasteboard.stringValue, "user value")
        XCTAssertEqual(pasteboard.events, ["clear", "write:1", "user-change:user value"])
    }

    func testSystemClipboardRestoreReportsWriteFailure() {
        let original = ActionExecutorPasteboardSnapshot(
            items: TestClipboard.snapshot(for: "before").items,
            changeCount: 12
        )
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 1,
            writeSucceeds: false,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: original.changeCount),
            .failed
        )
        XCTAssertEqual(pasteboard.events, ["clear", "write:1"])
    }

    func testSystemClipboardRestoresEmptySnapshotAfterExactClear() {
        let original = ActionExecutorPasteboardSnapshot(items: [], changeCount: 12)
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 1,
            items: TestClipboard.snapshot(for: "bridge").items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)

        XCTAssertEqual(
            clipboard.restore(original, expectedChangeCount: original.changeCount),
            .restored
        )
        XCTAssertTrue(pasteboard.items.isEmpty)
        XCTAssertEqual(pasteboard.events, ["clear"])
    }

    func testSystemClipboardRestoreRejectsChangedPasteboardBeforeClearing() {
        let original = ActionExecutorPasteboardSnapshot(items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data("before".utf8)
                )
            ])
        ], changeCount: 12)
        let pasteboard = TestPasteboard(
            changeCount: 12,
            clearChangeCount: 1,
            items: original.items
        )
        let clipboard = SystemActionExecutorClipboard(pasteboard: pasteboard)
        let replacement = clipboard.replace(
            with: "bridge",
            expectedChangeCount: original.changeCount
        )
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
        XCTAssertEqual(
            pasteboard.events,
            ["clear", "set:bridge", "user-change:user value"]
        )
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
    private(set) var replaceCallCount = 0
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
        self.snapshotValue = snapshot ?? Self.snapshot(for: value, changeCount: changeCount)
    }

    func snapshot() -> ActionExecutorPasteboardSnapshot {
        snapshotValue
    }

    @discardableResult
    func replace(
        with value: String?,
        expectedChangeCount: Int
    ) -> ActionExecutorClipboardMutationResult {
        replaceCallCount += 1
        guard changeCount == expectedChangeCount else {
            return ActionExecutorClipboardMutationResult(
                succeeded: false,
                beforeChangeCount: changeCount,
                afterChangeCount: changeCount
            )
        }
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
        changeCount += 1
        if value != nil {
            changeCount += 1
        }
        snapshotValue = Self.snapshot(for: value, changeCount: changeCount)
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
        changeCount += 1
        snapshotValue = Self.snapshot(for: value, changeCount: changeCount)
    }

    fileprivate static func snapshot(
        for value: String?,
        changeCount: Int = 0,
        isStable: Bool = true
    ) -> ActionExecutorPasteboardSnapshot {
        guard let value else {
            return ActionExecutorPasteboardSnapshot(
                items: [],
                changeCount: changeCount,
                isStable: isStable
            )
        }
        return ActionExecutorPasteboardSnapshot(
            items: [
            ActionExecutorPasteboardItemSnapshot(representations: [
                ActionExecutorPasteboardRepresentation(
                    type: NSPasteboard.PasteboardType.string.rawValue,
                    data: Data(value.utf8)
                )
            ])
            ],
            changeCount: changeCount,
            isStable: isStable
        )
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
    let clearChangeCount: Int
    let changesDuringEnumeration: Bool
    let changesDuringWrite: Bool
    let writeSucceeds: Bool
    var events: [String] = []
    private(set) var items: [ActionExecutorPasteboardItemSnapshot]

    var stringValue: String? {
        guard let data = items.first?.representations.first(where: {
            $0.type == NSPasteboard.PasteboardType.string.rawValue
        })?.data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    init(
        changeCount: Int,
        clearChangeCount: Int,
        changesDuringEnumeration: Bool = false,
        changesDuringWrite: Bool = false,
        writeSucceeds: Bool = true,
        items: [ActionExecutorPasteboardItemSnapshot] = []
    ) {
        self.changeCount = changeCount
        self.clearChangeCount = clearChangeCount
        self.changesDuringEnumeration = changesDuringEnumeration
        self.changesDuringWrite = changesDuringWrite
        self.writeSucceeds = writeSucceeds
        self.items = items
    }

    func actionExecutorItems() -> [ActionExecutorPasteboardItemSnapshot] {
        if changesDuringEnumeration {
            changeCount += 1
        }
        items
    }

    @discardableResult
    func clearContents() -> Int {
        events.append("clear")
        items = []
        changeCount += clearChangeCount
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
        events.append("write:\(items.count)")
        guard writeSucceeds else { return false }
        self.items = items
        if changesDuringWrite {
            simulateUserChange(to: "user value")
        }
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
        events.append("user-change:\(value)")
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
