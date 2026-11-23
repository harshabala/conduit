import AppKit
import SwiftUI

/// Holds Super tab UI state (class so async updates work under Swift 6 / CLT).
final class SuperPanelModel: ObservableObject {
    @Published var statusText: String = "Checking engines…"
    @Published var hermesOK = false
    @Published var cuaOK = false
    @Published var dayflowOK = false
    @Published var hermesVersion = "—"
    @Published var cards: [DayflowCardDTO] = []
    @Published var dayflowMessage = ""
    @Published var busy = false
    @Published var log: String = ""
    @Published var computerUsePrompt: String = "Describe the focused window and suggest the next work step."

    /// Super REST uses RuntimeManager's already-authenticated `sidecarClient`.
    /// Do not re-sync port/token here (no empty-token overwrite).
    @MainActor
    func refresh(client: SidecarHTTPClient, force: Bool = false) async {
        busy = true
        defer { busy = false }
        do {
            let status = try await client.superStatus(refresh: force)
            hermesOK = status.hermes?.installed ?? false
            hermesVersion = status.hermes?.version ?? "—"
            cuaOK = status.cua?.installed ?? false
            dayflowOK = status.dayflow?.dbExists ?? false
            statusText = "Runtime ready"
            await loadDayflow(client: client)
        } catch {
            statusText = "Can't reach runtime. Restart from Settings."
            hermesOK = false
            cuaOK = false
        }
    }

    @MainActor
    func loadDayflow(client: SidecarHTTPClient) async {
        do {
            let tl = try await client.dayflowTimeline()
            cards = tl.cards ?? []
            dayflowOK = tl.ok == true
            dayflowMessage = tl.message
                ?? (tl.ok == true ? "Loaded \(cards.count) day journal cards." : "Day journal unavailable")
        } catch {
            dayflowMessage = "Day journal error: \(error.localizedDescription)"
        }
    }

    @MainActor
    func installCUA(client: SidecarHTTPClient) async {
        busy = true
        log = "Installing computer-use driver…"
        defer { busy = false }
        do {
            let result = try await client.installCUA()
            log = String(describing: result)
            await refresh(client: client)
        } catch {
            log = "Computer-use driver install failed: \(error.localizedDescription)"
        }
    }

    @MainActor
    func runHermes(
        client: SidecarHTTPClient,
        computerUse: Bool,
        appModel: AppModel
    ) async {
        let wantCU = computerUse
        if !appModel.requireComputerUseApprovalIfNeeded(
            wantCU: wantCU,
            promptPreview: computerUsePrompt,
            originTab: .superApp
        ) {
            log = "Approve computer use under Actions, then run again."
            return
        }
        let useCU = appModel.consumeComputerUseApprovalIfNeeded(
            wantCU: wantCU,
            promptPreview: computerUsePrompt
        )

        busy = true
        log = "Agent running…"
        defer { busy = false }
        do {
            var prompt = computerUsePrompt
            if let preamble = appModel.workContextPreamble(focus: appModel.lastFocusContext) {
                prompt =
                    "[Conduit work context — use as background; do not invent facts beyond this]\n\(preamble)\n\n\(prompt)"
            }
            let text = try await client.hermesChat(prompt: prompt, computerUse: useCU)
            log = text
            appModel.appendAgentResult(prompt: computerUsePrompt, result: text)
        } catch {
            log = "Agent error: \(error.localizedDescription)"
        }
    }
}

struct SuperView: View {
    @ObservedObject var appModel: AppModel
    @ObservedObject var runtime: RuntimeManager
    @StateObject private var panel = SuperPanelModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ConduitTheme.space4) {
                intro
                engines
                agentSection
                journalSection
                if !panel.log.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ConduitEyebrow(text: "Last output")
                        Text(panel.log)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ConduitTheme.fgSecondary)
                            .textSelection(.enabled)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(ConduitTheme.space3)
        }
        .background(ConduitTheme.bg)
        .task {
            await panel.refresh(client: runtime.sidecarClient)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            ConduitEyebrow(text: "Advanced")
            Text("Optional engines")
                .font(.system(size: 16, weight: .regular))
                .tracking(-0.3)
                .foregroundStyle(ConduitTheme.ink)
            Text("Deeper agent runs, computer use, and day journal. Daily work stays on Work and Chat.")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(ConduitTheme.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(panel.statusText)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgTertiary)
                    .lineLimit(1)
                Spacer()
                Button(panel.busy ? "…" : "Refresh") {
                    Task {
                        await panel.refresh(client: runtime.sidecarClient, force: true)
                    }
                }
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
                .buttonStyle(.plain)
                .disabled(panel.busy)
            }
        }
    }

    private var engines: some View {
        HStack(spacing: 8) {
            enginePill("Agent", panel.hermesOK, panel.hermesOK ? "ready" : "off")
            enginePill("Computer use", panel.cuaOK, panel.cuaOK ? "ready" : "setup")
            enginePill("Day journal", panel.dayflowOK, panel.dayflowOK ? "ready" : "empty")
        }
    }

    private func enginePill(_ name: String, _ ok: Bool, _ sub: String) -> some View {
        VStack(spacing: 4) {
            Text(name)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
            Text(sub)
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(ok ? ConduitTheme.success : ConduitTheme.mute)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(ConduitTheme.canvasCard)
        .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ConduitTheme.radiusCard, style: .continuous)
                .strokeBorder(ConduitTheme.hairline, lineWidth: 1)
        )
    }

    private var agentSection: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Agent & computer use")
                    .font(.system(size: 14, weight: .regular))
                    .tracking(-0.3)
                    .foregroundStyle(ConduitTheme.ink)
                Text(
                    panel.cuaOK
                        ? "Computer use is available. macOS will ask for Accessibility and Screen Recording once."
                        : "Computer use needs a one-time driver setup. Chat still works without it."
                )
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.fgSecondary)
                .fixedSize(horizontal: false, vertical: true)

                Text("Switch agent and computer use in Settings.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.fgSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !panel.cuaOK {
                    ConduitSecondaryButton(title: panel.busy ? "Installing…" : "Install computer-use driver") {
                        Task {
                            await panel.installCUA(client: runtime.sidecarClient)
                        }
                    }
                    .disabled(panel.busy || !panel.hermesOK)
                }

                ConduitField(title: "Prompt", text: $panel.computerUsePrompt)

                ConduitPrimaryButton(
                    title: panel.busy ? "Running…" : "Run agent once",
                    isEnabled: panel.hermesOK && !panel.busy
                ) {
                    Task {
                        await panel.runHermes(
                            client: runtime.sidecarClient,
                            computerUse: appModel.hermesComputerUse,
                            appModel: appModel
                        )
                    }
                }

                Button("Use agent in Chat tab") {
                    appModel.selectedIdentity = .hermes
                    appModel.setUseHermesEngine(true)
                    appModel.saveSettings() // persist identity selection
                    appModel.selectedTab = .chat
                    // Rail banner (visible after tab switch); settingsFlash only shows on Settings
                    appModel.actionFeedback = "Full agent selected for Chat"
                }
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.ink)
                .buttonStyle(.plain)
                .disabled(!panel.hermesOK)
            }
        }
    }

    private var journalSection: some View {
        ConduitCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Day journal")
                        .font(.system(size: 14, weight: .regular))
                        .tracking(-0.3)
                        .foregroundStyle(ConduitTheme.ink)
                    Spacer()
                    Button("Refresh") {
                        Task {
                            await panel.loadDayflow(client: runtime.sidecarClient)
                        }
                    }
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(ConduitTheme.ink)
                    .buttonStyle(.plain)
                }

                Text(
                    panel.dayflowMessage.isEmpty
                        ? "Timeline from your day journal when available."
                        : panel.dayflowMessage
                )
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(ConduitTheme.fgSecondary)
                .fixedSize(horizontal: false, vertical: true)

                if panel.cards.isEmpty {
                    Text("No journal cards yet. Capture a day in your day journal app, then refresh.")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(ConduitTheme.fgTertiary)
                } else {
                    ForEach(panel.cards.prefix(6)) { card in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(card.title ?? "Untitled")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(ConduitTheme.ink)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(card.start ?? "")-\(card.end ?? "")")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(ConduitTheme.fgTertiary)
                            }
                            if let summary = card.summary, !summary.isEmpty {
                                Text(summary)
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(ConduitTheme.fgSecondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 3)
                        Divider().overlay(ConduitTheme.border)
                    }
                }
            }
        }
    }
}
