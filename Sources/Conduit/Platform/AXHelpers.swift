import ApplicationServices
import Foundation

/// Shared Accessibility helpers (focused window resolution only — no sidecar).
enum AXHelpers {
    /// Focused window of the application with the given process id, if any.
    static func focusedWindow(pid: pid_t) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { return nil }
        return (window as! AXUIElement)
    }
}
