import AppKit
import SwiftUI

final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let appModel: AppModel
    /// Single menu instance; contents rebuilt when about to open (no 1s timer).
    private let menu = NSMenu()

    var onToggleRail: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenApprovals: (() -> Void)?
    var onQuit: (() -> Void)?
    var railVisibilityProvider: () -> Bool = { false }

    init(appModel: AppModel) {
        self.appModel = appModel
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            if let brand = BrandAssets.menuBarIcon() {
                // Template monochrome C — macOS tints for light/dark menu bar
                brand.isTemplate = true
                // Explicit point size so the status item doesn't shrink the glyph
                let pt = BrandAssets.menuBarPoints
                brand.size = NSSize(width: pt, height: pt)
                button.image = brand
                button.imagePosition = .imageOnly
            } else {
                button.image = NSImage(
                    systemSymbolName: "bolt.horizontal.circle.fill",
                    accessibilityDescription: "Conduit"
                )
                button.image?.isTemplate = true
            }
            button.image?.accessibilityDescription = "Conduit"
            button.toolTip = "Conduit"
        }

        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()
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
            title: "Status: \(appModel.status.rawValue) — \(appModel.statusDetail)",
            action: nil,
            keyEquivalent: ""
        )
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(NSMenuItem.separator())

        let show = NSMenuItem(
            title: railVisibilityProvider() ? "Hide Rail" : "Show Rail",
            action: #selector(showRail),
            keyEquivalent: "l"
        )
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
