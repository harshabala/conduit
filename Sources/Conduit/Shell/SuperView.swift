import AppKit
import SwiftUI
import ConduitCore

/// Holds Super tab UI state (class so async updates work under Swift 6 / CLT).
enum SuperOperation: Equatable {
    case idle
    case refreshing
    case installingCUA
    case runningHermes
    case cancellingHermes
}

@MainActor
final class SuperPanelModel: ObservableObject {
    @Published var statusText: String = "Checking engines…"
    @Published var hermesOK = false
    @Published var cuaOK = false
    @Published var dayflowOK = false
    @Published var hermesVersion = "—"
    @Published var cards: [DayflowCardDTO] = []
    @Published var dayflowMessage = ""
    @Published private(set) var operation: SuperOperation = .idle
    @Published var log: String = ""
    @Published var computerUsePrompt: String = "Describe the focused window and suggest the next work step."
    @Published private(set) var canRetryHermesCancellation = false
    private var hermesTask: Task<Void, Never>?
    private var hermesGeneration: UInt64 = 0
    private var hermesRunID: String?
    private var hermesCancellation: HermesRunCancellation?
    private weak var runtime: RuntimeManager?

    var busy: Bool { operation != .idle }
    var isHermesRunning: Bool { operation == .runningHermes }
    var isHermesCancelling: Bool { operation == .cancellingHermes }
    var isRefreshing: Bool { operation == .refreshing }
    var isInstallingCUA: Bool { operation == .installingCUA }

    deinit {
        hermesTask?.cancel()
    }

    /// Super REST uses RuntimeManager's already-authenticated `sidecarClient`.
    /// Do not re-sync port/token here (no empty-token overwrite).
    @MainActor
    func refresh(client: SidecarHTTPClient, appModel: AppModel) async {
        guard operation == .idle else { return }
        operation = .refreshing
        defer {
            if operation == .refreshing {
                operation = .idle
            }
        }
        await refreshContents(client: client, appModel: appModel)
    }

    private func refreshContents(client: SidecarHTTPClient, appModel: AppModel) async {
        do {
            let status = try await client.superStatus()
            let readiness = HermesReadiness.fromStatus(
                installed: status.hermes?.installed,
                version: status.hermes?.version,
                detail: status.hermes?.detail
            )
            appModel.setHermesReadiness(readiness)
            hermesOK = readiness.isUsable
            hermesVersion = status.hermes?.version ?? "—"
            cuaOK = status.cua?.installed ?? false
            dayflowOK = status.dayflow?.dbExists ?? false
            statusText = readiness.isUsable
                ? "Runtime ready · Hermes available"
                : "Runtime ready · \(readiness.detail)"
            await loadDayflowData(client: client)
        } catch {
            statusText = "Can't reach runtime. Restart from Settings."
            appModel.setHermesReadiness(
                .checkFailed(detail: "Couldn’t verify Hermes availability. Restart the runtime and try again.")
            )
            hermesOK = false
            cuaOK = false
        }
    }

    @MainActor
    func loadDayflow(client: SidecarHTTPClient) async {
        guard operation == .idle else { return }
        operation = .refreshing
        defer {
            if operation == .refreshing {
                operation = .idle
            }
        }
        await loadDayflowData(client: client)
    }

    private func loadDayflowData(client: SidecarHTTPClient) async {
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
    func installCUA(client: SidecarHTTPClient, appModel: AppModel) async {
        guard operation == .idle else { return }
        operation = .installingCUA
        log = "Installing computer-use driver…"
        defer {
            if operation == .installingCUA {
                operation = .idle
            }
        }
        do {
            let result = try await client.installCUA()
            log = String(describing: result)
            operation = .refreshing
            await refreshContents(client: client, appModel: appModel)
            operation = .idle
        } catch {
            log = "Computer-use driver install failed: \(error.localizedDescription)"
        }
    }

    @MainActor
    func runHermes(
        runtime: RuntimeManager,
        computerUse: Bool,
        appModel: AppModel
    ) {
        let client = runtime.sidecarClient
        guard hermesOK else {
            log = appModel.hermesReadiness.detail
            return
        }
        guard operation == .idle else { return }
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

        log = "Agent running…"
        hermesGeneration &+= 1
        let generation = hermesGeneration
        let runID = UUID().uuidString
        let sourcePrompt = computerUsePrompt
        var prompt = sourcePrompt
        if let preamble = appModel.workContextPreamble(focus: appModel.lastFocusContext) {
            prompt =
                "[Conduit work context — use as background; do not invent facts beyond this]\n\(preamble)\n\n\(prompt)"
        }
        let cancellation = HermesRunCancellation {
            try await client.cancelHermesRun(runID: runID)
        }
        hermesRunID = runID
        hermesCancellation = cancellation
        self.runtime = runtime
        canRetryHermesCancellation = false
        operation = .runningHermes
        runtime.registerHermesCancellationOwner(
            runID: runID,
            generation: generation,
            cancellation: cancellation,
            onCancellationRequested: { [weak self] in
                self?.requestHermesCancellation(
                    runID: runID,
                    generation: generation
                )
            },
            onOutcome: { [weak self] outcome in
                self?.applyHermesCancellationOutcome(
                    outcome,
                    runID: runID,
                    generation: generation
                )
            }
        )
        hermesTask = Task { @MainActor [weak self] in
            await withTaskCancellationHandler {
                do {
                    let text = try await client.hermesChat(
                        prompt: prompt,
                        computerUse: useCU,
                        runID: runID
                    )
                    try Task.checkCancellation()
                    guard let self, self.hermesGeneration == generation else { return }
                    self.log = text
                    appModel.appendAgentResult(prompt: sourcePrompt, result: text)
                    self.finishHermesRun()
                } catch is CancellationError {
                    guard let self else { return }
                    await self.resolveHermesCancellation(
                        cancellation,
                        runID: runID,
                        generation: generation
                    )
                } catch let error as HermesExecutionTerminationError {
                    guard let self, self.hermesGeneration == generation else { return }
                    self.applyHermesCancellationOutcome(
                        .success(error.result),
                        runID: runID,
                        generation: generation,
                        confirmedMessage: error.localizedDescription
                    )
                } catch {
                    guard let self, self.hermesGeneration == generation else { return }
                    self.runtime?.noteHermesExecutionCleanupUnconfirmed(
                        runID: runID,
                        generation: generation
                    )
                    self.hermesTask = nil
                    self.operation = .cancellingHermes
                    self.canRetryHermesCancellation = true
                    self.log = "Agent error: \(error.localizedDescription). Cleanup is unconfirmed; retry stop."
                }
            } onCancel: {
                cancellation.requestCancellation()
            }
        }
    }

    func cancelHermesRun() async {
        guard let runID = hermesRunID,
              let cancellation = hermesCancellation else { return }

        if operation == .runningHermes, let task = hermesTask {
            requestHermesCancellation(
                runID: runID,
                generation: hermesGeneration
            )
            await task.value
            return
        }

        guard operation == .cancellingHermes, canRetryHermesCancellation else { return }
        canRetryHermesCancellation = false
        log = "Retrying stop…"
        await resolveHermesCancellation(
            cancellation,
            runID: runID,
            generation: hermesGeneration
        )
    }

    private func resolveHermesCancellation(
        _ cancellation: HermesRunCancellation,
        runID: String,
        generation: UInt64
    ) async {
        let outcome: Result<HermesCancellationResultDTO, Error>
        do {
            outcome = .success(try await cancellation.cancelAndWait())
        } catch {
            outcome = .failure(error)
        }

        guard hermesGeneration == generation, hermesRunID == runID else { return }
        hermesTask = nil
        applyHermesCancellationOutcome(
            outcome,
            runID: runID,
            generation: generation
        )
    }

    private func requestHermesCancellation(runID: String, generation: UInt64) {
        guard hermesGeneration == generation, hermesRunID == runID else { return }
        operation = .cancellingHermes
        canRetryHermesCancellation = false
        log = "Stopping agent…"
        hermesTask?.cancel()
    }

    private func applyHermesCancellationOutcome(
        _ outcome: Result<HermesCancellationResultDTO, Error>,
        runID: String,
        generation: UInt64,
        confirmedMessage: String? = nil
    ) {
        guard hermesGeneration == generation, hermesRunID == runID else { return }
        hermesTask = nil
        switch outcome {
        case .success(let result):
            guard runtime?.recordHermesCancellationResult(
                result,
                runID: runID,
                generation: generation
            ) == true else {
                operation = .cancellingHermes
                canRetryHermesCancellation = true
                log = "Stop confirmation did not match this run. Retry stop to try again."
                return
            }
            if result.confirmed {
                log = confirmedMessage ?? result.message
                finishHermesRun()
            } else {
                operation = .cancellingHermes
                canRetryHermesCancellation = result.retryable
                log = "\(result.message) Retry stop to try again."
            }
        case .failure(let error):
            runtime?.noteHermesExecutionTerminationFailure(
                runID: runID,
                generation: generation
            )
            operation = .cancellingHermes
            canRetryHermesCancellation = true
            log = "Couldn’t stop agent: \(error.localizedDescription). Retry stop to try again."
        }
    }

    private func finishHermesRun() {
        if let runID = hermesRunID {
            runtime?.unregisterHermesCancellationOwner(
                runID: runID,
                generation: hermesGeneration
            )
        }
        hermesTask = nil
        hermesRunID = nil
        hermesCancellation = nil
        canRetryHermesCancellation = false
        if operation == .runningHermes || operation == .cancellingHermes {
            operation = .idle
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
            await panel.refresh(client: runtime.sidecarClient, appModel: appModel)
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
                Button(panel.isRefreshing ? "…" : "Refresh") {
                        Task {
                            await panel.refresh(client: runtime.sidecarClient, appModel: appModel)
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

                HermesEngineControls(appModel: appModel)

                if !panel.cuaOK {
                    ConduitSecondaryButton(title: panel.isInstallingCUA ? "Installing…" : "Install computer-use driver") {
                        Task {
                            await panel.installCUA(client: runtime.sidecarClient, appModel: appModel)
                        }
                    }
                    .disabled(panel.busy || !panel.hermesOK)
                }

                ConduitField(title: "Prompt", text: $panel.computerUsePrompt)

                ConduitPrimaryButton(
                    title: panel.isHermesCancelling
                        ? (panel.canRetryHermesCancellation ? "Retry stop" : "Stopping agent…")
                        : (panel.isHermesRunning ? "Stop agent" : "Run agent once"),
                    isEnabled: panel.hermesOK
                        && (panel.operation == .idle
                            || panel.isHermesRunning
                            || panel.canRetryHermesCancellation)
                ) {
                    if panel.isHermesRunning || panel.isHermesCancelling {
                        Task {
                            await panel.cancelHermesRun()
                        }
                    } else {
                        panel.runHermes(
                            runtime: runtime,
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
                    .disabled(panel.busy)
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
