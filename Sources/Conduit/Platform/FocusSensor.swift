import AppKit
import ApplicationServices
import Foundation

struct FocusSensorRetainedState: Equatable {
    let context: FocusedAppContext
    let capturedTarget: FocusedAppTarget?
}

/// Polls frontmost app + condensed Accessibility snapshot (title only; never secure values).
@MainActor
final class FocusSensor: ObservableObject {
    @Published private(set) var context: FocusedAppContext = .empty
    /// The last non-Conduit app observed before the rail became frontmost.
    /// Insert-text actions use this target's PID instead of resolving the
    /// now-frontmost Conduit process.
    @Published private(set) var capturedTarget: FocusedAppTarget?

    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var exclusions: Set<String> = []

    func start(interval: TimeInterval = 1.0) {
        stop()
        loadExclusions()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    func setExcluded(_ bundleIDs: Set<String>) {
        let isConduitFrontmost = NSWorkspace.shared.frontmostApplication.map {
            Self.isConduitBundle($0.bundleIdentifier ?? "")
        } ?? false
        exclusions = bundleIDs
        UserDefaults.standard.set(Array(bundleIDs), forKey: "conduit.excluded_bundles")
        let retainedState = Self.retainedStateAfterExclusionChange(
            context: context,
            capturedTarget: capturedTarget,
            excludedBundleIDs: exclusions,
            isConduitFrontmost: isConduitFrontmost
        )
        context = retainedState.context
        capturedTarget = retainedState.capturedTarget
        tick()
    }

    func loadExclusions() {
        let arr = UserDefaults.standard.stringArray(forKey: "conduit.excluded_bundles") ?? []
        exclusions = Set(arr)
    }

    var excludedBundleIDs: Set<String> { exclusions }

    func tick() {
        let trusted = AXIsProcessTrusted()
        guard let app = NSWorkspace.shared.frontmostApplication else {
            context = .empty
            return
        }
        let bundle = app.bundleIdentifier ?? ""
        guard !Self.isConduitBundle(bundle) else {
            // The rail intentionally activates itself. Keep the last external
            // context rather than recording Conduit as the user's work target.
            return
        }
        let name = app.localizedName ?? bundle
        let excluded = exclusions.contains(bundle)

        var title = ""
        var secure = false

        if trusted && !excluded && !bundle.isEmpty {
            let snapshot = Self.axSnapshot(for: app.processIdentifier)
            title = snapshot.title
            secure = snapshot.secureFieldActive
        }

        // Never include secure field values — we only flag presence
        context = FocusedAppContext(
            bundleID: bundle,
            appName: name,
            windowTitle: secure ? "" : title,
            secureFieldActive: secure,
            isExcluded: excluded,
            axTrusted: trusted,
            updatedAt: Date(),
            processID: Int32(app.processIdentifier)
        )
    }

    /// Captures the external frontmost app before RailPanelController calls
    /// NSApp.activate. If Conduit is already frontmost, retain the prior target.
    @discardableResult
    func captureExternalTarget() -> FocusedAppTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return capturedTarget
        }
        let bundle = app.bundleIdentifier ?? ""
        guard !Self.isConduitBundle(bundle) else {
            return capturedTarget
        }

        let trusted = AXIsProcessTrusted()
        let excluded = exclusions.contains(bundle)
        let snapshot = trusted && !excluded && !bundle.isEmpty
            ? Self.axSnapshot(for: app.processIdentifier)
            : AXSnap(title: "", secureFieldActive: false)
        let targetContext = FocusedAppContext(
            bundleID: bundle,
            appName: app.localizedName ?? bundle,
            windowTitle: snapshot.secureFieldActive ? "" : snapshot.title,
            secureFieldActive: snapshot.secureFieldActive,
            isExcluded: excluded,
            axTrusted: trusted,
            updatedAt: Date(),
            processID: Int32(app.processIdentifier)
        )
        let target = FocusedAppTarget(
            context: targetContext,
            processID: Int32(app.processIdentifier)
        )
        capturedTarget = target
        context = targetContext
        return target
    }

    /// Prompt Accessibility permission dialog once.
    static func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    nonisolated static func retainedStateAfterExclusionChange(
        context: FocusedAppContext,
        capturedTarget: FocusedAppTarget?,
        excludedBundleIDs: Set<String>,
        isConduitFrontmost: Bool
    ) -> FocusSensorRetainedState {
        guard isConduitFrontmost else {
            return FocusSensorRetainedState(
                context: context,
                capturedTarget: capturedTarget
            )
        }

        let contextIsExcluded = context.isExcluded
            || (!context.bundleID.isEmpty && excludedBundleIDs.contains(context.bundleID))
        let targetIsExcluded = capturedTarget.map {
            $0.context.isExcluded || excludedBundleIDs.contains($0.context.bundleID)
        } ?? false
        guard contextIsExcluded || targetIsExcluded else {
            return FocusSensorRetainedState(
                context: context,
                capturedTarget: capturedTarget
            )
        }
        return FocusSensorRetainedState(context: .empty, capturedTarget: nil)
    }

    private struct AXSnap {
        var title: String
        var secureFieldActive: Bool
    }

    private static func isConduitBundle(_ bundleID: String) -> Bool {
        bundleID == "ai.conduit.app"
            || bundleID == "Conduit"
            || bundleID == Bundle.main.bundleIdentifier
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
}
