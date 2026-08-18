import AppKit
import ApplicationServices
import Foundation

struct ActionExecutorPasteboardRepresentation: Equatable {
    let type: String
    let data: Data?
}

struct ActionExecutorPasteboardItemSnapshot: Equatable {
    let representations: [ActionExecutorPasteboardRepresentation]

    var isRestorable: Bool {
        representations.allSatisfy { $0.data != nil }
    }
}

struct ActionExecutorPasteboardSnapshot: Equatable {
    let items: [ActionExecutorPasteboardItemSnapshot]

    var isRestorable: Bool {
        items.allSatisfy(\.isRestorable)
    }
}

struct ActionExecutorClipboardMutationResult: Equatable {
    let succeeded: Bool
    let beforeChangeCount: Int
    let afterChangeCount: Int
}

enum ActionExecutorClipboardRestoreResult: Equatable {
    case restored
    case clipboardChanged
    case failed
}

protocol ActionExecutorClipboard {
    func snapshot() -> ActionExecutorPasteboardSnapshot
    @discardableResult
    func replace(with value: String?) -> ActionExecutorClipboardMutationResult
    @discardableResult
    func restore(
        _ snapshot: ActionExecutorPasteboardSnapshot,
        expectedChangeCount: Int
    ) -> ActionExecutorClipboardRestoreResult
}

protocol ActionExecutorPasteboard {
    var changeCount: Int { get }
    func actionExecutorItems() -> [ActionExecutorPasteboardItemSnapshot]
    @discardableResult
    func clearContents() -> Int
    @discardableResult
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool
    @discardableResult
    func write(_ items: [ActionExecutorPasteboardItemSnapshot]) -> Bool
}

extension NSPasteboard: ActionExecutorPasteboard {
    func actionExecutorItems() -> [ActionExecutorPasteboardItemSnapshot] {
        (pasteboardItems ?? []).map { item in
            ActionExecutorPasteboardItemSnapshot(
                representations: item.types.map { type in
                    ActionExecutorPasteboardRepresentation(
                        type: type.rawValue,
                        data: item.data(forType: type)
                    )
                }
            )
        }
    }

    @discardableResult
    func write(_ items: [ActionExecutorPasteboardItemSnapshot]) -> Bool {
        guard !items.isEmpty else { return true }
        let pasteboardItems = items.compactMap { snapshot -> NSPasteboardItem? in
            let item = NSPasteboardItem()
            for representation in snapshot.representations {
                let type = NSPasteboard.PasteboardType(rawValue: representation.type)
                guard let data = representation.data,
                      item.setData(data, forType: type) else {
                    return nil
                }
            }
            return item
        }
        guard pasteboardItems.count == items.count else { return false }
        return writeObjects(pasteboardItems)
    }
}

protocol ActionExecutorTargetActivator {
    func activate(processID: Int32) -> Bool
}

protocol ActionExecutorPasteEventPoster {
    func postPaste() -> Bool
}

struct SystemActionExecutorClipboard: ActionExecutorClipboard {
    private let pasteboard: ActionExecutorPasteboard

    init(pasteboard: ActionExecutorPasteboard = NSPasteboard.general) {
        self.pasteboard = pasteboard
    }

    func snapshot() -> ActionExecutorPasteboardSnapshot {
        ActionExecutorPasteboardSnapshot(items: pasteboard.actionExecutorItems())
    }

    @discardableResult
    func replace(with value: String?) -> ActionExecutorClipboardMutationResult {
        let beforeChangeCount = pasteboard.changeCount
        let afterClearChangeCount = pasteboard.clearContents()
        guard afterClearChangeCount > beforeChangeCount else {
            return ActionExecutorClipboardMutationResult(
                succeeded: false,
                beforeChangeCount: beforeChangeCount,
                afterChangeCount: afterClearChangeCount
            )
        }
        let succeeded: Bool
        if let value {
            succeeded = pasteboard.setString(value, forType: .string)
        } else {
            succeeded = true
        }
        return ActionExecutorClipboardMutationResult(
            succeeded: succeeded,
            beforeChangeCount: beforeChangeCount,
            afterChangeCount: pasteboard.changeCount
        )
    }

    @discardableResult
    func restore(
        _ snapshot: ActionExecutorPasteboardSnapshot,
        expectedChangeCount: Int
    ) -> ActionExecutorClipboardRestoreResult {
        guard pasteboard.changeCount == expectedChangeCount else {
            return .clipboardChanged
        }
        guard snapshot.isRestorable else { return .failed }
        guard pasteboard.clearContents() > expectedChangeCount else { return .failed }
        return pasteboard.write(snapshot.items) ? .restored : .failed
    }
}

private struct RunningApplicationTargetActivator: ActionExecutorTargetActivator {
    func activate(processID: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid_t(processID)),
              !app.isTerminated else {
            return false
        }
        return app.activate()
    }
}

private struct CGEventPasteEventPoster: ActionExecutorPasteEventPoster {
    func postPaste() -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let keyVDown = CGEvent(
            keyboardEventSource: source,
            virtualKey: 0x09,
            keyDown: true
        ),
        let keyVUp = CGEvent(
            keyboardEventSource: source,
            virtualKey: 0x09,
            keyDown: false
        ) else {
            return false
        }
        keyVDown.flags = .maskCommand
        keyVUp.flags = .maskCommand
        keyVDown.post(tap: .cghidEventTap)
        keyVUp.post(tap: .cghidEventTap)
        return true
    }
}

enum ActionExecutorError: LocalizedError {
    case invalidPayload
    case appNotFound(String)
    case notTrusted
    case unsafeFrontApp(String)
    case axFailed(String)
    case capturedTargetUnavailable(String)
    case blocked(String)

    var errorDescription: String? {
        switch self {
        case .invalidPayload: return "Missing or invalid action parameters"
        case .appNotFound(let b): return "App not found: \(b)"
        case .notTrusted: return "Accessibility permission required — open System Settings → Privacy → Accessibility"
        case .unsafeFrontApp(let n): return "Insert text only allowed in Notes or TextEdit (front: \(n))"
        case .axFailed(let m): return m
        case .capturedTargetUnavailable(let m): return m
        case .blocked(let m): return m
        }
    }

    var needsAccessibilityRecovery: Bool {
        if case .notTrusted = self { return true }
        return false
    }
}

/// Executes allowlisted native actions. No shell, no arbitrary scripts.
enum ActionExecutor {
    static let safeInsertBundles: Set<String> = [
        "com.apple.Notes",
        "com.apple.TextEdit"
    ]

    static func run(_ action: ConduitAction, target: FocusedAppTarget? = nil) async throws -> String {
        switch action.kind {
        case .openApp:
            return try await openApp(action.payload)
        case .openURL:
            return try openURL(action.payload)
        case .revealInFinder:
            return try revealInFinder(action.payload)
        case .createTextEditDocument:
            return try await createTextEditDocument(action.payload)
        case .insertTextFrontApp:
            return try insertTextFrontApp(action.payload, target: target)
        case .prepareMailto:
            return try prepareMailto(action.payload)
        case .copyToClipboard:
            return try copyToClipboard(action.payload)
        case .computerUseConsent:
            throw ActionExecutorError.blocked(
                "Computer-use consent is not executable via ActionExecutor"
            )
        }
    }

    // MARK: Implementations

    private static func openApp(_ p: ActionPayload) async throws -> String {
        guard let bundle = p.bundleID, !bundle.isEmpty else { throw ActionExecutorError.invalidPayload }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            throw ActionExecutorError.appNotFound(bundle)
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        return "Opened \(p.appName ?? bundle)"
    }

    private static func openURL(_ p: ActionPayload) throws -> String {
        guard let s = p.urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: s),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "mailto" else {
            throw ActionExecutorError.invalidPayload
        }
        // Block obvious file: and shell-like schemes
        if scheme == "file" || scheme == "javascript" {
            throw ActionExecutorError.blocked("Scheme not allowed: \(scheme)")
        }
        NSWorkspace.shared.open(url)
        return "Opened URL \(s)"
    }

    private static func revealInFinder(_ p: ActionPayload) throws -> String {
        guard let path = p.path, !path.isEmpty else { throw ActionExecutorError.invalidPayload }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ActionExecutorError.axFailed("Path does not exist: \(url.path)")
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return "Revealed \(url.path)"
    }

    private static func createTextEditDocument(_ p: ActionPayload) async throws -> String {
        let text = p.text ?? ""
        let dir = FileManager.default.temporaryDirectory
        let name = "Conduit-\(Int(Date().timeIntervalSince1970)).txt"
        let file = dir.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            try await NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: config)
        } else {
            NSWorkspace.shared.open(file)
        }
        return "Created and opened TextEdit document at \(file.path)"
    }

    private static func insertTextFrontApp(_ p: ActionPayload, target: FocusedAppTarget?) throws -> String {
        guard let text = p.text, !text.isEmpty else { throw ActionExecutorError.invalidPayload }
        guard AXIsProcessTrusted() else { throw ActionExecutorError.notTrusted }
        let resolvedTarget: FocusedAppTarget
        if let target {
            resolvedTarget = target
        } else {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  let bundle = app.bundleIdentifier else {
                throw ActionExecutorError.axFailed("No frontmost app")
            }
            let context = FocusedAppContext(
                bundleID: bundle,
                appName: app.localizedName ?? bundle,
                windowTitle: "",
                secureFieldActive: false,
                isExcluded: false,
                axTrusted: true,
                updatedAt: Date(),
                processID: Int32(app.processIdentifier)
            )
            resolvedTarget = FocusedAppTarget(
                context: context,
                processID: Int32(app.processIdentifier)
            )
        }
        let bundle = resolvedTarget.context.bundleID
        let appName = resolvedTarget.context.appName
        guard let runningApp = NSRunningApplication(processIdentifier: pid_t(resolvedTarget.processID)),
              Self.isValidCapturedTarget(
                  resolvedTarget,
                  runningBundleID: runningApp.bundleIdentifier,
                  isTerminated: runningApp.isTerminated
              ) else {
            throw ActionExecutorError.capturedTargetUnavailable(
                "The captured target is no longer available — focus Notes or TextEdit and try again"
            )
        }
        guard safeInsertBundles.contains(bundle) else {
            throw ActionExecutorError.unsafeFrontApp(appName)
        }

        let appEl = AXUIElementCreateApplication(pid_t(resolvedTarget.processID))
        var focused: CFTypeRef?
        let st = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused)
        guard st == .success, let focused else {
            // Fallback: paste via clipboard + Cmd+V (still only after app check)
            return try pasteViaClipboard(text, appName: appName, target: resolvedTarget)
        }
        let el = focused as! AXUIElement
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
        if let role = roleRef as? String, role == "AXSecureTextField" {
            throw ActionExecutorError.blocked("Refusing to type into a secure field")
        }
        let set = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, text as CFTypeRef)
        if set == .success {
            return "Inserted \(text.count) characters into \(appName)"
        }
        return try pasteViaClipboard(text, appName: appName, target: resolvedTarget)
    }

    private static func pasteViaClipboard(
        _ text: String,
        appName: String,
        target: FocusedAppTarget
    ) throws -> String {
        guard let app = NSRunningApplication(processIdentifier: pid_t(target.processID)),
              isValidCapturedTarget(
                  target,
                  runningBundleID: app.bundleIdentifier,
                  isTerminated: app.isTerminated
              ) else {
            throw ActionExecutorError.capturedTargetUnavailable(
                "The captured target could not be focused — focus Notes or TextEdit and try again"
            )
        }

        return try performClipboardFallback(
            text: text,
            appName: appName,
            target: target,
            clipboard: SystemActionExecutorClipboard(),
            targetActivator: RunningApplicationTargetActivator(),
            eventPoster: CGEventPasteEventPoster()
        )
    }

    static func performClipboardFallback(
        text: String,
        appName: String,
        target: FocusedAppTarget,
        clipboard: ActionExecutorClipboard,
        targetActivator: ActionExecutorTargetActivator,
        eventPoster: ActionExecutorPasteEventPoster,
        scheduleRestore: @escaping (@escaping () -> Bool) -> Void = { restore in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if !restore() {
                    NSLog("Conduit: Delayed clipboard restore reported failure")
                }
            }
        }
    ) throws -> String {
        guard targetActivator.activate(processID: target.processID) else {
            throw ActionExecutorError.capturedTargetUnavailable(
                "The captured target could not be focused — focus Notes or TextEdit and try again"
            )
        }

        let previous = clipboard.snapshot()
        let replacement = clipboard.replace(with: text)
        guard replacement.succeeded else {
            guard clipboard.restore(
                previous,
                expectedChangeCount: replacement.afterChangeCount
            ) == .restored else {
                throw ActionExecutorError.blocked(
                    "Couldn’t update clipboard; couldn’t restore clipboard"
                )
            }
            throw ActionExecutorError.blocked("Couldn’t update clipboard")
        }
        guard eventPoster.postPaste() else {
            switch clipboard.restore(
                previous,
                expectedChangeCount: replacement.afterChangeCount
            ) {
            case .clipboardChanged:
                throw ActionExecutorError.blocked(
                    "Couldn’t post paste event; clipboard changed before restore"
                )
            case .failed:
                throw ActionExecutorError.blocked(
                    "Couldn’t post paste event; couldn’t restore clipboard"
                )
            case .restored:
                throw ActionExecutorError.blocked("Couldn’t post paste event")
            }
        }
        scheduleRestore {
            switch clipboard.restore(
                previous,
                expectedChangeCount: replacement.afterChangeCount
            ) {
            case .clipboardChanged:
                NSLog("Conduit: Skipping clipboard restore because the clipboard changed after paste")
                return false
            case .failed:
                NSLog("Conduit: Couldn’t restore clipboard after paste")
                return false
            case .restored:
                return true
            }
        }
        return "Pasted \(text.count) characters into \(appName) (clipboard bridge)"
    }

    /// Keeps a captured PID from being reused for a different process before
    /// an action reaches the clipboard bridge.
    static func isValidCapturedTarget(
        _ target: FocusedAppTarget,
        runningBundleID: String?,
        isTerminated: Bool
    ) -> Bool {
        target.processID > 0
            && target.context.processID == target.processID
            && !target.context.bundleID.isEmpty
            && !isTerminated
            && runningBundleID == target.context.bundleID
    }

    private static func prepareMailto(_ p: ActionPayload) throws -> String {
        let to = (p.emailTo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = p.emailSubject ?? ""
        let body = p.emailBody ?? ""
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = to
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body)
        ]
        guard let url = components.url else { throw ActionExecutorError.invalidPayload }
        NSWorkspace.shared.open(url)
        return "Opened mail draft to \(to.isEmpty ? "(no recipient)" : to) — send remains manual"
    }

    private static func copyToClipboard(_ p: ActionPayload) throws -> String {
        guard let text = p.text else { throw ActionExecutorError.invalidPayload }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        return "Copied \(text.count) characters to clipboard"
    }

    static func fingerprint(kind: ActionKind, payload: ActionPayload, focus: FocusedAppContext) -> String {
        let parts = [
            kind.rawValue,
            payload.bundleID ?? "",
            payload.urlString ?? "",
            payload.path ?? "",
            String((payload.text ?? "").prefix(80)),
            payload.emailTo ?? "",
            focus.bundleID,
            focus.windowTitle
        ]
        return parts.joined(separator: "|")
    }
}
