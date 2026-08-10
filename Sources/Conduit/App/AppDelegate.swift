import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var rail: RailPanelController?
    private let appModel = AppModel()
    private let runtime = RuntimeManager()
    private let focusSensor = FocusSensor()
    private let workMode = WorkModeController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        appModel.loadPersisted()
        appModel.actions.onComputerUseEvent = { [weak self] event in
            self?.appModel.receiveComputerUseEvent(event)
        }
        runtime.onComputerUseEvent = { [weak self] event in
            self?.appModel.receiveComputerUseEvent(event)
        }
        appModel.onComputerUseBoundary = { [weak self] reason, summary in
            self?.runtime.cancelActiveComputerUse(reason: reason, summary: summary)
        }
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
        rail?.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appModel.endJournalCapture()
        appModel.endCurrentSessionSummary()
        appModel.persistAllLocalState()
        focusSensor.stop()
        if workMode.isActive {
            workMode.exit(conduitPanel: rail?.panel)
        }
        runtime.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        rail?.show()
        return true
    }
}
