import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var rail: RailPanelController?
    private let appModel = AppModel()
    private let runtime = RuntimeManager()
    private let focusSensor = FocusSensor()
    private let workMode = WorkModeController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        appModel.loadPersisted()
        runtime.attach(appModel: appModel)
        runtime.startIfNeeded()
        focusSensor.start(interval: 1.0)

        menuBar = MenuBarController(appModel: appModel)
        menuBar?.onToggleRail = { [weak self] in
            self?.rail?.toggle()
        }
        menuBar?.onQuit = {
            NSApp.terminate(nil)
        }
        menuBar?.onOpenSettings = { [weak self] in
            self?.rail?.show()
            self?.appModel.selectedTab = .settings
        }
        menuBar?.onOpenApprovals = { [weak self] in
            self?.rail?.show()
            self?.appModel.selectedTab = .actions
        }

        rail = RailPanelController(
            appModel: appModel,
            runtime: runtime,
            focusSensor: focusSensor,
            workMode: workMode
        )
        menuBar?.railVisibilityProvider = { [weak self] in
            self?.rail?.isVisible == true
        }
        rail?.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appModel.endCurrentSessionSummary()
        appModel.persistAllLocalState()
        focusSensor.stop()
        if workMode.isActive || workMode.hasPendingTransition {
            workMode.exit(conduitPanel: rail?.panel)
        }
        runtime.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        rail?.show()
        return true
    }
}
