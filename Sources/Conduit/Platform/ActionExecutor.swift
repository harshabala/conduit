import AppKit
import ApplicationServices
import Foundation

enum ActionExecutorError: LocalizedError {
    case invalidPayload
    case appNotFound(String)
    case notTrusted
    case unsafeFrontApp(String)
    case axFailed(String)
    case blocked(String)

    var errorDescription: String? {
        switch self {
        case .invalidPayload: return "Missing or invalid action parameters"
        case .appNotFound(let b): return "App not found: \(b)"
        case .notTrusted: return "Accessibility permission required — open System Settings → Privacy → Accessibility"
        case .unsafeFrontApp(let n): return "Insert text only allowed in Notes or TextEdit (front: \(n))"
        case .axFailed(let m): return m
        case .blocked(let m): return m
        }
    }
}

/// Executes allowlisted native actions. No shell, no arbitrary scripts.
enum ActionExecutor {
    static let safeInsertBundles: Set<String> = [
        "com.apple.Notes",
        "com.apple.TextEdit"
    ]

    static func run(_ action: ConduitAction) async throws -> String {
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
            return try insertTextFrontApp(action.payload)
        case .prepareMailto:
            return try prepareMailto(action.payload)
        case .copyToClipboard:
            return try copyToClipboard(action.payload)
        case .computerUseConsent:
            throw ActionExecutorError.blocked(
                "Computer-use consent is not executable via ActionExecutor"
            )
        case .browserConsent, .readBrowserTabs:
            throw ActionExecutorError.blocked(
                "Browser tab access is handled by the tab sensor, never via ActionExecutor"
            )
        case .goalStep:
            throw ActionExecutorError.blocked(
                "Goal steps run in the runtime after approval, never via ActionExecutor"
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

    /// Open URL is R2 and limited to web pages. Email goes through `prepareMailto` (R3);
    /// file, script and app-specific schemes are never opened.
    static func validatedWebURL(_ raw: String) throws -> URL {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased() else {
            throw ActionExecutorError.invalidPayload
        }
        guard scheme == "http" || scheme == "https" else {
            throw ActionExecutorError.blocked("Scheme not allowed: \(scheme)")
        }
        guard let host = url.host, !host.isEmpty else { throw ActionExecutorError.invalidPayload }
        return url
    }

    private static func openURL(_ p: ActionPayload) throws -> String {
        let url = try validatedWebURL(p.urlString ?? "")
        NSWorkspace.shared.open(url)
        return "Opened URL \(url.absoluteString)"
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

    private static func insertTextFrontApp(_ p: ActionPayload) throws -> String {
        guard let text = p.text, !text.isEmpty else { throw ActionExecutorError.invalidPayload }
        guard AXIsProcessTrusted() else { throw ActionExecutorError.notTrusted }
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier else {
            throw ActionExecutorError.axFailed("No frontmost app")
        }
        guard safeInsertBundles.contains(bundle) else {
            throw ActionExecutorError.unsafeFrontApp(app.localizedName ?? bundle)
        }

        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        let st = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused)
        guard st == .success, let focused else {
            // Fallback: paste via clipboard + Cmd+V (still only after app check)
            return try pasteViaClipboard(text, appName: app.localizedName ?? bundle)
        }
        let el = focused as! AXUIElement
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
        if let role = roleRef as? String, role == "AXSecureTextField" {
            throw ActionExecutorError.blocked("Refusing to type into a secure field")
        }
        let set = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, text as CFTypeRef)
        if set == .success {
            return "Inserted \(text.count) characters into \(app.localizedName ?? bundle)"
        }
        return try pasteViaClipboard(text, appName: app.localizedName ?? bundle)
    }

    private static func pasteViaClipboard(_ text: String, appName: String) throws -> String {
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        // Post Cmd+V — requires Accessibility for synthetic events in some macOS versions
        let src = CGEventSource(stateID: .hidSystemState)
        let keyVDown = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true)
        let keyVUp = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false)
        keyVDown?.flags = .maskCommand
        keyVUp?.flags = .maskCommand
        keyVDown?.post(tap: .cghidEventTap)
        keyVUp?.post(tap: .cghidEventTap)
        // Restore clipboard after short delay on main
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if let previous {
                pb.clearContents()
                pb.setString(previous, forType: .string)
            }
        }
        return "Pasted \(text.count) characters into \(appName) (clipboard bridge)"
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
