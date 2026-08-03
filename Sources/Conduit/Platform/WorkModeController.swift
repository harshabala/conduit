import AppKit
import ApplicationServices
import Foundation

/// Tiles Conduit rail on the left and a work app on the right (single display).
final class WorkModeController: ObservableObject {
    @Published private(set) var isActive: Bool = false
    @Published private(set) var workAppBundleID: String?
    @Published var lastError: String?

    private var savedConduitFrame: CGRect?
    private var savedWorkFrame: CGRect?
    private var savedWorkPID: pid_t?

    func enter(workBundleID: String, conduitPanel: NSPanel?) {
        lastError = nil
        guard let screen = NSScreen.main else {
            lastError = "No display available"
            return
        }

        let visible = screen.visibleFrame
        let gap: CGFloat = 8
        let railWidth = max(360, min(visible.width * 0.34, 480))
        let workWidth = visible.width - railWidth - gap * 3

        let conduitFrame = CGRect(
            x: visible.minX + gap,
            y: visible.minY + gap,
            width: railWidth,
            height: visible.height - gap * 2
        )
        let workFrame = CGRect(
            x: visible.minX + gap * 2 + railWidth,
            y: visible.minY + gap,
            width: workWidth,
            height: visible.height - gap * 2
        )

        if let panel = conduitPanel {
            if savedConduitFrame == nil {
                savedConduitFrame = panel.frame
            }
            panel.setFrame(conduitFrame, display: true, animate: true)
            panel.makeKeyAndOrderFront(nil)
        }

        // Launch / activate work app
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: workBundleID) else {
            lastError = "App not installed: \(workBundleID)"
            // Still mark Work Mode active for Conduit tile
            isActive = true
            workAppBundleID = workBundleID
            return
        }

        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.lastError = error.localizedDescription
                }
                if let app {
                    self.savedWorkPID = app.processIdentifier
                    // Save current frame if we can read it
                    if self.savedWorkFrame == nil {
                        self.savedWorkFrame = Self.frameOfFrontWindow(pid: app.processIdentifier)
                    }
                    let ok = Self.setFrontWindowFrame(pid: app.processIdentifier, frame: workFrame)
                    if !ok {
                        self.lastError = (self.lastError.map { $0 + " · " } ?? "")
                            + "Couldn’t resize window — grant Accessibility in System Settings"
                        FocusSensor.requestTrust()
                    }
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
        if let panel = conduitPanel, let saved = savedConduitFrame {
            panel.setFrame(saved, display: true, animate: true)
        }
        if let pid = savedWorkPID, let frame = savedWorkFrame {
            _ = Self.setFrontWindowFrame(pid: pid, frame: frame)
        }
        savedConduitFrame = nil
        savedWorkFrame = nil
        savedWorkPID = nil
        isActive = false
        workAppBundleID = nil
        lastError = nil
    }

    private static func frameOfFrontWindow(pid: pid_t) -> CGRect? {
        let appEl = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { return nil }
        let win = window as! AXUIElement
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &posRef)
        AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &sizeRef)
        guard let posRef, let sizeRef else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        // AXValueGetValue
        if CFGetTypeID(posRef) == AXValueGetTypeID() {
            AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        }
        if CFGetTypeID(sizeRef) == AXValueGetTypeID() {
            AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        }
        // Convert Cocoa-ish bottom-left? AX uses top-left global for position historically — use as-is for restore.
        return CGRect(origin: pos, size: size)
    }

    @discardableResult
    private static func setFrontWindowFrame(pid: pid_t, frame: CGRect) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let appEl = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        // Prefer main/focused window
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &window) != .success {
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windows) == .success,
                  let arr = windows as? [AXUIElement],
                  let first = arr.first else { return false }
            window = first
        }
        guard let window else { return false }
        let win = window as! AXUIElement

        // AX position is top-left relative to main display in many apps; convert from Cocoa bottom-left visible frame.
        let screen = NSScreen.main?.frame ?? .zero
        var axOrigin = CGPoint(x: frame.minX, y: screen.maxY - frame.maxY)
        var axSize = CGSize(width: frame.width, height: frame.height)

        if let posVal = AXValueCreate(.cgPoint, &axOrigin),
           let sizeVal = AXValueCreate(.cgSize, &axSize) {
            let p = AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
            let s = AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sizeVal)
            return p == .success && s == .success
        }
        return false
    }
}
