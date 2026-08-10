import AppKit
import ApplicationServices
import Foundation

/// Polls frontmost app + condensed Accessibility snapshot (title only; never secure values).
final class FocusSensor: ObservableObject {
    @Published private(set) var context: FocusedAppContext = .empty

    private var timer: Timer?
    private var exclusions: Set<String> = []

    func start(interval: TimeInterval = 1.0) {
        stop()
        loadExclusions()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.tick() }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appActivated),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func setExcluded(_ bundleIDs: Set<String>) {
        exclusions = bundleIDs
        UserDefaults.standard.set(Array(bundleIDs), forKey: "conduit.excluded_bundles")
        tick()
    }

    func loadExclusions() {
        let arr = UserDefaults.standard.stringArray(forKey: "conduit.excluded_bundles") ?? []
        exclusions = Set(arr)
    }

    var excludedBundleIDs: Set<String> { exclusions }

    @objc private func appActivated(_ note: Notification) {
        tick()
    }

    func tick() {
        let trusted = AXIsProcessTrusted()
        guard let app = NSWorkspace.shared.frontmostApplication else {
            context = .empty
            return
        }
        let bundle = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? bundle
        let excluded = exclusions.contains(bundle)

        var title = ""
        var secure = false

        if trusted && !excluded && !bundle.isEmpty {
            let snapshot = Self.axSnapshot(for: app.processIdentifier)
            title = snapshot.title
            secure = snapshot.secureFieldActive
        }

        let tccDialog = Self.isLikelyTCCDialog(
            bundleID: bundle,
            appName: name,
            windowTitle: title
        )

        // Never include secure field values — we only flag presence
        context = FocusedAppContext(
            bundleID: bundle,
            appName: name,
            windowTitle: secure ? "" : title,
            secureFieldActive: secure,
            isExcluded: excluded,
            axTrusted: trusted,
            isTCCDialog: tccDialog,
            updatedAt: Date()
        )
    }

    /// Prompt Accessibility permission dialog once.
    static func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private struct AXSnap {
        var title: String
        var secureFieldActive: Bool
    }

    private static func axSnapshot(for pid: pid_t) -> AXSnap {
        guard let winEl = AXHelpers.focusedWindow(pid: pid) else {
            return AXSnap(title: "", secureFieldActive: false)
        }

        var titleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(winEl, kAXTitleAttribute as CFString, &titleRef)
        let title = (titleRef as? String) ?? ""

        let appEl = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused)
        var secure = false
        if let focused {
            let focusedEl = focused as! AXUIElement
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(focusedEl, kAXRoleAttribute as CFString, &roleRef)
            if let role = roleRef as? String, role == "AXSecureTextField" {
                secure = true
            }
        }
        return AXSnap(title: title, secureFieldActive: secure)
    }

    private static func isLikelyTCCDialog(
        bundleID: String,
        appName: String,
        windowTitle: String
    ) -> Bool {
        let bundle = bundleID.lowercased()
        let app = appName.lowercased()
        let title = windowTitle.lowercased()
        if bundle == "com.apple.securityagent" {
            return true
        }
        let settingsApp = bundle.contains("systemsettings")
            || bundle.contains("systempreferences")
            || app.contains("system settings")
            || app.contains("system preferences")
        guard settingsApp else { return false }
        let privacyTerms = [
            "privacy", "security", "screen recording", "accessibility",
            "automation", "full disk access", "input monitoring", "microphone",
            "camera", "allow", "permission"
        ]
        return privacyTerms.contains { title.contains($0) }
    }
}
