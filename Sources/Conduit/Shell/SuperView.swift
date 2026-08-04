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

    /// Light port/token sync for Super REST. RuntimeManager owns mint + setAuthToken on start/restart;
    /// never clear a good client token with an empty `runtimeAuthToken` (race before publish).
    @MainActor
    private func syncClient(_ client: SidecarHTTPClient, port: Int, token: String) async {
        let currentPort = await client.baseURL.port
        if currentPort != port {
            await client.updatePort(port)
        }
        // Do not stomp RuntimeManager’s token with "" when AppModel has not published yet.
        if !token.isEmpty {
            await client.setAuthToken(token)
        }
    }

    @MainActor
    func refresh(client: SidecarHTTPClient, port: Int, token: String) async {
        busy = true
        defer { busy = false }
        await syncClient(client, port: port, token: token)
        do {
            let status = try await client.superStatus()
            hermesOK = status.hermes?.installed ?? false
            hermesVersion = status.hermes?.version ?? "—"
            cuaOK = status.cua?.installed ?? false
            dayflowOK = status.dayflow?.dbExists ?? false
            statusText = "Runtime ready"
            await loadDayflow(client: client, port: port, token: token)
        } catch {
            statusText = "Can't reach runtime. Restart from Settings."
            hermesOK = false
            cuaOK = false
        }
    }

    @MainActor
    func loadDayflow(client: SidecarHTTPClient, port: Int, token: String) async {
        do {
            await syncClient(client, port: port, token: token)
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
    func installCUA(client: SidecarHTTPClient, port: Int, token: String) async {
        busy = true
        log = "Installing computer-use driver…"
        defer { busy = false }
        do {
            await syncClient(client, port: port, token: token)
            let result = try await client.installCUA()
            log = String(describing: result)
            await refresh(client: client, port: port, token: token)
        } catch {
            log = "Computer-use driver install failed: \(error.localizedDescription)"
        }
    }

    @MainActor
    func runHermes(
        client: SidecarHTTPClient,
        port: Int,
        token: String,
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
            await syncClient(client, port: port, token: token)
            let text = try await client.hermesChat(prompt: computerUsePrompt, computerUse: useCU)
            log = text
            appModel.messages.append(
                ChatMessage(role: .assistant, content: "[Agent]\n\(text)", objectiveID: appModel.activeObjectiveID)
            )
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
            await panel.refresh(
                client: runtime.sidecarClient,
                port: appModel.runtimePort,
                token: appModel.runtimeAuthToken
            )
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
                        await panel.refresh(
                            client: runtime.sidecarClient,
                            port: appModel.runtimePort,
                            token: appModel.runtimeAuthToken
                        )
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

                Toggle(
                    "Route Chat through full agent",
                    isOn: Binding(
                        get: { appModel.useHermesEngine },
                        set: { appModel.setUseHermesEngine($0) }
                    )
                )
                .font(.system(size: 12))
                .toggleStyle(.switch)
                .controlSize(.small)

                Toggle(
                    "Allow computer use with agent",
                    isOn: Binding(
                        get: { appModel.hermesComputerUse },
                        set: { appModel.setHermesComputerUse($0) }
                    )
                )
                .font(.system(size: 12))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!appModel.useHermesEngine && appModel.selectedIdentity != .hermes)

                if !panel.cuaOK {
                    ConduitSecondaryButton(title: panel.busy ? "Installing…" : "Install computer-use driver") {
                        Task {
                            await panel.installCUA(
                                client: runtime.sidecarClient,
                                port: appModel.runtimePort,
                                token: appModel.runtimeAuthToken
                            )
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
                            port: appModel.runtimePort,
                            token: appModel.runtimeAuthToken,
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
                            await panel.loadDayflow(
                                client: runtime.sidecarClient,
                                port: appModel.runtimePort,
                                token: appModel.runtimeAuthToken
                            )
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
