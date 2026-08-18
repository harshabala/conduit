import AppKit
import ApplicationServices
import Foundation

/// Tiles Conduit rail on the left and a work app on the right (single display).
@MainActor
final class WorkModeController: ObservableObject {
    @Published private(set) var isActive: Bool = false
    @Published private(set) var workAppBundleID: String?
    @Published var lastError: String?
    @Published private(set) var accessibilityRecoveryAvailable = false

    private var lifecycle = WorkModeLifecycle()
    private var queuedConduitPanel: NSPanel?
    private let windowReadinessRetryPolicy = WorkModeWindowReadinessRetryPolicy()
    private var windowReadinessRetryTask: Task<Void, Never>?
    private var windowReadinessRetryCount = 0

    var hasPendingTransition: Bool { lifecycle.hasPendingTransition }
    var transitionGate: WorkModeTransitionGate { lifecycle.transitionGate }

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

        let decision = lifecycle.beginOrQueue(
            target: workBundleID,
            conduitFrame: conduitPanel?.frame
        )
        guard case .started(let currentTransition) = decision else {
            queuedConduitPanel = conduitPanel
            return
        }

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
        windowReadinessRetryTask?.cancel()
        windowReadinessRetryTask = nil
        windowReadinessRetryCount = 0
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let screenFrame = screen.frame
        let workFrame = Self.workFrame(on: screen)
        let conduitFrame = Self.conduitFrame(on: screen)

        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            let processID = app?.processIdentifier
            let launchError = error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.handleLaunchResult(
                    processID: processID,
                    launchError: launchError,
                    workBundleID: workBundleID,
                    transition: currentTransition,
                    screenFrame: screenFrame,
                    workFrame: workFrame,
                    conduitFrame: conduitFrame,
                    conduitPanel: conduitPanel
                )
            }
        }
    }

    func switchWorkApp(to bundleID: String, conduitPanel: NSPanel?) {
        enter(workBundleID: bundleID, conduitPanel: conduitPanel)
    }

    func exit(conduitPanel: NSPanel?) {
        cancelWindowReadinessRetry()
        queuedConduitPanel = nil
        let plan = lifecycle.exit()
        let result = restore(plan)
        if let panel = conduitPanel, let frame = plan.conduitFrame {
            Self.setPanelFrame(panel, frame: frame)
        }

        applyRestoreResult(
            result,
            failureMessage: nil,
            needsAccessibilityRecovery: false
        )
    }

    private func failTransition(
        _ message: String,
        conduitPanel: NSPanel?,
        needsAccessibilityRecovery: Bool = false
    ) {
        cancelWindowReadinessRetry()
        queuedConduitPanel = nil
        let plan = lifecycle.exit()
        let result = restore(plan)
        if let panel = conduitPanel, let frame = plan.conduitFrame {
            Self.setPanelFrame(panel, frame: frame)
        }
        applyRestoreResult(
            result,
            failureMessage: message,
            needsAccessibilityRecovery: needsAccessibilityRecovery
        )
    }

    private func startQueuedTransitionIfNeeded(conduitPanel: NSPanel?) {
        guard let request = lifecycle.takeQueuedTransition() else { return }
        let panel = queuedConduitPanel ?? conduitPanel
        queuedConduitPanel = nil
        enter(workBundleID: request.target, conduitPanel: panel)
    }

    private func handleLaunchResult(
        processID: pid_t?,
        launchError: String?,
        workBundleID: String,
        transition: WorkModeTransitionToken,
        screenFrame: CGRect,
        workFrame: CGRect,
        conduitFrame: CGRect,
        conduitPanel: NSPanel?
    ) {
        guard lifecycle.canCommit(transition) else { return }
        guard launchError == nil, let processID else {
            failTransition(
                launchError ?? "Couldn’t launch \(workBundleID)",
                conduitPanel: conduitPanel
            )
            return
        }

        windowReadinessRetryTask = nil
        guard let runningApp = NSRunningApplication(processIdentifier: processID),
              !runningApp.isTerminated else {
            failWindowReadiness(
                workBundleID: workBundleID,
                conduitPanel: conduitPanel
            )
            return
        }

        if lifecycle.originalWindow(for: workBundleID) == nil {
            guard let originalFrame = Self.frameOfFrontWindow(
                pid: processID,
                screenFrame: screenFrame
            ) else {
                scheduleWindowReadinessRetry(
                    processID: processID,
                    workBundleID: workBundleID,
                    transition: transition,
                    screenFrame: screenFrame,
                    workFrame: workFrame,
                    conduitFrame: conduitFrame,
                    conduitPanel: conduitPanel
                )
                return
            }
            lifecycle.captureOriginalWindow(
                target: workBundleID,
                processID: Int32(processID),
                frame: originalFrame
            )
        }

        let resized = Self.setFrontWindowFrame(
            pid: processID,
            frame: workFrame,
            screenFrame: screenFrame
        )
        guard resized else {
            failTransition(
                "Couldn’t resize the work window — grant Accessibility in System Settings",
                conduitPanel: conduitPanel,
                needsAccessibilityRecovery: true
            )
            FocusSensor.requestTrust()
            return
        }

        guard lifecycle.commit(
            token: transition,
            target: workBundleID,
            launchSucceeded: true,
            resizeSucceeded: true
        ) else {
            failTransition(
                "Work Mode could not be activated",
                conduitPanel: conduitPanel
            )
            return
        }

        windowReadinessRetryCount = 0
        if let panel = conduitPanel {
            Self.setPanelFrame(panel, frame: conduitFrame)
            panel.makeKeyAndOrderFront(nil)
        }
        isActive = true
        self.workAppBundleID = workBundleID
        startQueuedTransitionIfNeeded(conduitPanel: conduitPanel)
    }

    private func scheduleWindowReadinessRetry(
        processID: pid_t,
        workBundleID: String,
        transition: WorkModeTransitionToken,
        screenFrame: CGRect,
        workFrame: CGRect,
        conduitFrame: CGRect,
        conduitPanel: NSPanel?
    ) {
        guard lifecycle.canCommit(transition) else { return }
        switch windowReadinessRetryPolicy.decision(after: windowReadinessRetryCount) {
        case .retry(let delay):
            windowReadinessRetryCount += 1
            windowReadinessRetryTask?.cancel()
            windowReadinessRetryTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self,
                      self.lifecycle.canCommit(transition) else { return }
                self.handleLaunchResult(
                    processID: processID,
                    launchError: nil,
                    workBundleID: workBundleID,
                    transition: transition,
                    screenFrame: screenFrame,
                    workFrame: workFrame,
                    conduitFrame: conduitFrame,
                    conduitPanel: conduitPanel
                )
            }
        case .failed:
            failWindowReadiness(
                workBundleID: workBundleID,
                conduitPanel: conduitPanel
            )
        }
    }

    private func failWindowReadiness(workBundleID: String, conduitPanel: NSPanel?) {
        failTransition(
            "Couldn’t read the \(workBundleID) window — grant Accessibility in System Settings",
            conduitPanel: conduitPanel,
            needsAccessibilityRecovery: true
        )
        FocusSensor.requestTrust()
    }

    private func cancelWindowReadinessRetry() {
        windowReadinessRetryTask?.cancel()
        windowReadinessRetryTask = nil
        windowReadinessRetryCount = 0
    }

    private func restore(_ plan: WorkModeRestorePlan) -> WorkModeRestoreResult {
        let failedWindows = plan.windows.filter { window in
            !Self.setFrontWindowFrame(
                pid: pid_t(window.processID),
                frame: window.frame,
                screenFrame: NSScreen.main?.frame ?? .zero
            )
        }
        return lifecycle.finishRestore(plan: plan, failedWindows: failedWindows)
    }

    private func applyRestoreResult(
        _ result: WorkModeRestoreResult,
        failureMessage: String?,
        needsAccessibilityRecovery: Bool
    ) {
        guard result.hasFailures else {
            isActive = false
            workAppBundleID = nil
            lastError = failureMessage
            accessibilityRecoveryAvailable = needsAccessibilityRecovery
            return
        }

        isActive = true
        workAppBundleID = lifecycle.activeTarget
        let targets = result.failedWindows.map(\.target).joined(separator: ", ")
        let restoreMessage = "Couldn’t restore Work Mode window(s): \(targets)"
        lastError = [failureMessage, restoreMessage]
            .compactMap { $0 }
            .joined(separator: " · ")
        accessibilityRecoveryAvailable = true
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
