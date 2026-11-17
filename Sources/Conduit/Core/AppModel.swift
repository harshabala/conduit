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

    let workGraph = WorkGraphService()
    let actions = ActionPipeline()

    // MARK: - Published state

    /// Runtime lifecycle/stream only — written by RuntimeManager.
    @Published var status: AppStatus = .starting
    @Published var statusDetail: String = "Starting runtime…"
    /// Ephemeral UX for actions / work (does not drive StatusDot).
    @Published var actionFeedback: String? = nil
    /// Ephemeral UX for settings save (does not drive StatusDot).
    @Published var settingsFlash: String? = nil
    @Published var selectedTab: RailTab = .work
    @Published var messages: [ChatMessage] = []
    @Published var draft: String = ""
    @Published var isStreaming: Bool = false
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

    // M3 actions
    @Published var actionLog: [ConduitAction] = []
    @Published var actionDraftText: String = ""
    @Published var actionDraftURL: String = "https://"
    @Published var actionDraftPath: String = "~/Desktop"
    @Published var actionDraftEmail: String = ""
    @Published var actionDraftSubject: String = ""
    @Published var isExecutingAction: Bool = false

    // Owner profile (plain files under Application Support/Conduit/Profile)
    @Published var profile: ProfileBundle = ProfileBundle()
    @Published var profileNotice: String? = nil

    // Browser tab reading (off by default; see BrowserSensor)
    @Published var tabSettings = TabReadSettings()
    @Published var lastTabSnapshot: TabSnapshot?
    @Published var tabNotice: String?

    // Goal inbox (steps the sidecar is holding for the owner)
    @Published var goalInbox: [InboxItemDTO] = []
    @Published var goalAnswerDrafts: [String: String] = [:]
    /// Set by RuntimeManager; delivers an owner decision to the sidecar.
    var goalResolver: (@Sendable (String, String, [String: Any]) async -> Bool)?
    /// Set by RuntimeManager; creates a goal from a request body.
    var goalCreator: (@Sendable ([String: Any]) async -> Bool)?
    @Published var goalNotice: String?

    /// "Find PM roles": the sidecar plans and runs it in the background. Results are demo data until a real
    /// provider adapter exists.
    func startFindRolesGoal() {
        guard let creator = goalCreator else { goalNotice = "Runtime is not ready yet."; return }
        let body = GoalTemplates.findRolesBody(profile: profile)
        goalNotice = "Starting…"
        Task { [weak self] in
            let ok = await creator(body)
            await MainActor.run {
                self?.goalNotice = ok
                    ? "Started. Questions and the final review appear under Actions."
                    : "Could not start the goal."
            }
        }
    }

    /// Identities shown during first-run onboarding (no Hermes shortcut).
    static let onboardingIdentities: [IdentityID] = [.workFast, .deepWork]

    var effectiveIdentity: IdentityID {
        useHermesEngine ? .hermes : selectedIdentity
    }

    var canChat: Bool {
        let id = effectiveIdentity
        if id == .hermes { return true }
        return identityConfigured(id)
    }

    init() {
        sessionID = CredentialsStore.ensureSessionID()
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
        CredentialsStore.loadInto(self)
        let graph = workGraph.load()
        objectives = graph.objectives
        sessions = graph.sessions
        activeObjectiveID = graph.activeID
        actionLog = actions.load()
        loadProfile()
        tabSettings = TabReadSettingsStore(root: AppSupportJSON.rootURL).load()

        // Ensure chat session is linked if objective active
        if let objID = activeObjectiveID {
            workGraph.linkSessionToObjective(on: self, objectiveID: objID)
        }
    }

    func loadProfile() {
        let result = ProfileService.store.load()
        profile = result.bundle
        profileNotice = result.quarantined.isEmpty
            ? nil
            : "Some profile files could not be read and were kept aside: \(result.quarantined.joined(separator: ", "))"
    }

    /// Returns true when the profile was written to disk.
    @discardableResult
    func saveProfile(_ bundle: ProfileBundle) -> Bool {
        do {
            try ProfileService.store.save(bundle)
            profile = bundle
            profileNotice = nil
            return true
        } catch {
            profileNotice = "Profile not saved: \(error.localizedDescription)"
            return false
        }
    }

    /// Delivers an approve/reject decided in the action pipeline. `key` is a `GoalApprovalKey`.
    func sendGoalDecision(actionID: String, key: String, approve: Bool) {
        guard let parsed = GoalApprovalKey.parse(key), let resolver = goalResolver else { return }
        var body: [String: Any] = ["decision": approve ? "approve" : "reject", "approval_ref": actionID]
        if approve { body["fingerprint"] = parsed.fingerprint }
        Task { [weak self] in
            let ok = await resolver(parsed.goalID, parsed.stepID, body)
            if !ok {
                await MainActor.run { self?.actionFeedback = "Could not deliver the decision to the runtime" }
            }
        }
    }

    func answerGoalQuestion(_ item: InboxItemDTO) {
        let text = (goalAnswerDrafts[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let resolver = goalResolver else { return }
        Task { [weak self] in
            let ok = await resolver(item.goalID, item.stepID, ["decision": "answer", "answer": text])
            await MainActor.run {
                if ok {
                    self?.goalAnswerDrafts[item.id] = nil
                    self?.goalInbox.removeAll { $0.id == item.id }
                } else {
                    self?.actionFeedback = "Could not send your answer"
                }
            }
        }
    }

    func persistObjectivesAndSessions() {
        workGraph.persist(on: self)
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
        CredentialsStore.setHermesEngine(value)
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
        CredentialsStore.setHermesComputerUse(value)
    }

    func saveSettings() {
        do {
            try CredentialsStore.save(from: self)
            settingsFlash = "Settings saved"
        } catch {
            settingsFlash = "Couldn’t save keys to Keychain"
        }
    }

    func completeOnboarding() {
        saveSettings()
        if !identityConfigured(selectedIdentity) {
            if identityConfigured(.workFast) {
                selectedIdentity = .workFast
            } else if identityConfigured(.deepWork) {
                selectedIdentity = .deepWork
            }
        }
        CredentialsStore.setSelectedIdentity(selectedIdentity)
        hasCompletedOnboarding = true
        CredentialsStore.setOnboardingCompleted(true)
        // Prefer Chat when any identity is ready; otherwise land on Work with a next-step cue.
        let anyIdentity = hasAnyIdentity || useHermesEngine || selectedIdentity == .hermes
        if anyIdentity {
            selectedTab = .chat
            actionFeedback = "Send a message to get started"
        } else {
            selectedTab = .work
            actionFeedback = "Add a key in Settings, or create an objective"
        }
        onboardingStep = .welcome
    }

    func resetOnboardingForDebug() {
        hasCompletedOnboarding = false
        CredentialsStore.setOnboardingCompleted(false)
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

    func appendUserMessage(_ text: String) {
        messages.append(ChatMessage(role: .user, content: text, objectiveID: activeObjectiveID))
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
        CredentialsStore.setSessionID(id)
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
        // Reject before it reaches the approval queue: only http(s) pages, never mailto/file.
        do {
            _ = try ActionExecutor.validatedWebURL(raw)
        } catch {
            actionFeedback = "Only http(s) web addresses can be opened. Use Prepare email for mail."
            return
        }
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
