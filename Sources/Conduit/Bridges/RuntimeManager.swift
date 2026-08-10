import Foundation
import Combine
import ConduitCore

final class RuntimeManager: ObservableObject {
    private weak var appModel: AppModel?
    private var client: SidecarHTTPClient
    private var process: Process?
    private var healthTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var lifecycleGeneration = UUID()
    private var authToken: String = ""
    /// Expected process identity from spawn; health must echo matching nonce.
    private var sidecarNonce: String = ""
    private var ownedPort: Int = 8742
    /// AppModel wires this into the shared activity/journal projection.
    var onComputerUseEvent: ((ComputerUseRunEvent) -> Void)?
    private var activeComputerUseRunID: String?
    private var activeComputerUsePromptHash: String?
    private var activeComputerUseTargetBundleID: String?
    private var activeComputerUseTargetApp: String?
    private var activeComputerUseTerminal = false
    private var activeStreamID: UUID?

    /// Shared sidecar HTTP client (health, SSE chat, Super REST). Token/port set at start.
    var sidecarClient: SidecarHTTPClient { client }

    init(port: Int = 8742) {
        ownedPort = port
        client = SidecarHTTPClient(port: port)
    }

    func attach(appModel: AppModel) {
        self.appModel = appModel
        ownedPort = appModel.runtimePort
        appModel.$lastFocusContext
            .receive(on: RunLoop.main)
            .sink { [weak self] context in
                self?.validateComputerUseContext(context)
            }
            .store(in: &cancellables)
        Task {
            await client.updatePort(appModel.runtimePort)
        }
    }

    func startIfNeeded() {
        guard let appModel else { return }
        startTask?.cancel()
        let generation = UUID()
        lifecycleGeneration = generation
        appModel.status = .starting
        appModel.statusDetail = "Starting sidecar…"

        // Always mint a fresh token + nonce and spawn our own sidecar (never trust foreign listeners)
        authToken = UUID().uuidString + UUID().uuidString
        sidecarNonce = UUID().uuidString + UUID().uuidString
        appModel.runtimeAuthToken = authToken
        startTask = Task { [weak self] in
            guard let self else { return }
            await self.client.setAuthToken(self.authToken)
            await self.client.updatePort(appModel.runtimePort)
            guard !Task.isCancelled, self.lifecycleGeneration == generation else { return }
            self.ownedPort = appModel.runtimePort

            // Kill anything we previously owned
            if let process = self.process, process.isRunning {
                process.terminate()
            }
            self.process = nil

            do {
                try self.launchSidecar(
                    port: appModel.runtimePort,
                    token: self.authToken,
                    nonce: self.sidecarNonce
                )
                try await self.waitUntilHealthy(timeout: 15)
                guard !Task.isCancelled, self.lifecycleGeneration == generation else {
                    if let process = self.process, process.isRunning { process.terminate() }
                    return
                }
                await MainActor.run {
                    guard self.lifecycleGeneration == generation else { return }
                    appModel.status = .ready
                    appModel.statusDetail = "Runtime ready"
                    appModel.receiveActivityEvent(AgentActivityEvent(
                        source: .system,
                        kind: .system,
                        phase: .completed,
                        sessionID: appModel.sessionID,
                        objectiveID: appModel.activeObjectiveID,
                        summary: "Runtime ready"
                    ))
                    appModel.refreshDayflow(client: self.client)
                }
                guard self.lifecycleGeneration == generation else { return }
                self.startHealthLoop(generation: generation)
            } catch {
                guard !Task.isCancelled, self.lifecycleGeneration == generation else { return }
                ConduitLog.error("Sidecar start failed: \(error.localizedDescription)")
                await MainActor.run {
                    guard self.lifecycleGeneration == generation else { return }
                    appModel.status = .error
                    appModel.statusDetail = "Sidecar failed — see Settings"
                    appModel.receiveActivityEvent(AgentActivityEvent(
                        source: .system,
                        kind: .system,
                        phase: .failed,
                        sessionID: appModel.sessionID,
                        objectiveID: appModel.activeObjectiveID,
                        summary: "Runtime unavailable"
                    ))
                }
            }
        }
    }

    func stop() {
        lifecycleGeneration = UUID()
        startTask?.cancel()
        startTask = nil
        healthTask?.cancel()
        healthTask = nil
        activeStreamID = nil
        streamTask?.cancel()
        streamTask = nil
        requestComputerUseCancellation(runID: activeComputerUseRunID)
        emitActiveComputerUseIfNeeded(
            phase: .cancelled,
            summary: "Computer-use run stopped with the runtime",
            reason: .sessionEnded
        )
        if let process, process.isRunning {
            process.terminate()
        }
        process = nil
    }

    func restart() {
        stop()
        startIfNeeded()
    }

    func cancelStream() {
        let wasComputerUse = activeComputerUseRunID != nil
        if wasComputerUse {
            cancelActiveComputerUse(reason: .userStopped, summary: "Computer-use run stopped by the user")
        } else {
            activeStreamID = nil
            streamTask?.cancel()
            streamTask = nil
        }
        if let appModel {
            if !wasComputerUse {
                appModel.receiveActivityEvent(AgentActivityEvent(
                    source: .runtime,
                    kind: .chat,
                    phase: .cancelled,
                    sessionID: appModel.sessionID,
                    objectiveID: appModel.activeObjectiveID,
                    summary: "Chat stopped"
                ))
            }
            finishStream(on: appModel, status: .ready, detail: "Stopped", onlyIfWorking: true)
        }
    }

    func cancelActiveComputerUse(
        reason: ComputerUseRevocationReason,
        summary: String
    ) {
        guard activeComputerUseRunID != nil else { return }
        requestComputerUseCancellation(runID: activeComputerUseRunID)
        activeStreamID = nil
        streamTask?.cancel()
        streamTask = nil
        emitActiveComputerUseIfNeeded(
            phase: .cancelled,
            summary: summary,
            reason: reason
        )
        if let appModel {
            finishStream(on: appModel, status: .ready, detail: "Stopped", onlyIfWorking: true)
        }
    }

    private func requestComputerUseCancellation(runID: String?) {
        guard let runID, !runID.isEmpty else { return }
        Task { [client] in
            try? await client.cancelComputerUse(runID: runID)
        }
    }

    private func validateComputerUseContext(_ context: FocusedAppContext) {
        guard activeComputerUseRunID != nil else { return }
        let reason: ComputerUseRevocationReason
        let summary: String
        if context.isTCCDialog {
            reason = .tccDialog
            summary = "Computer-use run stopped while a macOS privacy dialog is focused"
        } else if context.secureFieldActive {
            reason = .secureField
            summary = "Computer-use run stopped at a secure field"
        } else if context.isExcluded {
            reason = .excludedApp
            summary = "Computer-use run stopped for an excluded app"
        } else if !context.axTrusted {
            reason = .permissionUnavailable
            summary = "Computer-use run stopped because Accessibility is unavailable"
        } else if let target = activeComputerUseTargetBundleID,
                  context.bundleID != target {
            reason = .targetChanged
            summary = "Computer-use run stopped because the target app changed"
        } else {
            return
        }
        cancelActiveComputerUse(reason: reason, summary: summary)
    }

    /// Shared stream completion for cancel / success / error (W9).
    private func finishStream(
        on appModel: AppModel,
        status: AppStatus,
        detail: String,
        onlyIfWorking: Bool = false
    ) {
        appModel.isStreaming = false
        if onlyIfWorking {
            if appModel.status == .working {
                appModel.status = status
                appModel.statusDetail = detail
            }
        } else {
            appModel.status = status
            appModel.statusDetail = detail
        }
    }

    func sendCurrentDraft() {
        guard let appModel else { return }

        // Stop while streaming
        if appModel.isStreaming {
            cancelStream()
            return
        }

        let text = appModel.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let usingHermes = appModel.effectiveIdentity == .hermes
        if !appModel.canChat {
            // Config gap is UX, not runtime failure — keep StatusDot out of Error (Chat empty state also nudges Settings).
            appModel.actionFeedback = "Configure \(appModel.effectiveIdentity.displayName) in Settings"
            appModel.selectedTab = .settings
            return
        }

        // Computer-use requires pending R3 approval (shared preflight)
        let wantCU = usingHermes && appModel.hermesComputerUse
        if !appModel.requireComputerUseApprovalIfNeeded(
            wantCU: wantCU,
            promptPreview: text,
            originTab: .chat
        ) {
            // Action UX channel (U6) — do not write runtime statusDetail for CU gate
            appModel.actionFeedback = "Approve computer use in Actions, then send again"
            return
        }

        appModel.appendUserMessage(text)
        appModel.draft = ""
        let assistantID = appModel.beginAssistantMessage()
        appModel.receiveActivityEvent(AgentActivityEvent(
            source: .runtime,
            kind: .chat,
            phase: .waiting,
            sessionID: appModel.sessionID,
            objectiveID: appModel.activeObjectiveID,
            summary: "Request accepted"
        ))
        appModel.isStreaming = true
        appModel.status = .working
        appModel.statusDetail = usingHermes
            ? (wantCU ? "Agent + computer use…" : "Full agent…")
            : "Using \(appModel.effectiveIdentity.displayName)"

        // Consume one-shot CU approval at successful dispatch (bind to approved prompt)
        let approvedActionID = appModel.computerUseApprovedActionID
        let approvedPromptHash = appModel.computerUseApprovedPromptHash
        let useCU = appModel.consumeComputerUseApprovalIfNeeded(wantCU: wantCU, promptPreview: text)
        if useCU {
            activeComputerUseRunID = "cu_" + (approvedActionID ?? UUID().uuidString)
            activeComputerUsePromptHash = approvedPromptHash ?? ActionPipeline.stablePromptHash(text)
            activeComputerUseTargetBundleID = appModel.lastFocusContext.bundleID.isEmpty
                ? nil
                : appModel.lastFocusContext.bundleID
            activeComputerUseTargetApp = appModel.lastFocusContext.bundleID.isEmpty
                ? nil
                : appModel.lastFocusContext.appName
            activeComputerUseTerminal = false
            emitActiveComputerUse(phase: .started, summary: "Computer-use run started")
        } else {
            activeComputerUseRunID = nil
            activeComputerUsePromptHash = nil
            activeComputerUseTargetBundleID = nil
            activeComputerUseTargetApp = nil
            activeComputerUseTerminal = false
        }

        var history: [ChatTurnDTO] = appModel.messages.compactMap { msg in
            switch msg.role {
            case .user: return ChatTurnDTO(role: "user", content: msg.content)
            case .assistant where !msg.content.isEmpty && msg.id != assistantID:
                return ChatTurnDTO(role: "assistant", content: msg.content)
            default: return nil
            }
        }

        if let preamble = appModel.workContextPreamble(focus: appModel.lastFocusContext) {
            history.insert(
                ChatTurnDTO(
                    role: "user",
                    content: "[Conduit work context — use as background; do not invent facts beyond this]\n\(preamble)"
                ),
                at: 0
            )
            history.insert(
                ChatTurnDTO(role: "assistant", content: "Understood. I’ll use the work context for this objective."),
                at: 1
            )
        }

        let identityId = appModel.effectiveIdentity.rawValue
        let omitKeys = usingHermes
        let request = MessageRequestDTO(
            protocolVersion: "1.0",
            sessionId: appModel.sessionID,
            objectiveId: appModel.activeObjectiveID,
            identityId: identityId,
            messages: history,
            credentials: CredentialsDTO(
                openaiApiKey: omitKeys || appModel.openaiAPIKey.isEmpty ? nil : appModel.openaiAPIKey,
                openaiBaseUrl: omitKeys ? nil : appModel.openaiBaseURL,
                openaiModel: omitKeys ? nil : appModel.openaiModel,
                geminiApiKey: omitKeys || appModel.geminiAPIKey.isEmpty ? nil : appModel.geminiAPIKey,
                geminiModel: omitKeys ? nil : appModel.geminiModel
            ),
            engine: usingHermes ? "hermes" : nil,
            computerUse: useCU,
            runId: activeComputerUseRunID
        )

        streamTask?.cancel()
        activeStreamID = nil
        streamTask = Task { [weak self] in
            guard let self else { return }
            guard !Task.isCancelled else { return }
            let streamID = UUID()
            let registered = await MainActor.run { () -> Bool in
                guard !Task.isCancelled else { return false }
                self.activeStreamID = streamID
                return true
            }
            guard registered, !Task.isCancelled else { return }
            do {
                try await self.client.streamMessage(request: request) { event in
                    Task { @MainActor in
                        self.handle(event: event, assistantID: assistantID, streamID: streamID)
                    }
                }
                await MainActor.run {
                    guard self.activeStreamID == streamID else { return }
                    self.activeStreamID = nil
                    appModel.receiveActivityEvent(AgentActivityEvent(
                        source: .runtime,
                        kind: .chat,
                        phase: .completed,
                        sessionID: appModel.sessionID,
                        objectiveID: appModel.activeObjectiveID,
                        summary: "Response complete"
                    ))
                    self.emitActiveComputerUseIfNeeded(
                        phase: .completed,
                        summary: "Computer-use run completed"
                    )
                    self.finishStream(on: appModel, status: .ready, detail: "Ready", onlyIfWorking: true)
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard self.activeStreamID == streamID else { return }
                    self.activeStreamID = nil
                    appModel.receiveActivityEvent(AgentActivityEvent(
                        source: .runtime,
                        kind: .chat,
                        phase: .cancelled,
                        sessionID: appModel.sessionID,
                        objectiveID: appModel.activeObjectiveID,
                        summary: "Chat stopped"
                    ))
                    self.emitActiveComputerUseIfNeeded(
                        phase: .cancelled,
                        summary: "Computer-use run stopped by the user",
                        reason: .userStopped
                    )
                    self.finishStream(on: appModel, status: .ready, detail: "Stopped")
                }
            } catch {
                await MainActor.run {
                    guard self.activeStreamID == streamID else { return }
                    self.activeStreamID = nil
                    appModel.receiveActivityEvent(AgentActivityEvent(
                        source: .system,
                        kind: .system,
                        phase: .failed,
                        sessionID: appModel.sessionID,
                        objectiveID: appModel.activeObjectiveID,
                        summary: "Runtime request failed"
                    ))
                    self.emitActiveComputerUseIfNeeded(
                        phase: .failed,
                        summary: "Computer-use run failed",
                        reason: .runtimeFailed
                    )
                    self.finishStream(on: appModel, status: .error, detail: error.localizedDescription)
                    if let idx = appModel.messages.firstIndex(where: { $0.id == assistantID }),
                       appModel.messages[idx].content.isEmpty {
                        appModel.messages[idx].content = "Error: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func handle(event: RuntimeSSEEvent, assistantID: UUID, streamID: UUID) {
        guard activeStreamID == streamID else { return }
        guard let appModel else { return }
        switch event {
        case .assistantDelta(let text):
            appModel.receiveActivityEvent(AgentActivityEvent(
                source: .runtime,
                kind: .chat,
                phase: .running,
                sessionID: appModel.sessionID,
                objectiveID: appModel.activeObjectiveID,
                summary: "Response streaming"
            ))
            appModel.appendAssistantDelta(id: assistantID, text: text)
        case .assistantCompleted(let text):
            appModel.receiveActivityEvent(AgentActivityEvent(
                source: .runtime,
                kind: .chat,
                phase: .completed,
                sessionID: appModel.sessionID,
                objectiveID: appModel.activeObjectiveID,
                summary: "Response complete"
            ))
            if !text.isEmpty {
                appModel.setAssistantContent(id: assistantID, text: text)
            }
        case .runtimeError(_, let message):
            appModel.receiveActivityEvent(AgentActivityEvent(
                source: .system,
                kind: .system,
                phase: .failed,
                sessionID: appModel.sessionID,
                objectiveID: appModel.activeObjectiveID,
                summary: "Runtime error"
            ))
            emitActiveComputerUseIfNeeded(
                phase: .failed,
                summary: "Computer-use runtime error",
                reason: .runtimeFailed
            )
            appModel.status = .error
            appModel.statusDetail = message
            appModel.appendAssistantDelta(id: assistantID, text: "\n\n[Error] \(message)")
        case .agentEvent(let event):
            if event.runID == activeComputerUseRunID {
                activeComputerUseTerminal = [.completed, .cancelled, .blocked, .failed].contains(event.phase)
                onComputerUseEvent?(enrichedComputerUseEvent(event, appModel: appModel))
            }
        case .done, .unknown:
            break
        }
    }

    private func emitActiveComputerUseIfNeeded(
        phase: ComputerUseRunPhase,
        summary: String,
        reason: ComputerUseRevocationReason? = nil
    ) {
        guard activeComputerUseRunID != nil else { return }
        guard !activeComputerUseTerminal else {
            activeComputerUseRunID = nil
            activeComputerUsePromptHash = nil
            activeComputerUseTargetBundleID = nil
            activeComputerUseTargetApp = nil
            return
        }
        emitActiveComputerUse(phase: phase, summary: summary, reason: reason)
        activeComputerUseTerminal = true
        activeComputerUseRunID = nil
        activeComputerUsePromptHash = nil
        activeComputerUseTargetBundleID = nil
        activeComputerUseTargetApp = nil
    }

    private func emitActiveComputerUse(
        phase: ComputerUseRunPhase,
        summary: String,
        reason: ComputerUseRevocationReason? = nil
    ) {
        guard let runID = activeComputerUseRunID, let appModel else { return }
        let targetApp = activeComputerUseTargetApp
            ?? (appModel.lastFocusContext.bundleID.isEmpty ? nil : appModel.lastFocusContext.appName)
        onComputerUseEvent?(ComputerUseRunEvent(
            runID: runID,
            phase: phase,
            sessionID: appModel.sessionID,
            objectiveID: appModel.activeObjectiveID,
            promptHash: activeComputerUsePromptHash,
            targetApp: targetApp,
            summary: summary,
            revocationReason: reason
        ))
    }

    private func enrichedComputerUseEvent(
        _ event: ComputerUseRunEvent,
        appModel: AppModel
    ) -> ComputerUseRunEvent {
        let previous = appModel.latestComputerUseEvent
        let targetApp = event.targetApp
            ?? previous?.targetApp
            ?? (appModel.lastFocusContext.bundleID.isEmpty ? nil : appModel.lastFocusContext.appName)
        let promptHash = event.promptHash ?? previous?.promptHash
        guard targetApp != nil || promptHash != nil else { return event }
        return ComputerUseRunEvent(
            id: event.id,
            at: event.at,
            runID: event.runID,
            phase: event.phase,
            sessionID: event.sessionID,
            objectiveID: event.objectiveID,
            promptHash: promptHash,
            targetApp: targetApp,
            summary: event.summary,
            revocationReason: event.revocationReason
        )
    }

    private func launchSidecar(port: Int, token: String, nonce: String) throws {
        let script = SidecarLocator.pythonEntryPoint()
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw RuntimeClientError.streamFailed("Sidecar not found at \(script.path)")
        }

        var env = ProcessInfo.processInfo.environment
        env["CONDUIT_SIDECAR_TOKEN"] = token
        env["CONDUIT_SIDECAR_NONCE"] = nonce
        env["CONDUIT_ALLOW_INSECURE"] = "0"
        // Bundled Tools: app Resources/bin (cua-driver, hermes shims) + user-local
        var pathPrefixes: [String] = []
        let resourcesBin = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/bin")
        if FileManager.default.fileExists(atPath: resourcesBin.path) {
            pathPrefixes.append(resourcesBin.path)
            env["CONDUIT_BIN_DIR"] = resourcesBin.path
            env["CONDUIT_RESOURCES_BIN"] = resourcesBin.path
        }
        let homeLocal = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin").path
        pathPrefixes.append(homeLocal)
        if let hermes = env["HERMES_BIN"], !hermes.isEmpty {
            pathPrefixes.insert(URL(fileURLWithPath: hermes).deletingLastPathComponent().path, at: 0)
        }
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = (pathPrefixes + [existingPath]).joined(separator: ":")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script.path, "--port", "\(port)"]
        process.environment = env
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        ConduitLog.info("Launched sidecar pid=\(process.processIdentifier) port=\(port)")
    }

    private func probeHealthy() async -> Bool {
        do {
            let health = try await client.health()
            guard health.status == "ok" else { return false }
            // Anti-hijack: when we minted a nonce, health must echo the same value
            if !sidecarNonce.isEmpty {
                guard health.nonce == sidecarNonce else {
                    ConduitLog.error("Health nonce mismatch — foreign process on port?")
                    return false
                }
            }
            return true
        } catch {
            return false
        }
    }

    private func waitUntilHealthy(timeout: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await probeHealthy() { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw RuntimeClientError.unhealthy
    }

    private func startHealthLoop(generation: UUID) {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, let appModel = self.appModel else { continue }
                guard self.lifecycleGeneration == generation else { return }
                if appModel.isStreaming { continue }
                let ok = await self.probeHealthy()
                guard self.lifecycleGeneration == generation else { return }
                if !ok {
                    ConduitLog.error("Health check failed; restarting sidecar")
                    await MainActor.run {
                        guard self.lifecycleGeneration == generation else { return }
                        self.stop()
                        self.startIfNeeded()
                    }
                    return
                } else if appModel.status == .error {
                    await MainActor.run {
                        guard self.lifecycleGeneration == generation else { return }
                        appModel.status = .ready
                        appModel.statusDetail = "Runtime recovered"
                    }
                }
            }
        }
    }
}

enum SidecarLocator {
    static func pythonEntryPoint() -> URL {
        var candidates: [URL] = [
            Bundle.main.bundleURL
                .appendingPathComponent("Contents/Resources/Sidecar/conduit_runtime/server.py"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Sidecar/conduit_runtime/server.py"),
            URL(fileURLWithPath: CommandLine.arguments[0])
                .deletingLastPathComponent()
                .appendingPathComponent("Sidecar/conduit_runtime/server.py"),
            URL(fileURLWithPath: CommandLine.arguments[0])
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/Sidecar/conduit_runtime/server.py")
        ]
        if let root = ProcessInfo.processInfo.environment["CONDUIT_REPO_ROOT"] {
            candidates.append(
                URL(fileURLWithPath: root).appendingPathComponent("Sidecar/conduit_runtime/server.py")
            )
        }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return candidates[1]
    }
}
