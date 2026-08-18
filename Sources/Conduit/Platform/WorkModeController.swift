import AppKit
import ApplicationServices
import Foundation

/// Tiles Conduit rail on the left and a work app on the right (single display).
final class WorkModeController: ObservableObject {
    @Published private(set) var isActive: Bool = false
    @Published private(set) var workAppBundleID: String?
    @Published var lastError: String?
    @Published private(set) var accessibilityRecoveryAvailable = false

    private var lifecycle = WorkModeLifecycle()
    private var transitionID = 0

    var hasPendingTransition: Bool { lifecycle.hasPendingTransition }

    func enter(workBundleID: String, conduitPanel: NSPanel?) {
        lastError = nil
        accessibilityRecoveryAvailable = false

        guard let screen = NSScreen.main else {
            lastError = "No display available"
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: workBundleID) else {
            lastError = "App not installed: \(workBundleID)"
            return
        }
        if isActive, lifecycle.activeTarget == workBundleID {
            return
        }

        lifecycle.begin(conduitFrame: conduitPanel?.frame)

        // A switch starts by putting the previous target back exactly where it
        // was. The old snapshot remains in the ledger for the eventual exit.
        if let previousTarget = lifecycle.activeTarget,
           let previous = lifecycle.originalWindow(for: previousTarget),
           !Self.setFrontWindowFrame(
               pid: previous.processID,
               frame: previous.frame,
               screenFrame: screen.frame
           ) {
            failTransition(
                "Couldn’t restore the previous Work Mode window — grant Accessibility in System Settings",
                conduitPanel: conduitPanel,
                needsAccessibilityRecovery: true
            )
            FocusSensor.requestTrust()
            return
        }

        isActive = false
        workAppBundleID = nil
        let currentTransition = nextTransitionID()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true

        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self,
                      self.transitionID == currentTransition,
                      self.lifecycle.hasPendingTransition else { return }
                guard error == nil, let app else {
                    self.failTransition(
                        error?.localizedDescription ?? "Couldn’t launch \(workBundleID)",
                        conduitPanel: conduitPanel
                    )
                    return
                }

                let screenFrame = screen.frame
                if self.lifecycle.originalWindow(for: workBundleID) == nil {
                    guard let originalFrame = Self.frameOfFrontWindow(
                        pid: app.processIdentifier,
                        screenFrame: screenFrame
                    ) else {
                        self.failTransition(
                            "Couldn’t read the \(workBundleID) window — grant Accessibility in System Settings",
                            conduitPanel: conduitPanel,
                            needsAccessibilityRecovery: true
                        )
                        FocusSensor.requestTrust()
                        return
                    }
                    self.lifecycle.captureOriginalWindow(
                        target: workBundleID,
                        processID: Int32(app.processIdentifier),
                        frame: originalFrame
                    )
                }

                let workFrame = Self.workFrame(on: screen)
                let resized = Self.setFrontWindowFrame(
                    pid: app.processIdentifier,
                    frame: workFrame,
                    screenFrame: screenFrame
                )
                guard resized else {
                    self.failTransition(
                        "Couldn’t resize the work window — grant Accessibility in System Settings",
                        conduitPanel: conduitPanel,
                        needsAccessibilityRecovery: true
                    )
                    FocusSensor.requestTrust()
                    return
                }

                guard self.lifecycle.commit(
                    target: workBundleID,
                    launchSucceeded: true,
                    resizeSucceeded: true
                ) else {
                    self.failTransition(
                        "Work Mode could not be activated",
                        conduitPanel: conduitPanel
                    )
                    return
                }

                if let panel = conduitPanel {
                    Self.setPanelFrame(panel, frame: Self.conduitFrame(on: screen))
                    panel.makeKeyAndOrderFront(nil)
                }
                self.isActive = true
                self.workAppBundleID = workBundleID
            }
        }
    }

    func switchWorkApp(to bundleID: String, conduitPanel: NSPanel?) {
        enter(workBundleID: bundleID, conduitPanel: conduitPanel)
    }

    func exit(conduitPanel: NSPanel?) {
        transitionID += 1
        let plan = lifecycle.exit()

        // Restore every target changed during this Work Mode session, not just
        // the currently selected app. A failed restore must not prevent later
        // snapshots from being attempted.
        for window in plan.windows {
            _ = Self.setFrontWindowFrame(
                pid: pid_t(window.processID),
                frame: window.frame,
                screenFrame: NSScreen.main?.frame ?? .zero
            )
        }
        if let panel = conduitPanel, let frame = plan.conduitFrame {
            Self.setPanelFrame(panel, frame: frame)
        }

        isActive = false
        workAppBundleID = nil
        lastError = nil
        accessibilityRecoveryAvailable = false
    }

    private func nextTransitionID() -> Int {
        transitionID += 1
        return transitionID
    }

    private func failTransition(
        _ message: String,
        conduitPanel: NSPanel?,
        needsAccessibilityRecovery: Bool = false
    ) {
        let plan = lifecycle.exit()
        for window in plan.windows {
            _ = Self.setFrontWindowFrame(
                pid: pid_t(window.processID),
                frame: window.frame,
                screenFrame: NSScreen.main?.frame ?? .zero
            )
        }
        if let panel = conduitPanel, let frame = plan.conduitFrame {
            Self.setPanelFrame(panel, frame: frame)
        }
        isActive = false
        workAppBundleID = nil
        lastError = message
        accessibilityRecoveryAvailable = needsAccessibilityRecovery
    }

    private static func workFrame(on screen: NSScreen) -> CGRect {
        let visible = screen.visibleFrame
        let gap: CGFloat = 8
        let railWidth = max(360, min(visible.width * 0.34, 480))
        let workWidth = max(240, visible.width - railWidth - gap * 3)
        return CGRect(
            x: visible.minX + gap * 2 + railWidth,
            y: visible.minY + gap,
            width: workWidth,
            height: visible.height - gap * 2
        )
    }

    private static func conduitFrame(on screen: NSScreen) -> CGRect {
        let visible = screen.visibleFrame
        let gap: CGFloat = 8
        let railWidth = max(360, min(visible.width * 0.34, 480))
        return CGRect(
            x: visible.minX + gap,
            y: visible.minY + gap,
            width: railWidth,
            height: visible.height - gap * 2
        )
    }

    private static func setPanelFrame(_ panel: NSPanel, frame: CGRect) {
        let animate = WorkModeAnimationPolicy.shouldAnimateFrameChanges(
            reduceMotion: ConduitTheme.reduceMotion()
        )
        panel.setFrame(frame, display: true, animate: animate)
    }

    private static func frameOfFrontWindow(pid: pid_t, screenFrame: CGRect) -> CGRect? {
        guard let win = windowElement(pid: pid) else { return nil }
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef,
              let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else {
            return nil
        }
        let axFrame = CGRect(origin: position, size: size)
        return WorkModeCoordinateNormalizer(screenFrame: screenFrame).cocoaFrame(fromAX: axFrame)
    }

    @discardableResult
    private static func setFrontWindowFrame(pid: pid_t, frame: CGRect, screenFrame: CGRect) -> Bool {
        guard AXIsProcessTrusted(), let win = windowElement(pid: pid) else { return false }
        let axFrame = WorkModeCoordinateNormalizer(screenFrame: screenFrame).axFrame(fromCocoa: frame)
        var axOrigin = axFrame.origin
        var axSize = axFrame.size
        guard let posValue = AXValueCreate(.cgPoint, &axOrigin),
              let sizeValue = AXValueCreate(.cgSize, &axSize) else {
            return false
        }

        let positionStatus = AXUIElementSetAttributeValue(
            win,
            kAXPositionAttribute as CFString,
            posValue
        )
        let sizeStatus = AXUIElementSetAttributeValue(
            win,
            kAXSizeAttribute as CFString,
            sizeValue
        )
        return positionStatus == .success && sizeStatus == .success
    }

    private static func windowElement(pid: pid_t) -> AXUIElement? {
        if let focused = AXHelpers.focusedWindow(pid: pid) {
            return focused
        }
        let appEl = AXUIElementCreateApplication(pid)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windows) == .success,
              let windows,
              let array = windows as? [AXUIElement] else {
            return nil
        }
        return array.first
    }
}
