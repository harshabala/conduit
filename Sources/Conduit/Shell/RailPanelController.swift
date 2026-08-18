import AppKit
import SwiftUI

/// Floating rail that supports close + minimize (yellow traffic light → hide to menu bar).
/// LSUIElement apps have no Dock icon, so "minimize" collapses the panel rather than dock iconify.
final class ConduitRailPanel: NSPanel {
    var onMinimizeRequest: (() -> Void)?
    var onCloseRequest: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func miniaturize(_ sender: Any?) {
        // Agent app: yellow button hides to menu bar instead of Dock
        onMinimizeRequest?()
    }

    override func performMiniaturize(_ sender: Any?) {
        onMinimizeRequest?()
    }

    override func close() {
        if let onCloseRequest {
            onCloseRequest()
        } else {
            super.close()
        }
    }
}

@MainActor
final class RailPanelController {
    private(set) var panel: NSPanel?
    private let appModel: AppModel
    private let runtime: RuntimeManager
    private let focusSensor: FocusSensor
    private let workMode: WorkModeController
    private let lifecycle: RailPanelLifecycle

    init(
        appModel: AppModel,
        runtime: RuntimeManager,
        focusSensor: FocusSensor,
        workMode: WorkModeController
    ) {
        self.appModel = appModel
        self.runtime = runtime
        self.focusSensor = focusSensor
        self.workMode = workMode
        self.lifecycle = RailPanelLifecycle(transitionGate: workMode.transitionGate)
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func show() {
        // Capture before making the rail key/frontmost. This is the target an
        // approved insert-text action should continue to address.
        appModel.capturedActionTarget = focusSensor.captureExternalTarget()
        if panel == nil {
            panel = makePanel()
        }
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        // Hiding is a global Work Mode exit path; title-bar close and the
        // yellow button both route here as well.
        lifecycle.hide()
        finishHide()
    }

    func close() {
        lifecycle.close()
        finishHide()
    }

    private func finishHide() {
        if workMode.isActive || workMode.hasPendingTransition {
            workMode.exit(conduitPanel: panel)
        }
        panel?.orderOut(nil)
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    private func makePanel() -> NSPanel {
        let root = RailRootView(
            appModel: appModel,
            runtime: runtime,
            focusSensor: focusSensor,
            workMode: workMode,
            panelProvider: { [weak self] in self?.panel }
        )
        let hosting = NSHostingController(rootView: root)

        let panel = ConduitRailPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Conduit"
        panel.titleVisibility = .visible
        panel.titlebarAppearsTransparent = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // xAI near-black canvas chrome (shared with ConduitTheme.canvas)
        panel.backgroundColor = ConduitTheme.canvasNSColor
        panel.isOpaque = true
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.minSize = NSSize(width: 360, height: 520)
        panel.contentViewController = hosting
        panel.onMinimizeRequest = { [weak self] in
            self?.hide()
        }
        panel.onCloseRequest = { [weak self] in
            self?.close()
        }

        // Ensure traffic lights (close / minimize / zoom) are visible and enabled
        panel.standardWindowButton(.closeButton)?.isHidden = false
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = false
        panel.standardWindowButton(.zoomButton)?.isHidden = false
        panel.standardWindowButton(.miniaturizeButton)?.isEnabled = true

        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let width: CGFloat = 400
            let height: CGFloat = min(720, frame.height - 48)
            let x = frame.minX + 20
            let y = frame.midY - height / 2
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }

        return panel
    }
}
