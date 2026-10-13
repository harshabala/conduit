import Foundation
import Darwin
import ConduitCore

enum RuntimeProcessTermination {
    static func waitUntilExit(_ process: Process) async {
        await Task.detached(priority: .utility) {
            process.waitUntilExit()
        }.value
    }
}

enum RuntimeLifecycleTransitionIntent: Equatable, Sendable {
    case restart
    case stop
    case quit
}

struct RuntimeLifecycleTransitionState: Equatable, Sendable {
    private var generation: UInt64 = 0
    private var activeToken: UInt64?
    private var activeIntent: RuntimeLifecycleTransitionIntent?

    mutating func begin(_ intent: RuntimeLifecycleTransitionIntent) -> UInt64 {
        generation &+= 1
        activeToken = generation
        activeIntent = intent
        return generation
    }

    func accepts(token: UInt64, taskCancelled: Bool) -> Bool {
        !taskCancelled && activeToken == token && activeIntent != nil
    }

    @discardableResult
    mutating func complete(token: UInt64) -> Bool {
        guard activeToken == token, activeIntent != nil else { return false }
        activeToken = nil
        activeIntent = nil
        return true
    }
}

@MainActor
final class RuntimeManager: ObservableObject {
    private static let maximumContextCharacters = 4_000
    typealias EngineFactory = @MainActor (
        String,
        SidecarHTTPClient,
        HermesRunCancellation?,
        CredentialsDTO,
        String?
    ) -> any ExecutionEngine

    private struct PendingPrompt {
        let prompt: String
        let contextPreamble: String?
        let contextDigest: String
        let userMessageID: UUID
        let assistantMessageID: UUID
        let streamAttempt: UInt64
    }

    private struct HermesCancellationOwner {
        var state: HermesCancellationOwnershipState
        let cancel: @Sendable () async -> CancellationResult
        let onCancellationRequested: () -> Void
        let onOutcome: (CancellationResult) -> Void
    }

    private weak var appModel: AppModel?
    private var client: SidecarHTTPClient
    private var process: Process?
    private var startupTask: Task<Void, Never>?
    private var terminationTask: Task<Void, Never>?
    private var terminationSequence: UInt64 = 0
    private var healthTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var cancellationTask: Task<Void, Never>?
    private var lifecycleGeneration: UInt64 = 0
    private var activePrompt: PendingPrompt?
    private var retryPrompt: PendingPrompt?
    private var activeHermesRunID: String?
    private var activeEngine: (any ExecutionEngine)?
    private var activeRunID: UUID?
    private var activeRunStartedAt: Date?
    private var activeCancellationResult: EngineRunCancellationResult?
    private var hermesCancellationOwners: [String: HermesCancellationOwner] = [:]
    private var lifecycleTransitionState = RuntimeLifecycleTransitionState()
    private var lifecycleTransitionTask: Task<Bool, Never>?
    private var streamAttempt: UInt64 = 0
    private var authToken: String = ""
    /// Expected process identity from spawn; health must echo matching nonce.
    private var sidecarNonce: String = ""
    private var ownedPort: Int = 8742
    private let engineFactory: EngineFactory

    /// Shared sidecar HTTP client (health, SSE chat, Super REST). Token/port set at start.
    var sidecarClient: SidecarHTTPClient { client }

    /// Identity of the engine that owns the currently active run.
    var activeEngineID: String? { activeEngine?.id }

    var hasActiveHermesCancellation: Bool {
        guard activeEngineID == IdentityID.hermes.rawValue,
              activeRunID != nil,
              let state = appModel?.engineRunState else { return false }
        return state == .cancelling || state == .failed
    }

    /// A nonterminal Hermes cancellation remains owned by the runtime until a
    /// later attempt can obtain confirmation. Advanced and Chat project this
    /// one retry affordance.
    var canRetryActiveHermesCancellation: Bool {
        cancellationTask == nil
            && hasActiveHermesCancellation
    }

    init(port: Int = 8742, engineFactory: EngineFactory? = nil) {
        ownedPort = port
        client = SidecarHTTPClient(port: port)
        self.engineFactory = engineFactory ?? { id, client, hermesCancellation, credentials, providerEngine in
            SidecarExecutionEngine(
                id: id,
                client: client,
                hermesCancellation: hermesCancellation,
                credentials: credentials,
                providerEngine: providerEngine
            )
        }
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
        guard lifecycleTransitionTask == nil else { return }
        guard RuntimeLifecyclePolicy.shouldStart(
            startupInFlight: startupTask != nil,
            processRunning: process?.isRunning == true,
            statusIsReady: appModel.status == .ready
        ) else { return }
        beginStartup()
    }

    func stop() {
        _ = beginLifecycleTransition(.stop)
    }

    @discardableResult
    func stopAndWait() async -> Bool {
        let transition = beginLifecycleTransition(.quit)
        return await transition.value
    }

    @discardableResult
    private func transitionToStopped() -> Task<Void, Never>? {
        let cancelledStream = invalidateLifecycle()
        appModel?.status = .paused
        appModel?.statusDetail = "Runtime stopped"
        return cancelledStream
    }

    func restart() {
        guard appModel?.continuityAllowsExecution == true else { return }
        _ = beginLifecycleTransition(.restart)
    }

    private func beginLifecycleTransition(
        _ intent: RuntimeLifecycleTransitionIntent
    ) -> Task<Bool, Never> {
        lifecycleTransitionTask?.cancel()
        let token = lifecycleTransitionState.begin(intent)
        let transition = Task { [weak self] in
            guard let self else { return false }
            return await self.performLifecycleTransition(intent, token: token)
        }
        lifecycleTransitionTask = transition
        return transition
    }

    private func performLifecycleTransition(
        _ intent: RuntimeLifecycleTransitionIntent,
        token: UInt64
    ) async -> Bool {
        guard acceptsLifecycleTransition(token) else { return false }
        let ownersIntent: HermesOwnedSidecarLifecycleIntent =
            intent == .restart ? .restart : .quit
        let providerStopped = await confirmActiveProviderRunStopped(
            transitionToken: token
        )
        guard acceptsLifecycleTransition(token) else { return false }
        guard providerStopped else {
            completeLifecycleTransition(token)
            return false
        }
        let ownersStopped = await confirmHermesOwnersStopped(
            for: ownersIntent,
            transitionToken: token
        )
        guard acceptsLifecycleTransition(token) else { return false }
        guard ownersStopped else {
            completeLifecycleTransition(token)
            return false
        }

        switch intent {
        case .restart:
            guard appModel != nil else {
                completeLifecycleTransition(token)
                return false
            }
            _ = self.invalidateLifecycle()
            guard acceptsLifecycleTransition(token) else { return false }
            self.beginStartup()
        case .stop, .quit:
            let cancelledStream = transitionToStopped()
            await cancelledStream?.value
            guard acceptsLifecycleTransition(token) else { return false }
            await awaitPriorTermination()
            guard acceptsLifecycleTransition(token) else { return false }
            confirmCancellationAfterRuntimeExit(
                status: .paused,
                detail: "Runtime stopped"
            )
        }

        completeLifecycleTransition(token)
        return true
    }

    private func confirmActiveProviderRunStopped(
        transitionToken: UInt64
    ) async -> Bool {
        guard acceptsLifecycleTransition(transitionToken) else { return false }
        guard activeHermesRunID == nil,
              activeEngine != nil,
              activeRunID != nil,
              activePrompt != nil else { return true }

        cancelStream()
        guard let cancellationTask else { return false }
        await cancellationTask.value

        guard acceptsLifecycleTransition(transitionToken) else { return false }
        return activeEngine == nil && activeRunID == nil && activePrompt == nil
    }

    private func acceptsLifecycleTransition(_ token: UInt64) -> Bool {
        lifecycleTransitionState.accepts(
            token: token,
            taskCancelled: Task.isCancelled
        )
    }

    private func completeLifecycleTransition(_ token: UInt64) {
        guard acceptsLifecycleTransition(token),
              lifecycleTransitionState.complete(token: token) else { return }
        lifecycleTransitionTask = nil
    }

    func registerHermesCancellationOwner(
        runID: String,
        generation: UInt64,
        cancel: @escaping @Sendable () async -> CancellationResult,
        onCancellationRequested: @escaping () -> Void,
        onOutcome: @escaping (CancellationResult) -> Void
    ) {
        guard !runID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        hermesCancellationOwners[runID] = HermesCancellationOwner(
            state: HermesCancellationOwnershipState(
                runID: runID,
                generation: generation,
                phase: .running
            ),
            cancel: cancel,
            onCancellationRequested: onCancellationRequested,
            onOutcome: onOutcome
        )
    }

    func unregisterHermesCancellationOwner(runID: String, generation: UInt64) {
        guard hermesCancellationOwners[runID]?.state.generation == generation else { return }
        hermesCancellationOwners.removeValue(forKey: runID)
    }

    func noteHermesExecutionTerminationFailure(
        runID: String,
        generation: UInt64
    ) {
        noteHermesExecutionCleanupResult(
            runID: runID,
            status: "termination_failed",
            confirmed: false,
            generation: generation
        )
    }

    func noteHermesExecutionCleanupUnconfirmed(
        runID: String,
        generation: UInt64
    ) {
        noteHermesExecutionCleanupResult(
            runID: runID,
            status: nil,
            confirmed: nil,
            generation: generation
        )
    }

    private func noteHermesExecutionCleanupResult(
        runID: String,
        status: String?,
        confirmed: Bool?,
        generation: UInt64
    ) {
        guard var owner = hermesCancellationOwners[runID] else { return }
        guard owner.state.applyExecutionCleanupResult(
            runID: runID,
            status: status,
            confirmed: confirmed,
            generation: generation,
            currentGeneration: owner.state.generation
        ) else { return }
        hermesCancellationOwners[runID] = owner
    }

    @discardableResult
    func recordHermesCancellationResult(
        _ result: CancellationResult,
        runID: String,
        generation: UInt64
    ) -> Bool {
        guard var owner = hermesCancellationOwners[runID] else { return false }
        guard owner.state.applyCancellationResult(
            runID: runID,
            status: result.sidecarStatus,
            confirmed: result.isConfirmed,
            generation: generation,
            currentGeneration: owner.state.generation
        ) else { return false }
        hermesCancellationOwners[runID] = owner
        return true
    }

    private func confirmHermesOwnersStopped(
        for intent: HermesOwnedSidecarLifecycleIntent,
        transitionToken: UInt64
    ) async -> Bool {
        guard acceptsLifecycleTransition(transitionToken) else { return false }
        let runIDs = Array(hermesCancellationOwners.keys)
        guard !runIDs.isEmpty else { return true }

        var requests: [(String, UInt64, @Sendable () async -> CancellationResult)] = []
        for runID in runIDs {
            guard var owner = hermesCancellationOwners[runID] else { continue }
            _ = owner.state.requestCancellation()
            hermesCancellationOwners[runID] = owner
            owner.onCancellationRequested()
            requests.append((runID, owner.state.generation, owner.cancel))
        }

        let outcomes = await withTaskGroup(
            of: (String, UInt64, CancellationResult).self,
            returning: [(String, UInt64, CancellationResult)].self
        ) { group in
            for (runID, generation, cancel) in requests {
                group.addTask {
                    (runID, generation, await cancel())
                }
            }
            var values: [(String, UInt64, CancellationResult)] = []
            for await value in group {
                values.append(value)
            }
            return values
        }
        guard acceptsLifecycleTransition(transitionToken) else { return false }

        var allConfirmed = true
        for (runID, generation, result) in outcomes {
            guard var owner = hermesCancellationOwners[runID] else {
                continue
            }
            guard owner.state.generation == generation else {
                allConfirmed = false
                continue
            }

            let accepted = owner.state.applyCancellationResult(
                runID: runID,
                status: result.sidecarStatus,
                confirmed: result.isConfirmed,
                generation: generation,
                currentGeneration: owner.state.generation
            )
            guard accepted else {
                allConfirmed = false
                continue
            }
            hermesCancellationOwners[runID] = owner
            owner.onOutcome(result)
            if result.isConfirmed {
                unregisterHermesCancellationOwner(
                    runID: runID,
                    generation: generation
                )
            } else {
                allConfirmed = false
            }
        }

        let remainingStates = hermesCancellationOwners.values.map(\.state)
        let policyDecision = HermesOwnedSidecarShutdownPolicy.decision(
            for: intent,
            owners: remainingStates
        )
        return allConfirmed && policyDecision == .proceed
    }

    private func beginStartup() {
        guard let appModel, appModel.continuityAllowsExecution else { return }
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        let port = appModel.runtimePort

        appModel.status = .starting
        appModel.statusDetail = "Starting sidecar…"
        appModel.setHermesReadiness(.unknown)

        // Mint credentials once per generation. Stale startup tasks cannot configure the client
        // after a newer generation because SidecarHTTPClient rejects older generations.
        authToken = UUID().uuidString + UUID().uuidString
        sidecarNonce = UUID().uuidString + UUID().uuidString
        appModel.runtimeAuthToken = authToken
        let token = authToken
        let nonce = sidecarNonce

        startupTask = Task { [weak self] in
            guard let self else { return }
            await self.performStartup(
                generation: generation,
                port: port,
                token: token,
                nonce: nonce
            )
        }
    }

    private func performStartup(
        generation: UInt64,
        port: Int,
        token: String,
        nonce: String
    ) async {
        var launchedProcess: Process?
        defer {
            if lifecycleGeneration == generation {
                startupTask = nil
            }
        }

        do {
            guard isCurrent(generation) else { return }

            // Keep the process lifecycle serialized: every owned process is represented by
            // the tracked termination task before a new generation can launch.
            let previousProcess = takeOwnedProcess()
            scheduleTermination(previousProcess)
            if terminationTask != nil {
                await awaitPriorTermination()
            }
            guard isCurrent(generation) else { return }
            confirmCancellationAfterRuntimeExit(
                status: .starting,
                detail: "Starting sidecar…"
            )

            await client.configure(port: port, authToken: token, generation: generation)
            guard isCurrent(generation) else { return }

            let process = try launchSidecar(port: port, token: token, nonce: nonce)
            launchedProcess = process
            guard isCurrent(generation) else {
                scheduleTermination(process)
                return
            }
            self.process = process

            try await waitUntilHealthy(timeout: 15, nonce: nonce)
            guard isCurrent(generation) else { return }

            appModel?.status = .ready
            appModel?.statusDetail = "Runtime ready"
            await refreshHermesReadiness(generation: generation)
            guard isCurrent(generation) else { return }

            startHealthLoop(for: generation)
            launchedProcess = nil // The generation now owns this process.
        } catch is CancellationError {
            cleanupLaunchedProcess(launchedProcess, generation: generation)
        } catch {
            ConduitLog.error("Sidecar start failed: \(error.localizedDescription)")
            cleanupLaunchedProcess(launchedProcess, generation: generation)
            guard isCurrent(generation), let appModel else { return }
            appModel.status = .error
            appModel.statusDetail = "Sidecar failed — see Settings"
            appModel.setHermesReadiness(
                .checkFailed(detail: "Runtime unavailable; start the sidecar to check Hermes.")
            )
        }
    }

    @discardableResult
    private func invalidateLifecycle() -> Task<Void, Never>? {
        lifecycleGeneration &+= 1
        startupTask?.cancel()
        startupTask = nil
        healthTask?.cancel()
        healthTask = nil
        let cancelledStream = streamTask
        cancelledStream?.cancel()
        streamTask = nil
        cancellationTask?.cancel()
        cancellationTask = nil

        if activePrompt != nil, let appModel {
            if appModel.engineRunState.isActive,
               appModel.engineRunState != .cancelling {
                try? appModel.consumeEngineEvent(.failed(.interrupted))
            }
            preservePromptForRetry(on: appModel)
        }

        activeEngine = nil
        activeRunID = nil
        activeRunStartedAt = nil
        activeCancellationResult = nil

        let ownedProcess = takeOwnedProcess()
        scheduleTermination(ownedProcess, after: cancelledStream)
        return cancelledStream
    }

    func cancelStream() {
        guard appModel != nil else { return }
        guard let engine = activeEngine,
              let runID = activeRunID,
              let streamAttempt = activePrompt?.streamAttempt else {
            streamTask?.cancel()
            return
        }

        requestChatCancellation(runID: runID, streamAttempt: streamAttempt)
        guard cancellationTask == nil else { return }

        let streamGeneration = lifecycleGeneration
        cancellationTask = Task { [weak self] in
            guard let self else { return }
            let result = await engine.cancel(runID: runID)
            guard self.lifecycleGeneration == streamGeneration,
                  self.activePrompt?.streamAttempt == streamAttempt,
                  self.activeRunID == runID else { return }
            self.cancellationTask = nil
            self.applyEngineCancellationResult(
                result,
                runID: runID,
                streamGeneration: streamGeneration,
                streamAttempt: streamAttempt
            )
        }
    }

    private func requestChatCancellation(runID: UUID, streamAttempt: UInt64) {
        guard activeRunID == runID,
              activePrompt?.streamAttempt == streamAttempt else { return }
        if var owner = hermesCancellationOwners[runID.uuidString] {
            _ = owner.state.requestCancellation()
            hermesCancellationOwners[runID.uuidString] = owner
        }
        guard let appModel,
              appModel.engineRunState != .cancelling else { return }
        do {
            try appModel.consumeEngineEvent(.cancelling)
        } catch {
            ConduitLog.error("Rejected cancellation transition: \(error)")
            appModel.actionFeedback = "Couldn’t enter the stopping state. Restart the runtime and retry."
        }
    }

    @discardableResult
    func sendAdvancedPrompt(prompt: String, computerUse: Bool) -> Bool {
        guard let appModel, !appModel.isStreaming, activePrompt == nil else { return false }

        return sendCurrentDraft(
            originTab: .superApp,
            promptOverride: prompt,
            identityOverride: .hermes,
            computerUseOverride: computerUse
        )
    }

    @discardableResult
    func sendCurrentDraft(
        originTab: RailTab = .chat,
        promptOverride: String? = nil,
        identityOverride: IdentityID? = nil,
        computerUseOverride: Bool? = nil
    ) -> Bool {
        guard let appModel else { return false }

        // Stop while streaming
        if appModel.isStreaming {
            cancelStream()
            return false
        }
        guard appModel.continuityAllowsExecution else { return false }
        guard activePrompt == nil else { return false }

        let text = (promptOverride ?? appModel.draft)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }

        let identity = identityOverride ?? appModel.effectiveIdentity
        let usingHermes = identity == .hermes
        if usingHermes, !hermesCancellationOwners.isEmpty {
            appModel.actionFeedback = "Previous agent cleanup is not confirmed. Restart the runtime before retrying."
            return false
        }
        let canUseEngine = usingHermes
            ? appModel.hermesReadiness.isUsable
            : appModel.identityConfigured(identity)
        if !canUseEngine {
            // Config gap is UX, not runtime failure — keep StatusDot out of Error (Chat empty state also nudges Settings).
            appModel.actionFeedback = "Configure \(identity.displayName) in Settings"
            appModel.selectedTab = .settings
            return false
        }

        // Computer-use requires pending R3 approval (shared preflight)
        let wantCU = usingHermes && (computerUseOverride ?? appModel.hermesComputerUse)
        if !appModel.requireComputerUseApprovalIfNeeded(
            wantCU: wantCU,
            promptPreview: text,
            originTab: originTab
        ) {
            // Action UX channel (U6) — do not write runtime statusDetail for CU gate
            appModel.actionFeedback = "Approve computer use in Actions, then send again"
            return false
        }

        let pendingRetry = retryPrompt
        let hasRetryUserMessage = pendingRetry.map {
            let retry = $0
            return appModel.messages.contains(where: { message in message.id == retry.userMessageID })
        } ?? false
        let shouldAppendUser = RuntimeChatRetryPolicy.shouldAppendUserMessage(
            submittedPrompt: text,
            retryPrompt: pendingRetry?.prompt,
            hasRetryUserMessage: hasRetryUserMessage
        )

        let userMessageID: UUID
        let assistantID: UUID
        if shouldAppendUser {
            userMessageID = appModel.appendUserMessage(text)
            assistantID = appModel.beginAssistantMessage()
        } else if let pendingRetry,
                  let userMessage = appModel.messages.first(where: { $0.id == pendingRetry.userMessageID }),
                  appModel.messages.contains(where: { $0.id == pendingRetry.assistantMessageID }) {
            userMessageID = userMessage.id
            assistantID = pendingRetry.assistantMessageID
            appModel.setAssistantContent(id: assistantID, text: "")
        } else {
            userMessageID = appModel.appendUserMessage(text)
            assistantID = appModel.beginAssistantMessage()
        }
        let retryingPrompt = shouldAppendUser ? nil : pendingRetry
        let contextPreamble = retryingPrompt?.contextPreamble
            ?? Self.boundedContext(
                appModel.workContextPreamble(focus: appModel.lastFocusContext)
            )
        let contextDigest = retryingPrompt?.contextDigest
            ?? EngineContextDigest.make(from: contextPreamble)
        let approvalDigest = wantCU ? appModel.computerUseApprovedPromptHash : nil

        retryPrompt = nil
        if promptOverride == nil {
            appModel.draft = ""
        }
        streamAttempt &+= 1
        let streamAttempt = streamAttempt
        let runID = UUID()
        let hermesRunID = usingHermes ? runID.uuidString : nil
        activePrompt = PendingPrompt(
            prompt: text,
            contextPreamble: contextPreamble,
            contextDigest: contextDigest,
            userMessageID: userMessageID,
            assistantMessageID: assistantID,
            streamAttempt: streamAttempt
        )
        appModel.resetEngineRunState()
        appModel.clearInterruptedEngineRequest()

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

        if let preamble = contextPreamble {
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

        let identityId = identity.rawValue
        let omitKeys = usingHermes
        let credentials = CredentialsDTO(
            openaiApiKey: omitKeys || appModel.openaiAPIKey.isEmpty ? nil : appModel.openaiAPIKey,
            openaiBaseUrl: omitKeys ? nil : appModel.openaiBaseURL,
            openaiModel: omitKeys ? nil : appModel.openaiModel,
            geminiApiKey: omitKeys || appModel.geminiAPIKey.isEmpty ? nil : appModel.geminiAPIKey,
            geminiModel: omitKeys ? nil : appModel.geminiModel
        )
        let request = EngineRequest(
            objectiveID: appModel.activeObjectiveID,
            runID: runID,
            sessionID: appModel.sessionID,
            identityID: identityId,
            conversationTurns: history,
            contextDigest: contextDigest,
            requestedCapabilities: useCU ? [.computerUse] : [],
            approvalDigest: approvalDigest,
            providerConfigurationReference: identityId
        )

        let streamGeneration = lifecycleGeneration
        let client = self.client
        let cancellation = HermesRunCancellation {
            if usingHermes {
                return try await client.cancelHermesRun(runID: runID.uuidString)
            }
            return try await client.cancelProviderRun(runID: runID.uuidString)
        }
        activeHermesRunID = hermesRunID
        let engine = engineFactory(
            usingHermes ? "hermes" : identityId,
            client,
            cancellation,
            credentials,
            usingHermes ? "hermes" : nil
        )
        activeEngine = engine
        activeRunID = runID
        activeRunStartedAt = Date()
        activeCancellationResult = nil
        persistRunRecord(status: .preparing)
        if let hermesRunID {
            registerHermesCancellationOwner(
                runID: hermesRunID,
                generation: streamAttempt,
                cancel: {
                    await engine.cancel(runID: runID)
                },
                onCancellationRequested: { [weak self] in
                    self?.requestChatCancellation(
                        runID: runID,
                        streamAttempt: streamAttempt
                    )
                },
                onOutcome: { [weak self] result in
                    self?.applyEngineCancellationResult(
                        result,
                        runID: runID,
                        streamGeneration: streamGeneration,
                        streamAttempt: streamAttempt,
                        ownershipAlreadyRecorded: true
                    )
                }
            )
        }
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            for await event in engine.start(request) {
                guard self.isCurrent(streamGeneration),
                      self.activePrompt?.streamAttempt == streamAttempt else { return }
                self.handle(event: event, assistantID: assistantID)
            }
            guard self.isCurrent(streamGeneration) else { return }
            self.streamTask = nil
        }
        return true
    }

    private func applyEngineCancellationResult(
        _ result: CancellationResult,
        runID: UUID,
        streamGeneration: UInt64,
        streamAttempt: UInt64,
        ownershipAlreadyRecorded: Bool = false
    ) {
        guard lifecycleGeneration == streamGeneration,
              activePrompt?.streamAttempt == streamAttempt,
              activeRunID == runID,
              let appModel else { return }

        if !ownershipAlreadyRecorded, activeHermesRunID != nil {
            recordHermesCancellationResult(
                result,
                runID: runID.uuidString,
                generation: streamAttempt
            )
        }

        if let event = SidecarExecutionEngine.cancelledEvent(for: result) {
            activeCancellationResult = Self.persistedCancellationResult(from: result)
            persistRunRecord(
                status: .cancelled,
                cancellationResult: activeCancellationResult,
                endedAt: Date()
            )
            if appModel.engineRunState == .failed, activeHermesRunID != nil {
                clearHermesCancellation(runID: activeHermesRunID)
                activePrompt = nil
                activeEngine = nil
                activeRunID = nil
                activeRunStartedAt = nil
                activeCancellationResult = nil
                appModel.actionFeedback = result.message ?? "Agent stopped"
                return
            }
            handle(event: event, assistantID: activePrompt?.assistantMessageID ?? UUID())
            appModel.actionFeedback = result.message ?? "Agent stopped"
            return
        }

        let message = result.message ?? "Agent stop is not confirmed."
        if result.retryable {
            activeCancellationResult = Self.persistedCancellationResult(from: result)
            persistRunRecord(
                status: .cancelling,
                cancellationResult: activeCancellationResult
            )
            appModel.statusDetail = "\(message) Press Stop again to retry."
            appModel.actionFeedback = appModel.statusDetail
        } else {
            activeCancellationResult = Self.persistedCancellationResult(from: result)
            persistRunRecord(
                status: .failed,
                cancellationResult: activeCancellationResult,
                endedAt: Date(),
                failureMessage: message
            )
            handle(
                event: .failed(.interrupted),
                assistantID: activePrompt?.assistantMessageID ?? UUID()
            )
            appModel.actionFeedback = message
        }
    }

    private func clearHermesCancellation(runID: String?) {
        guard activeHermesRunID == runID else { return }
        if let runID {
            hermesCancellationOwners.removeValue(forKey: runID)
        }
        activeHermesRunID = nil
    }

    private func handle(event: EngineEvent, assistantID: UUID) {
        guard let appModel else { return }
        do {
            try appModel.consumeEngineEvent(event)
        } catch {
            ConduitLog.error("Rejected engine transition: \(error)")
            appModel.actionFeedback = "The engine sent an invalid run-state transition."
            return
        }

        switch event {
        case .preparing:
            persistRunRecord(status: .preparing)
        case .thinking:
            persistRunRecord(status: .thinking)
        case .approvalRequired:
            persistRunRecord(status: .awaitingApproval)
        case .cancelling:
            persistRunRecord(status: .cancelling)
        case .completed:
            persistRunRecord(status: .completed, endedAt: Date())
        case .cancelled(let result):
            activeCancellationResult = Self.persistedCancellationResult(from: result)
            persistRunRecord(
                status: .cancelled,
                cancellationResult: activeCancellationResult,
                endedAt: Date()
            )
        case .failed(let failure):
            persistRunRecord(status: .failed, endedAt: Date(), failureMessage: failure.message)
        case .actionProgress, .contentDelta, .contentCompleted:
            break
        }

        switch event {
        case .contentDelta(let text):
            appModel.appendAssistantDelta(id: assistantID, text: text)
        case .contentCompleted(let text):
            if !text.isEmpty {
                appModel.setAssistantContent(id: assistantID, text: text)
            }
        case .completed:
            activePrompt = nil
            retryPrompt = nil
            appModel.clearInterruptedEngineRequest()
            clearHermesCancellation(runID: activeHermesRunID)
            activeEngine = nil
            activeRunID = nil
            activeRunStartedAt = nil
            activeCancellationResult = nil
            cancellationTask = nil
        case .failed(let failure):
            if let idx = appModel.messages.firstIndex(where: { $0.id == assistantID }),
               appModel.messages[idx].content.isEmpty {
                appModel.messages[idx].content = "Error: \(failure.message)"
            }
            let needsHermesCleanup = activeHermesRunID != nil
                && activeRunID != nil
                && activeEngine != nil
            preservePromptForRetry(
                on: appModel,
                clearActivePrompt: !needsHermesCleanup
            )
            cancellationTask = nil
            if let runID = activeRunID,
               let engine = activeEngine,
               let hermesRunID = activeHermesRunID {
                confirmFailedHermesCleanup(
                    engine: engine,
                    runID: runID,
                    hermesRunID: hermesRunID
                )
            } else {
                activeEngine = nil
                activeRunID = nil
                activeRunStartedAt = nil
                activeCancellationResult = nil
            }
        case .cancelled:
            preservePromptForRetry(on: appModel)
            clearHermesCancellation(runID: activeHermesRunID)
            activeEngine = nil
            activeRunID = nil
            activeRunStartedAt = nil
            activeCancellationResult = nil
            cancellationTask = nil
        case .preparing, .thinking, .approvalRequired, .actionProgress, .cancelling:
            break
        }
    }

    private func persistRunRecord(
        status: EngineRunRecordStatus,
        cancellationResult: EngineRunCancellationResult? = nil,
        endedAt: Date? = nil,
        failureMessage: String? = nil
    ) {
        guard let appModel,
              let runID = activeRunID,
              let startedAt = activeRunStartedAt else { return }
        appModel.persistEngineRun(
            EngineRun(
                id: runID,
                objectiveID: appModel.activeObjectiveID,
                runID: runID,
                engineID: activeEngine?.id ?? appModel.effectiveIdentity.rawValue,
                status: status,
                startedAt: startedAt,
                endedAt: endedAt,
                contextDigest: activePrompt?.contextDigest ?? "",
                failureMessage: failureMessage,
                cancellationResult: cancellationResult ?? activeCancellationResult
            )
        )
    }

    private static func persistedCancellationResult(
        from result: CancellationResult
    ) -> EngineRunCancellationResult {
        let status: EngineCancellationStatus
        switch result.status {
        case .confirmedStopped:
            status = .confirmedStopped
        case .alreadyExited:
            status = .alreadyExited
        case .pending:
            status = .pending
        case .terminationFailed:
            status = .terminationFailed
        case .notFound:
            status = .notFound
        }
        return EngineRunCancellationResult(
            status: status,
            confirmed: result.isConfirmed,
            retryable: result.retryable,
            message: result.message ?? ""
        )
    }

    private func confirmFailedHermesCleanup(
        engine: any ExecutionEngine,
        runID: UUID,
        hermesRunID: String
    ) {
        let generation = lifecycleGeneration
        let attempt = streamAttempt
        cancellationTask = Task { [weak self] in
            guard let self else { return }
            let result = await engine.cancel(runID: runID)
            guard self.lifecycleGeneration == generation,
                  self.activeRunID == runID else { return }
            _ = self.recordHermesCancellationResult(
                result,
                runID: hermesRunID,
                generation: attempt
            )
            self.activeCancellationResult = Self.persistedCancellationResult(from: result)
            self.persistRunRecord(
                status: result.isConfirmed ? .cancelled : .failed,
                cancellationResult: self.activeCancellationResult,
                endedAt: result.isConfirmed ? Date() : nil
            )
            self.cancellationTask = nil
            if result.isConfirmed {
                self.clearHermesCancellation(runID: hermesRunID)
                self.activePrompt = nil
                self.activeEngine = nil
                self.activeRunID = nil
                self.activeRunStartedAt = nil
                self.activeCancellationResult = nil
                self.appModel?.actionFeedback = result.message ?? "Agent stopped"
            } else {
                self.appModel?.actionFeedback = result.message
                    ?? "Agent cleanup is not confirmed; restart the runtime before retrying."
            }
        }
    }

    private func preservePromptForRetry(
        on appModel: AppModel,
        clearActivePrompt: Bool = true
    ) {
        guard let pending = activePrompt else { return }
        retryPrompt = pending
        appModel.draft = pending.prompt
        appModel.preserveInterruptedEngineRequest(
            prompt: pending.prompt,
            contextDigest: pending.contextDigest
        )
        if clearActivePrompt {
            activePrompt = nil
        }
    }

    static func boundedContext(_ context: String?) -> String? {
        guard let context else { return nil }
        return String(context.prefix(maximumContextCharacters))
    }

    private func confirmCancellationAfterRuntimeExit(
        status: AppStatus,
        detail: String
    ) {
        guard let appModel else { return }
        if appModel.engineRunState == .cancelling {
            // Hermes has a sidecar/process acknowledgement. Generic providers
            // only had their local HTTP transport cancelled, so their remote
            // execution remains unconfirmed even after Conduit shuts down.
            let event: EngineEvent = activeHermesRunID != nil
                ? .cancelled(.confirmedStopped)
                : .failed(.interrupted)
            try? appModel.consumeEngineEvent(event)
        }
        appModel.status = status
        appModel.statusDetail = detail
    }

    private func launchSidecar(port: Int, token: String, nonce: String) throws -> Process {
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
        ConduitLog.info("Launched sidecar pid=\(process.processIdentifier) port=\(port)")
        return process
    }

    private func probeHealthy(nonce: String) async -> Bool {
        do {
            let health = try await client.health()
            guard health.status == "ok" else { return false }
            // Anti-hijack: when we minted a nonce, health must echo the same value
            if !nonce.isEmpty {
                guard health.nonce == nonce else {
                    ConduitLog.error("Health nonce mismatch — foreign process on port?")
                    return false
                }
            }
            return true
        } catch {
            return false
        }
    }

    private func waitUntilHealthy(timeout: TimeInterval, nonce: String) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try Task.checkCancellation()
            if await probeHealthy(nonce: nonce) { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw RuntimeClientError.unhealthy
    }

    private func refreshHermesReadiness(generation: UInt64) async {
        guard isCurrent(generation) else { return }
        do {
            let status = try await client.superStatus()
            guard isCurrent(generation), let appModel else { return }
            appModel.setHermesReadiness(
                HermesReadiness.fromStatus(
                    installed: status.hermes?.installed,
                    version: status.hermes?.version,
                    detail: status.hermes?.detail
                )
            )
            if !appModel.hermesReadiness.isUsable && appModel.effectiveIdentity == .hermes {
                appModel.statusDetail = "Runtime ready — \(appModel.hermesReadiness.detail)"
            }
        } catch {
            guard isCurrent(generation), let appModel else { return }
            appModel.setHermesReadiness(
                .checkFailed(detail: "Couldn’t verify Hermes availability. Open Advanced or Settings to retry.")
            )
            if appModel.effectiveIdentity == .hermes {
                appModel.statusDetail = "Runtime ready — Hermes availability could not be verified"
            }
        }
    }

    private func startHealthLoop(for generation: UInt64) {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                } catch {
                    return
                }
                guard let self,
                      self.isCurrent(generation),
                      let appModel = self.appModel else { return }
                if appModel.isStreaming { continue }
                let ok = await self.probeHealthy(nonce: self.sidecarNonce)
                guard self.isCurrent(generation) else { return }
                if !ok {
                    ConduitLog.error("Health check failed; restarting sidecar")
                    self.restart()
                    return
                }
            }
        }
    }

    private func isCurrent(_ generation: UInt64) -> Bool {
        RuntimeLifecyclePolicy.acceptsCallback(
            generation: generation,
            currentGeneration: lifecycleGeneration,
            taskCancelled: Task.isCancelled
        )
    }

    private func takeOwnedProcess() -> Process? {
        let ownedProcess = process
        process = nil
        return ownedProcess
    }

    private func scheduleTermination(
        _ process: Process?,
        after prerequisite: Task<Void, Never>? = nil
    ) {
        guard let process, process.isRunning else { return }

        terminationSequence &+= 1
        let previousTermination = terminationTask
        let task = Task { [process] in
            await previousTermination?.value
            await prerequisite?.value
            guard process.isRunning else { return }

            process.terminate()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if process.isRunning {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
            }
            await RuntimeProcessTermination.waitUntilExit(process)
        }
        terminationTask = task
    }

    private func awaitPriorTermination() async {
        while let task = terminationTask {
            let sequence = terminationSequence
            await task.value
            guard terminationSequence == sequence else { continue }
            terminationTask = nil
        }
    }

    private func cleanupLaunchedProcess(_ process: Process?, generation: UInt64) {
        guard let process,
              isCurrent(generation),
              self.process === process else { return }
        self.process = nil
        scheduleTermination(process)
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
