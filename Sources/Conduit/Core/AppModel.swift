import Foundation
import ConduitCore
import SwiftUI

enum AppStatus: String, Equatable {
    case ready = "Ready"
    case working = "Working"
    case error = "Error"
    case paused = "Paused"
    case starting = "Starting"
}

enum ContinuityBootstrapState: Equatable {
    case loading
    case ready
    case failed(String)
}

enum RailTab: String, CaseIterable, Identifiable {
    case work
    case chat
    case actions
    case settings
    case superApp = "super"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .work: return "Work"
        case .chat: return "Chat"
        case .actions: return "Actions"
        case .settings: return "Settings"
        case .superApp: return "Advanced"
        }
    }

    /// Primary daily nav (equal-weight segment).
    static let primaryTabs: [RailTab] = [.work, .chat, .actions]

    var systemImage: String {
        switch self {
        case .work: return "target"
        case .chat: return "text.bubble"
        case .actions: return "bolt.shield"
        case .settings: return "gearshape"
        case .superApp: return "sparkles"
        }
    }
}

enum OnboardingStep: Int, CaseIterable {
    case welcome = 0
    case connect = 1
    case ready = 2
}

struct ChatMessage: Identifiable, Equatable {
    let id: UUID
    let role: Role
    var content: String
    let createdAt: Date
    var objectiveID: String?

    enum Role: String {
        case user
        case assistant
        case system
    }

    init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        createdAt: Date = Date(),
        objectiveID: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.objectiveID = objectiveID
    }
}

enum IdentityID: String, CaseIterable, Identifiable, Codable {
    case workFast = "work_fast"
    case deepWork = "deep_work"
    case hermes = "hermes"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .workFast: return "Work Fast"
        case .deepWork: return "Deep Work"
        case .hermes: return "Full agent"
        }
    }

    var providerLabel: String {
        switch self {
        case .workFast: return "OpenAI-compatible"
        case .deepWork: return "Gemini"
        case .hermes: return "Local agent harness"
        }
    }

    var defaultModel: String {
        switch self {
        case .workFast: return "gpt-4o-mini"
        case .deepWork: return "gemini-2.0-flash"
        case .hermes: return "hermes-default"
        }
    }

    var shortBlurb: String {
        switch self {
        case .workFast: return "Quick answers. OpenAI, OpenRouter, or Grok."
        case .deepWork: return "Longer reasoning with Google Gemini."
        case .hermes: return "Full agent harness with tools and optional computer use."
        }
    }
}

/// SwiftUI façade: `@Published` state + thin forwarders into deep services.
final class AppModel: ObservableObject {
    // MARK: - Services

    let workGraph: WorkGraphService
    let actions: ActionPipeline
    let continuityService: ContinuityService?
    private let credentialsSaver: (AppModel) throws -> Void
    private var engineRunStateMachine = EngineRunStateMachine()

    // MARK: - Published state

    /// Runtime lifecycle/stream and continuity recovery status.
    @Published var status: AppStatus = .starting
    @Published var statusDetail: String = "Starting runtime…"
    /// Ephemeral UX for actions / work (does not drive StatusDot).
    @Published var actionFeedback: String? = nil
    /// Ephemeral UX for settings save (does not drive StatusDot).
    @Published var settingsFlash: String? = nil
    /// Typed credential load failure retained for settings diagnostics.
    @Published private(set) var credentialsLoadError: CredentialsStoreError? = nil
    /// Typed local-state load failure retained for settings diagnostics.
    @Published private(set) var localStateLoadError: WorkGraphLoadError? = nil
    /// Prevents shutdown or mutation persistence from replacing recoverable local files after a partial load.
    private(set) var localStatePersistenceBlocked = false
    /// Typed action-audit load failure retained so a damaged file is not replaced at shutdown.
    @Published private(set) var actionLoadError: ActionStoreError? = nil
    /// Prevents shutdown or mutation persistence from replacing a recoverable action audit.
    private(set) var actionLogPersistenceBlocked = false
    @Published private(set) var continuityBootstrapState: ContinuityBootstrapState = .loading
    private var continuityBootstrapStarted = false
    @Published var selectedTab: RailTab = .work
    @Published var messages: [ChatMessage] = []
    @Published var draft: String = ""
    @Published private(set) var engineRunState: EngineRunState = .idle
    @Published private(set) var interruptedEngineRequest: InterruptedEngineRequest?
    @Published var selectedIdentity: IdentityID = .workFast
    @Published var sessionID: String
    @Published var runtimePort: Int = 8742
    /// Shared with SidecarHTTPClient; never log.
    var runtimeAuthToken: String = ""

    @Published var openaiAPIKey: String = ""
    @Published var openaiBaseURL: String = "https://api.openai.com/v1"
    @Published var openaiModel: String = IdentityID.workFast.defaultModel
    @Published var geminiAPIKey: String = ""
    @Published var geminiModel: String = IdentityID.deepWork.defaultModel

    @Published var hasCompletedOnboarding: Bool = false
    @Published var onboardingStep: OnboardingStep = .welcome
    /// Route Chat through Hermes harness (forked agent).
    @Published var useHermesEngine: Bool = false
    @Published var hermesComputerUse: Bool = false
    /// Sidecar health does not imply the local Hermes executable is installed.
    @Published private(set) var hermesReadiness: HermesReadiness = .unknown
    /// One-shot: user approved computer-use for the next Hermes send.
    @Published var computerUseApprovedForNextRun: Bool = false
    /// Action id that granted the current one-shot (reject only clears when matching).
    @Published var computerUseApprovedActionID: String? = nil
    /// Stable hash of the prompt preview approved for the one-shot (bind integrity).
    @Published var computerUseApprovedPromptHash: String? = nil

    // M2 work graph
    @Published var objectives: [Objective] = []
    @Published var activeObjectiveID: String?
    @Published var sessions: [WorkSessionRecord] = []
    @Published var newObjectiveTitle: String = ""
    @Published var newObjectiveOutcome: String = ""
    @Published var draftPlanStep: String = ""
    @Published var sensingPaused: Bool = false
    /// Latest focus snapshot for chat grounding (updated by FocusSensor).
    @Published var lastFocusContext: FocusedAppContext = .empty
    /// External target captured before the rail activates Conduit. Ephemeral;
    /// used only to bind insert-text actions to the intended app process.
    @Published var capturedActionTarget: FocusedAppTarget?

    var actionFocusContext: FocusedAppContext {
        capturedActionTarget?.context ?? lastFocusContext
    }

    // M3 actions
    @Published var actionLog: [ConduitAction] = []
    @Published var actionDraftText: String = ""
    @Published var actionDraftURL: String = "https://"
    @Published var actionDraftPath: String = "~/Desktop"
    @Published var actionDraftEmail: String = ""
    @Published var actionDraftSubject: String = ""
    @Published var isExecutingAction: Bool = false
    @Published var actionAccessibilityRecoveryAvailable = false

    /// Identities shown during first-run onboarding (no Hermes shortcut).
    static let onboardingIdentities: [IdentityID] = [.workFast, .deepWork]

    private let credentialsDefaults: UserDefaults
    private let credentialsKeychain: KeychainStoreProtocol

    var effectiveIdentity: IdentityID {
        useHermesEngine ? .hermes : selectedIdentity
    }

    var isStreaming: Bool {
        engineRunState.isActive
    }

    var canChat: Bool {
        guard continuityAllowsExecution else { return false }
        let id = effectiveIdentity
        if id == .hermes {
            return hermesReadiness.isUsable
        }
        return identityConfigured(id)
    }

    var chatAvailabilityMessage: String {
        switch continuityBootstrapState {
        case .loading:
            return "Loading local continuity history…"
        case .failed(let reason):
            return "Continuity history needs recovery: \(reason)"
        case .ready:
            break
        }
        if effectiveIdentity == .hermes {
            return hermesReadiness.detail
        }
        return "Add a key in Settings for \(effectiveIdentity.displayName), then send a message."
    }

    init(
        credentialsSaver: ((AppModel) throws -> Void)? = nil,
        workGraph: WorkGraphService? = nil,
        credentialsDefaults: UserDefaults = .standard,
        credentialsKeychain: KeychainStoreProtocol = KeychainStore.shared,
        actionPipeline: ActionPipeline? = nil,
        continuityService: ContinuityService? = nil,
        continuityInitializationError: String? = nil
    ) {
        self.credentialsDefaults = credentialsDefaults
        self.credentialsKeychain = credentialsKeychain
        self.continuityService = continuityService
        self.actions = actionPipeline ?? ActionPipeline(continuityService: continuityService)
        self.credentialsSaver = credentialsSaver ?? { model in
            try CredentialsStore.save(
                from: model,
                defaults: credentialsDefaults,
                keychain: credentialsKeychain
            )
        }
        self.workGraph = workGraph ?? WorkGraphService(continuityService: continuityService)
        sessionID = CredentialsStore.ensureSessionID(defaults: credentialsDefaults)
        if let continuityInitializationError {
            failContinuityBootstrap(continuityInitializationError)
        } else if continuityService != nil {
            localStatePersistenceBlocked = true
            actionLogPersistenceBlocked = true
            statusDetail = "Loading local continuity history…"
        } else {
            // Intentional legacy-only injection has no live bootstrap to await.
            continuityBootstrapState = .ready
        }
    }

    var continuityAllowsExecution: Bool {
        continuityBootstrapState == .ready
            && !localStatePersistenceBlocked
            && !actionLogPersistenceBlocked
    }

    private func failContinuityBootstrap(_ message: String) {
        localStatePersistenceBlocked = true
        actionLogPersistenceBlocked = true
        continuityBootstrapState = .failed(message)
        status = .error
        statusDetail = "Continuity history needs recovery: \(message)"
        settingsFlash = "Couldn’t load local continuity history"
        actionFeedback = statusDetail
    }

    var hasAnyIdentity: Bool {
        identityConfigured(.workFast) || identityConfigured(.deepWork)
    }

    var conversationMessages: [ChatMessage] {
        messages.filter { $0.role != .system }
    }

    var activeObjective: Objective? {
        guard let id = activeObjectiveID else { return nil }
        return objectives.first(where: { $0.id == id })
    }

    var activeSession: WorkSessionRecord? {
        sessions.first(where: { $0.id == sessionID })
    }

    var pendingApprovals: [ConduitAction] {
        actionLog.filter { $0.status == .awaitingApproval }
    }

    // MARK: - Load / persist

    func loadPersisted() {
        // Never use JSON as a fallback for a live store or a failed live init.
        guard continuityService == nil, continuityBootstrapState == .ready else { return }
        credentialsLoadError = CredentialsStore.loadInto(
            self,
            defaults: credentialsDefaults,
            keychain: credentialsKeychain
        )
        if credentialsLoadError != nil {
            settingsFlash = "Couldn’t load keys from Keychain"
        }
        let graph = workGraph.load()
        localStateLoadError = graph.loadError
        localStatePersistenceBlocked = graph.loadError != nil
        let failedCollections = Set(graph.loadError?.failures.map(\.collection) ?? [])
        if !failedCollections.contains(.objectives) {
            objectives = graph.objectives
            activeObjectiveID = graph.activeID
        }
        if !failedCollections.contains(.sessions) {
            sessions = graph.sessions
        }
        if graph.loadError != nil {
            settingsFlash = "Couldn’t load local work state"
        }
        switch actions.load() {
        case let .success(loadedActions):
            actionLog = loadedActions
            actionLoadError = nil
            actionLogPersistenceBlocked = false
        case let .failure(error):
            // Keep any in-memory rows and the on-disk audit intact for recovery.
            actionLoadError = error
            actionLogPersistenceBlocked = true
            actionFeedback = "Couldn’t load action history: \(error.localizedDescription)"
        }

        // Ensure chat session is linked if objective active
        if let objID = activeObjectiveID, !failedCollections.contains(.sessions) {
            workGraph.linkSessionToObjective(on: self, objectiveID: objID)
        }
        continuityBootstrapState = .ready
    }

    /// Live startup path. The legacy synchronous loader remains available to
    /// compatibility tests and recovery tools, but the app uses SQLite after
    /// the one-time import completes.
    func loadPersistedContinuity() async {
        if case .failed = continuityBootstrapState { return }
        guard let continuityService else {
            loadPersisted()
            return
        }
        // A second caller must not publish ready while another bootstrap is pending.
        guard !continuityBootstrapStarted else { return }
        continuityBootstrapStarted = true
        credentialsLoadError = CredentialsStore.loadInto(
            self,
            defaults: credentialsDefaults,
            keychain: credentialsKeychain
        )
        if credentialsLoadError != nil {
            settingsFlash = "Couldn’t load keys from Keychain"
        }

        do {
            let loaded = try await continuityService.bootstrap()
            objectives = loaded.objectives
            sessions = loaded.sessions
            actionLog = loaded.actions
            actionLoadError = nil
            actionLogPersistenceBlocked = false
            localStateLoadError = nil
            localStatePersistenceBlocked = false

            let persistedActiveID = credentialsDefaults.string(forKey: workGraph.activeObjectiveKey)
            if let persistedActiveID,
               let objective = objectives.first(where: { $0.id == persistedActiveID }),
               objective.status != .completed,
               objective.status != .abandoned {
                activeObjectiveID = persistedActiveID
            } else {
                activeObjectiveID = objectives.first {
                    $0.status != .completed && $0.status != .abandoned
                }?.id
                if let activeObjectiveID {
                    credentialsDefaults.set(activeObjectiveID, forKey: workGraph.activeObjectiveKey)
                } else {
                    credentialsDefaults.removeObject(forKey: workGraph.activeObjectiveKey)
                }
            }

            if let activeObjectiveID {
                workGraph.linkSessionToObjective(on: self, objectiveID: activeObjectiveID, persist: false)
            }
            continuityBootstrapState = .ready
            status = .starting
            statusDetail = "Starting runtime…"
        } catch {
            failContinuityBootstrap(error.localizedDescription)
        }
    }

    @discardableResult
    func persistObjectivesAndSessions() -> Bool {
        workGraph.persist(on: self)
    }

    func surfaceLocalStatePersistenceFailure(_ error: ObjectiveStoreError) {
        localStateLoadError = WorkGraphLoadError(failures: [error])
        actionFeedback = "Couldn’t save local work state: \(error.localizedDescription)"
    }

    func clearLocalStatePersistenceError() {
        localStateLoadError = nil
    }

    func surfaceContinuityPersistenceFailure(_ error: Error) {
        localStatePersistenceBlocked = true
        actionLogPersistenceBlocked = true
        continuityBootstrapState = .failed(error.localizedDescription)
        actionFeedback = "Couldn’t save local continuity history: \(error.localizedDescription)"
    }

    func flushContinuityWrites() async {
        await continuityService?.flush()
    }

    func persistEngineRun(_ run: EngineRun) {
        guard continuityAllowsExecution, let continuityService else { return }
        continuityService.enqueueEngineRun(run) { [weak self] error in
            DispatchQueue.main.async {
                self?.surfaceContinuityPersistenceFailure(error)
            }
        }
    }

    func persistActionAudit() {
        actions.persist(on: self)
    }

    /// Work graph + action audit (e.g. terminate, execute success that attaches plan evidence).
    func persistAllLocalState() {
        persistObjectivesAndSessions()
        persistActionAudit()
    }

    // MARK: - Settings

    /// Auto-persist Hermes Chat routing (no Keychain touch).
    func setUseHermesEngine(_ value: Bool) {
        useHermesEngine = value
        CredentialsStore.setHermesEngine(value, defaults: credentialsDefaults)
    }

    /// Auto-persist computer-use-with-agent preference (no Keychain touch).
    /// Turning CU off clears any live one-shot bind so a later re-enable cannot reuse consent.
    func setHermesComputerUse(_ value: Bool) {
        hermesComputerUse = value
        if !value {
            computerUseApprovedForNextRun = false
            computerUseApprovedActionID = nil
            computerUseApprovedPromptHash = nil
        }
        CredentialsStore.setHermesComputerUse(value, defaults: credentialsDefaults)
    }

    func setHermesReadiness(_ readiness: HermesReadiness) {
        hermesReadiness = readiness
    }

    @discardableResult
    func saveSettings() -> Bool {
        do {
            try credentialsSaver(self)
            credentialsLoadError = nil
            settingsFlash = "Settings saved"
            return true
        } catch {
            settingsFlash = "Couldn’t save keys to Keychain"
            return false
        }
    }

    @discardableResult
    func completeOnboarding() -> Bool {
        guard saveSettings() else {
            onboardingStep = .connect
            return false
        }
        if !identityConfigured(selectedIdentity) {
            if identityConfigured(.workFast) {
                selectedIdentity = .workFast
            } else if identityConfigured(.deepWork) {
                selectedIdentity = .deepWork
            }
        }
        CredentialsStore.setSelectedIdentity(selectedIdentity, defaults: credentialsDefaults)
        hasCompletedOnboarding = true
        CredentialsStore.setOnboardingCompleted(true, defaults: credentialsDefaults)
        // Prefer Chat when any identity is ready; otherwise land on Work with a next-step cue.
        let anyIdentity =
            identityConfigured(.workFast)
            || identityConfigured(.deepWork)
            || useHermesEngine
            || selectedIdentity == .hermes
        if anyIdentity {
            selectedTab = .chat
            actionFeedback = "Send a message to get started"
        } else {
            selectedTab = .work
            actionFeedback = "Add a key in Settings, or create an objective"
        }
        onboardingStep = .welcome
        return true
    }

    func resetOnboardingForDebug() {
        hasCompletedOnboarding = false
        CredentialsStore.setOnboardingCompleted(false, defaults: credentialsDefaults)
        onboardingStep = .welcome
    }

    func identityConfigured(_ id: IdentityID) -> Bool {
        CredentialsStore.identityConfigured(id, openaiKey: openaiAPIKey, geminiKey: geminiAPIKey)
    }

    // MARK: - Computer-use consent (forwarders)

    @discardableResult
    func proposeComputerUseApproval(
        promptPreview: String,
        originTab: RailTab = .chat
    ) -> ConduitAction {
        actions.proposeComputerUseApproval(on: self, promptPreview: promptPreview, originTab: originTab)
    }

    /// Returns false if blocked waiting for CU approval (proposed action). true if OK to proceed (with or without CU).
    func requireComputerUseApprovalIfNeeded(
        wantCU: Bool,
        promptPreview: String,
        originTab: RailTab
    ) -> Bool {
        actions.requireComputerUseApprovalIfNeeded(
            on: self,
            wantCU: wantCU,
            promptPreview: promptPreview,
            originTab: originTab
        )
    }

    /// Consumes one-shot CU approval when about to dispatch with computer use.
    /// Pass the same prompt used for preflight (Chat draft text / Super prompt).
    func consumeComputerUseApprovalIfNeeded(wantCU: Bool, promptPreview: String) -> Bool {
        actions.consumeComputerUseApprovalIfNeeded(
            on: self,
            wantCU: wantCU,
            promptPreview: promptPreview
        )
    }

    // MARK: - Objectives (forwarders)

    @discardableResult
    func createObjective(title: String, outcome: String = "") -> Objective? {
        workGraph.createObjective(on: self, title: title, outcome: outcome)
    }

    func resumeObjective(_ id: String, persist: Bool = true) {
        workGraph.resumeObjective(on: self, id: id, persist: persist)
    }

    func completeActiveObjective() {
        workGraph.completeActiveObjective(on: self)
    }

    func abandonActiveObjective() {
        workGraph.abandonActiveObjective(on: self)
    }

    func updateStepStatus(stepID: String, status: PlanStepStatus) {
        workGraph.updateStepStatus(on: self, stepID: stepID, status: status)
    }

    func regeneratePlan() {
        workGraph.regeneratePlan(on: self)
    }

    func addCustomStep(_ description: String) {
        workGraph.addCustomStep(on: self, description)
    }

    func recordFocusEvent(_ ctx: FocusedAppContext) {
        workGraph.recordFocusEvent(on: self, ctx)
    }

    func endCurrentSessionSummary(persist: Bool = true) {
        workGraph.endCurrentSessionSummary(on: self, persist: persist)
    }

    // MARK: - Chat

    func resetEngineRunState() {
        engineRunStateMachine = EngineRunStateMachine()
        engineRunState = .idle
    }

    func consumeEngineEvent(_ event: EngineEvent) throws {
        try engineRunStateMachine.consume(event)
        engineRunState = engineRunStateMachine.state

        switch event {
        case .preparing:
            status = .working
            statusDetail = "Preparing…"
        case .thinking:
            status = .working
            statusDetail = "Thinking…"
        case .contentDelta, .contentCompleted:
            status = .working
            statusDetail = "Responding…"
        case .approvalRequired:
            status = .working
            statusDetail = "Approval required"
        case .actionProgress(let progress):
            status = .working
            statusDetail = progress.summary
        case .cancelling:
            status = .working
            statusDetail = "Stopping agent…"
        case .cancelled(let result):
            status = .ready
            statusDetail = result.message ?? "Stopped"
        case .completed:
            status = .ready
            statusDetail = "Ready"
        case .failed(let failure):
            status = .error
            statusDetail = failure.message
        }
    }

    func preserveInterruptedEngineRequest(prompt: String, contextDigest: String) {
        interruptedEngineRequest = InterruptedEngineRequest(
            prompt: prompt,
            contextDigest: contextDigest
        )
    }

    func clearInterruptedEngineRequest() {
        interruptedEngineRequest = nil
    }

    @discardableResult
    func appendUserMessage(_ text: String) -> UUID {
        let message = ChatMessage(role: .user, content: text, objectiveID: activeObjectiveID)
        messages.append(message)
        return message.id
    }

    func beginAssistantMessage() -> UUID {
        let msg = ChatMessage(role: .assistant, content: "", objectiveID: activeObjectiveID)
        messages.append(msg)
        return msg.id
    }

    func appendAssistantDelta(id: UUID, text: String) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx].content += text
    }

    func setAssistantContent(id: UUID, text: String) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx].content = text
    }

    /// Super agent REST result → chat transcript via shared helpers (no raw `messages.append`).
    func appendAgentResult(prompt: String, result: String) {
        if !prompt.isEmpty {
            appendUserMessage(prompt)
        }
        let id = beginAssistantMessage()
        setAssistantContent(id: id, text: "[Agent]\n\(result)")
    }

    func newSession() {
        endCurrentSessionSummary()
        let id = CredentialsStore.mintSessionID()
        sessionID = id
        CredentialsStore.setSessionID(id, defaults: credentialsDefaults)
        messages = []
        if let objID = activeObjectiveID {
            workGraph.linkSessionToObjective(on: self, objectiveID: objID)
        }
        actionFeedback = "New session"
    }

    // MARK: - Actions (forwarders)

    @discardableResult
    func proposeAction(
        kind: ActionKind,
        title: String,
        detail: String,
        payload: ActionPayload,
        risk: RiskClass? = nil
    ) -> ConduitAction {
        actions.proposeAction(
            on: self,
            kind: kind,
            title: title,
            detail: detail,
            payload: payload,
            risk: risk
        )
    }

    func approveAction(id: String) {
        actions.approveAction(on: self, id: id)
    }

    func rejectAction(id: String) {
        actions.rejectAction(on: self, id: id)
    }

    func executeAction(id: String) async {
        await actions.executeAction(on: self, id: id)
    }

    // Convenience proposers used by Actions UI

    func proposeOpenApp(bundleID: String, name: String) {
        _ = proposeAction(
            kind: .openApp,
            title: "Open \(name)",
            detail: "Launch \(name) (\(bundleID))",
            payload: .openApp(bundleID: bundleID, name: name)
        )
    }

    func proposeOpenURL(_ raw: String) {
        _ = proposeAction(
            kind: .openURL,
            title: "Open URL",
            detail: raw,
            payload: .url(raw)
        )
    }

    func proposeRevealPath(_ path: String) {
        _ = proposeAction(
            kind: .revealInFinder,
            title: "Reveal in Finder",
            detail: path,
            payload: .path(path)
        )
    }

    func proposeCreateNote(_ text: String) {
        _ = proposeAction(
            kind: .createTextEditDocument,
            title: "Create TextEdit document",
            detail: "\(text.prefix(80))…",
            payload: .text(text)
        )
    }

    func proposeInsertText(_ text: String) {
        _ = proposeAction(
            kind: .insertTextFrontApp,
            title: "Insert text into front app",
            detail: "Only Notes or TextEdit · \(text.prefix(60))",
            payload: .text(text)
        )
    }

    func proposeMailto(to: String, subject: String, body: String) {
        _ = proposeAction(
            kind: .prepareMailto,
            title: "Prepare email draft",
            detail: "To: \(to.isEmpty ? "(none)" : to) — send stays manual",
            payload: .mailto(to: to, subject: subject, body: body)
        )
    }

    func proposeCopy(_ text: String) {
        _ = proposeAction(
            kind: .copyToClipboard,
            title: "Copy to clipboard",
            detail: "\(text.count) characters",
            payload: .text(text)
        )
    }

    /// System context prepended when chatting under an objective.
    func workContextPreamble(focus: FocusedAppContext) -> String? {
        guard let obj = activeObjective else {
            if sensingPaused { return "Sensing is paused." }
            return focus.bundleID.isEmpty ? nil : focus.promptSnippet
        }
        var lines: [String] = [
            "Active objective: \(obj.title) [\(obj.status.displayName)]",
            "Desired outcome: \(obj.desiredOutcome.isEmpty ? "(not set)" : obj.desiredOutcome)"
        ]
        if let cur = obj.plan.currentStep {
            lines.append("Current plan step: \(cur.description) (\(cur.riskClass.displayName))")
        }
        if let next = obj.plan.nextStep {
            lines.append("Next step: \(next.description)")
        }
        lines.append("Plan progress: \(obj.plan.completedCount)/\(obj.plan.steps.count)")
        if !sensingPaused {
            lines.append(focus.promptSnippet)
        } else {
            lines.append("Sensing is paused.")
        }
        return lines.joined(separator: "\n")
    }
}
