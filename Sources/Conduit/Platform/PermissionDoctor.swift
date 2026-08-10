import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation

/// Read-only permission checks plus explicit links to the relevant macOS pane.
/// Requests are never made implicitly by starting the runtime or opening Chat.
final class PermissionDoctor: ObservableObject {
    @Published private(set) var accessibilityTrusted = false
    @Published private(set) var screenRecordingAuthorized = false
    @Published private(set) var lastRefresh = Date()

    init() {
        refresh()
    }

    func refresh() {
        accessibilityTrusted = AXIsProcessTrusted()
        screenRecordingAuthorized = CGPreflightScreenCaptureAccess()
        lastRefresh = Date()
    }

    func requestAccessibility() {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        refresh()
    }

    func openAccessibilitySettings() {
        openPrivacyPane("Privacy_Accessibility")
    }

    func openScreenRecordingSettings() {
        openPrivacyPane("Privacy_ScreenCapture")
    }

    private func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
