import AppKit
import SwiftUI
import Sparkle

class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var floatingPanel: FloatingPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarController = MenuBarController()
        menuBarController?.onTogglePanel = { [weak self] in
            self?.toggleFloatingPanel()
        }
        
        floatingPanel = FloatingPanel()
        floatingPanel?.makeKeyAndOrderFront(nil)
        
        Task { @MainActor in
            SparkleManager.shared.checkForUpdates()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        toggleFloatingPanel()
        return true
    }

    private func toggleFloatingPanel() {
        if let panel = floatingPanel {
            if panel.isVisible {
                panel.orderOut(nil)
            } else {
                panel.makeKeyAndOrderFront(nil)
            }
        }
    }
}
