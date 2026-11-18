import Foundation
import ConduitCore

final class RuntimeManager: ObservableObject {
    private weak var appModel: AppModel?
    private var client: SidecarHTTPClient
    private var process: Process?
    private var healthTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var authToken: String = ""
    /// Expected process identity from spawn; health must echo matching nonce.
    private var sidecarNonce: String = ""
    private var ownedPort: Int = 8742

    /// Shared sidecar HTTP client (health, SSE chat, Super REST). Token/port set at start.
    var sidecarClient: SidecarHTTPClient { client }

    init(port: Int = 8742) {
        ownedPort = port
        client = SidecarHTTPClient(port: port)
    }

    func attach(appModel: AppModel) {
        self.appModel = appModel
        ownedPort = appModel.runtimePort
        Task {
            await client.updatePort(appModel.runtimePort)
        }
    }

    func startIfNeeded() {
        guard let appModel else { return }
        appModel.status = .starting
        appModel.statusDetail = "Starting sidecar…"

        // Always mint a fresh token + nonce and spawn our own sidecar (never trust foreign listeners)
        authToken = UUID().uuidString + UUID().uuidString
        sidecarNonce = UUID().uuidString + UUID().uuidString
        appModel.runtimeAuthToken = authToken
        Task {
            await client.setAuthToken(authToken)
            await client.updatePort(appModel.runtimePort)
            ownedPort = appModel.runtimePort

            // Kill anything we previously owned
            if let process, process.isRunning {
                process.terminate()
            }
            process = nil

            do {
                try launchSidecar(port: appModel.runtimePort, token: authToken, nonce: sidecarNonce)
                try await waitUntilHealthy(timeout: 15)
                await MainActor.run {
                    appModel.status = .ready
                    appModel.statusDetail = "Runtime ready"
                }
                startHealthLoop()
                startGoalInboxLoop()
            } catch {
                ConduitLog.error("Sidecar start failed: \(error.localizedDescription)")
                await MainActor.run {
                    appModel.status = .error
                    appModel.statusDetail = "Sidecar failed — see Settings"
                }
            }
        }
    }

    func stop() {
        healthTask?.cancel()
        goalTask?.cancel()
        streamTask?.cancel()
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
        streamTask?.cancel()
        streamTask = nil
        if let appModel {
            finishStream(on: appModel, status: .ready, detail: "Stopped", onlyIfWorking: true)
        }
    }

    /// Shared stream completion for cancel / success / error (W9).
    private func finishStream(
        on appModel: AppModel,
        status: AppStatus,
        detail: String,
        onlyIfWorking: Bool = false
    ) {
        appModel.isStreaming = false
        if !onlyIfWorking || appModel.status == .working {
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

        // Tab questions are answered from the last consented snapshot only. No model, no browser.
        if let grounded = TabGrounding.answer(question: text, snapshot: appModel.lastTabSnapshot) {
            let shown = TabGrounding.review(answer: grounded, snapshot: appModel.lastTabSnapshot)
            appModel.appendUserMessage(text)
            appModel.draft = ""
            let id = appModel.beginAssistantMessage()
            appModel.setAssistantContent(id: id, text: shown)
            return
        }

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
        appModel.isStreaming = true
        appModel.status = .working
        appModel.statusDetail = usingHermes
            ? (wantCU ? "Agent + computer use…" : "Full agent…")
            : "Using \(appModel.effectiveIdentity.displayName)"

        // Consume one-shot CU approval at successful dispatch (bind to approved prompt)
        let useCU = appModel.consumeComputerUseApprovalIfNeeded(wantCU: wantCU, promptPreview: text)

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
            computerUse: useCU
        )

        streamTask?.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.client.streamMessage(request: request) { event in
                    Task { @MainActor in
                        self.handle(event: event, assistantID: assistantID)
                    }
                }
                await MainActor.run {
                    self.finishStream(on: appModel, status: .ready, detail: "Ready", onlyIfWorking: true)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.finishStream(on: appModel, status: .ready, detail: "Stopped")
                }
            } catch {
                await MainActor.run {
                    self.finishStream(on: appModel, status: .error, detail: error.localizedDescription)
                    if let idx = appModel.messages.firstIndex(where: { $0.id == assistantID }),
                       appModel.messages[idx].content.isEmpty {
                        appModel.messages[idx].content = "Error: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func handle(event: RuntimeSSEEvent, assistantID: UUID) {
        guard let appModel else { return }
        switch event {
        case .assistantDelta(let text):
            appModel.appendAssistantDelta(id: assistantID, text: text)
        case .assistantCompleted(let text):
            if !text.isEmpty {
                appModel.setAssistantContent(id: assistantID, text: text)
            }
        case .runtimeError(_, let message):
            appModel.status = .error
            appModel.statusDetail = message
            appModel.appendAssistantDelta(id: assistantID, text: "\n\n[Error] \(message)")
        case .done, .unknown:
            break
        }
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
        // --exit-with-parent: the sidecar stops itself if this app crashes or is killed.
        process.arguments = ["python3", script.path, "--port", "\(port)", "--exit-with-parent",
                             "--state-dir", ProfileService.goalsRoot.path]
        process.environment = env
        process.standardOutput = FileHandle.nullDevice
        process.standardError = openSidecarLog()
        try process.run()
        self.process = process
        ConduitLog.info("Launched sidecar pid=\(process.processIdentifier) port=\(port)")
    }

    /// Sidecar stderr goes to a size-capped log. The sidecar redacts secrets before writing.
    private func openSidecarLog() -> Any {
        let fm = FileManager.default
        let url = AppSupportJSON.logsURL.appendingPathComponent("sidecar.log")
        let maxBytes = 1_000_000
        if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? Int, size > maxBytes {
            let previous = url.appendingPathExtension("1")
            try? fm.removeItem(at: previous)
            try? fm.moveItem(at: url, to: previous)
        }
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return FileHandle.nullDevice }
        _ = try? handle.seekToEnd()
        return handle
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

    private var goalTask: Task<Void, Never>?

    /// Polls the goal inbox; approval items become actions in the normal approval policy.
    private func startGoalInboxLoop() {
        goalTask?.cancel()
        let client = self.client
        appModel?.goalResolver = { goalID, stepID, body in
            do {
                try await client.resolveGoalStep(goalID: goalID, stepID: stepID, body: body)
                return true
            } catch {
                ConduitLog.error("Goal decision failed: \(error.localizedDescription)")
                return false
            }
        }
        appModel?.goalCreator = { body in
            do { try await client.createGoal(body: body); return true } catch {
                ConduitLog.error("Goal create failed: \(error.localizedDescription)")
                return false
            }
        }
        goalTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, let appModel = self.appModel, let items = try? await client.goalInbox() {
                    await MainActor.run {
                        appModel.goalInbox = items
                        for item in items where item.isApproval {
                            appModel.actions.proposeGoalApproval(on: appModel, item: item)
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func startHealthLoop() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, let appModel = self.appModel else { continue }
                if appModel.isStreaming { continue }
                let ok = await self.probeHealthy()
                if !ok {
                    ConduitLog.error("Health check failed; restarting sidecar")
                    await MainActor.run {
                        self.stop()
                        self.startIfNeeded()
                    }
                    return
                } else if appModel.status == .error {
                    await MainActor.run {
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
