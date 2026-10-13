import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum TerminationState {
        case running
        case stopping
        case ready
    }

    private let continuityService: ContinuityService?
    private let appModel: AppModel
    private var menuBar: MenuBarController?
    private var rail: RailPanelController?
    private let runtime = RuntimeManager()
    private let focusSensor = FocusSensor()
    private let workMode = WorkModeController()
    private var terminationState: TerminationState = .running
    private var terminationTask: Task<Void, Never>?
    private var didPrepareForTermination = false

    override init() {
        do {
            let continuityService = try ContinuityService.live()
            self.continuityService = continuityService
            self.appModel = AppModel(continuityService: continuityService)
        } catch {
            self.continuityService = nil
            self.appModel = AppModel(continuityInitializationError: error.localizedDescription)
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor [weak self] in
            await self?.bootstrapAndStart()
        }
    }

    private func bootstrapAndStart() async {
        await appModel.loadPersistedContinuity()
        runtime.attach(appModel: appModel)
        if appModel.continuityAllowsExecution {
            runtime.startIfNeeded()
            focusSensor.start(interval: 1.0)
        }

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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch terminationState {
        case .ready:
            return .terminateNow
        case .stopping:
            return .terminateLater
        case .running:
            terminationState = .stopping
            terminationTask = Task { [weak self] in
                guard let self else {
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                let stopped = await self.runtime.stopAndWait()
                self.terminationTask = nil
                guard stopped else {
                    self.terminationState = .running
                    self.appModel.actionFeedback =
                        "Hermes is still stopping. Retry Stop, then quit again."
                    self.rail?.show()
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                self.prepareForTermination()
                await self.appModel.flushContinuityWrites()
                self.terminationState = .ready
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        prepareForTermination()
    }

    private func prepareForTermination() {
        guard !didPrepareForTermination else { return }
        didPrepareForTermination = true
        appModel.endCurrentSessionSummary()
        appModel.persistAllLocalState()
        focusSensor.stop()
        if workMode.isActive || workMode.hasPendingTransition {
            workMode.exit(conduitPanel: rail?.panel)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        rail?.show()
        return true
    }
}
