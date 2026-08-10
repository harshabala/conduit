import AppKit
import Combine
import ConduitCore
import SwiftUI

final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let appModel: AppModel
    /// Single menu instance; contents rebuilt when about to open (no 1s timer).
    private let menu = NSMenu()
    private var cancellables = Set<AnyCancellable>()
    private var animationTimer: Timer?
    private var markPhase: CGFloat = 0
    private var presenceSnapshot = AgentPresenceSnapshot.defaultSnapshot
    private let motionPreferences = ConduitMotionPreferences()

    var onToggleRail: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenApprovals: (() -> Void)?
    var onQuit: (() -> Void)?

    init(appModel: AppModel) {
        self.appModel = appModel
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        appModel.$presenceSnapshot
            .receive(on: RunLoop.main)
            .sink { [weak self] snapshot in
                self?.presenceSnapshot = snapshot
                self?.updateMarkAnimation()
            }
            .store(in: &cancellables)

        motionPreferences.$reduceMotion
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateMarkAnimation()
            }
            .store(in: &cancellables)

        if let button = statusItem.button {
            renderMark()
            button.imagePosition = .imageOnly
            button.image?.accessibilityDescription = accessibilityDescription
            button.toolTip = "Conduit"
        }

        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()
    }

    deinit {
        animationTimer?.invalidate()
    }

    private func updateMarkAnimation() {
        let shouldAnimate = ConduitMarkMotionPolicy.animates(
            state: presenceSnapshot.state,
            phase: presenceSnapshot.phase,
            reduceMotion: motionPreferences.reduceMotion
        )
        animationTimer?.invalidate()
        animationTimer = nil
        if shouldAnimate {
            animationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.markPhase = (self.markPhase + (1.0 / 30.0)).truncatingRemainder(dividingBy: 1)
                self.renderMark()
            }
        }
        renderMark()
    }

    private func renderMark() {
        guard let button = statusItem.button else { return }
        let pointSize = BrandAssets.menuBarPoints
        let image = ConduitMarkRenderer.image(
            state: presenceSnapshot.state,
            phase: markPhase,
            size: pointSize,
            scale: 2,
            appearance: nil,
            template: true
        )
        image.isTemplate = true
        image.size = NSSize(width: pointSize, height: pointSize)
        image.accessibilityDescription = accessibilityDescription
        button.image = image
    }

    private var accessibilityDescription: String {
        if let target = presenceSnapshot.targetApp {
            return "Conduit, \(presenceSnapshot.state.rawValue), controlling \(target)"
        }
        return "Conduit, \(presenceSnapshot.summary)"
    }

    // MARK: - NSMenuDelegate

    /// Single rebuild hook (menuNeedsUpdate only — avoid double rebuild with menuWillOpen).
    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    // MARK: - Menu build

    private func rebuildMenu() {
        menu.removeAllItems()

        let status = NSMenuItem(
            title: "Status: \(appModel.status.rawValue) · \(presenceSnapshot.summary)",
            action: nil,
            keyEquivalent: ""
        )
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(NSMenuItem.separator())

        let show = NSMenuItem(title: "Show Rail", action: #selector(showRail), keyEquivalent: "l")
        show.keyEquivalentModifierMask = [.command, .shift]
        show.target = self
        menu.addItem(show)

        if let obj = appModel.activeObjective {
            let title = truncatedMenuTitle("Objective: \(obj.title)", max: 48)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        let pending = appModel.pendingApprovals.count
        let approvals = NSMenuItem(
            title: "Approvals pending: \(pending)",
            action: #selector(openApprovals),
            keyEquivalent: ""
        )
        approvals.target = self
        approvals.isEnabled = pending > 0
        menu.addItem(approvals)

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "Quit Conduit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.button?.toolTip = "Conduit — \(appModel.status.rawValue)"
    }

    private func truncatedMenuTitle(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        let end = text.index(text.startIndex, offsetBy: max - 1)
        return String(text[..<end]) + "…"
    }

    // MARK: - Actions

    @objc private func showRail() {
        onToggleRail?()
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func openApprovals() {
        onOpenApprovals?()
    }

    @objc private func quit() {
        onQuit?()
    }
}
