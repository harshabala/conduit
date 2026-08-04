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

final class AppModel: ObservableObject {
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

    private let defaults = UserDefaults.standard
    private let sessionKey = "conduit.session_id"
    private let identityKey = "conduit.selected_identity"
    private let openaiBaseKey = "conduit.openai_base_url"
    private let openaiModelKey = "conduit.openai_model"
    private let geminiModelKey = "conduit.gemini_model"
    private let portKey = "conduit.runtime_port"
    private let onboardingKey = "conduit.onboarding_completed_v1"
    private let activeObjectiveKey = "conduit.active_objective_id"
    private let hermesEngineKey = "conduit.use_hermes_engine"
    private let hermesCUKey = "conduit.hermes_computer_use"
    private let store = ObjectiveStore.shared
    private let actionStore = ActionStore.shared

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
        if let existing = defaults.string(forKey: sessionKey), !existing.isEmpty {
            sessionID = existing
        } else {
            let id = "ses_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))"
            sessionID = id
            defaults.set(id, forKey: sessionKey)
        }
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
        if let raw = defaults.string(forKey: identityKey),
           let identity = IdentityID(rawValue: raw) {
            selectedIdentity = identity
        }
        openaiBaseURL = defaults.string(forKey: openaiBaseKey) ?? openaiBaseURL
        openaiModel = defaults.string(forKey: openaiModelKey) ?? openaiModel
        geminiModel = defaults.string(forKey: geminiModelKey) ?? geminiModel
        let port = defaults.integer(forKey: portKey)
        if port > 0 { runtimePort = port }

        openaiAPIKey = KeychainStore.shared.get(account: .openai) ?? ""
        geminiAPIKey = KeychainStore.shared.get(account: .gemini) ?? ""

        hasCompletedOnboarding = defaults.bool(forKey: onboardingKey)
        if !hasCompletedOnboarding && hasAnyIdentity {
            hasCompletedOnboarding = true
            defaults.set(true, forKey: onboardingKey)
        }
        useHermesEngine = defaults.bool(forKey: hermesEngineKey)
        hermesComputerUse = defaults.bool(forKey: hermesCUKey)
        // Computer-use never defaults on from stale prefs without explicit opt-in each session
        computerUseApprovedForNextRun = false

        objectives = store.loadObjectives()
        sessions = store.loadSessions()
        actionLog = actionStore.load()
        activeObjectiveID = defaults.string(forKey: activeObjectiveKey)
        if let id = activeObjectiveID, !objectives.contains(where: { $0.id == id }) {
            activeObjectiveID = objectives.first?.id
        }

        // Ensure chat session is linked if objective active
        if let objID = activeObjectiveID {
            linkSessionToObjective(objID)
        }
    }

    func persistObjectivesAndSessions() {
        store.saveObjectives(objectives)
        store.saveSessions(sessions)
        defaults.set(activeObjectiveID, forKey: activeObjectiveKey)
    }

    func persistActionAudit() {
        actionStore.save(actionLog)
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
        defaults.set(value, forKey: hermesEngineKey)
    }

    /// Auto-persist computer-use-with-agent preference (no Keychain touch).
    func setHermesComputerUse(_ value: Bool) {
        hermesComputerUse = value
        defaults.set(value, forKey: hermesCUKey)
    }

    func saveSettings() {
        defaults.set(selectedIdentity.rawValue, forKey: identityKey)
        defaults.set(openaiBaseURL, forKey: openaiBaseKey)
        defaults.set(openaiModel, forKey: openaiModelKey)
        defaults.set(geminiModel, forKey: geminiModelKey)
        defaults.set(runtimePort, forKey: portKey)
        defaults.set(useHermesEngine, forKey: hermesEngineKey)
        defaults.set(hermesComputerUse, forKey: hermesCUKey)

        do {
            if openaiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try KeychainStore.shared.delete(account: .openai)
            } else {
                try KeychainStore.shared.set(openaiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), account: .openai)
            }
            if geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try KeychainStore.shared.delete(account: .gemini)
            } else {
                try KeychainStore.shared.set(geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), account: .gemini)
            }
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
        defaults.set(selectedIdentity.rawValue, forKey: identityKey)
        hasCompletedOnboarding = true
        defaults.set(true, forKey: onboardingKey)
        selectedTab = .work
        onboardingStep = .welcome
    }

    func resetOnboardingForDebug() {
        hasCompletedOnboarding = false
        defaults.set(false, forKey: onboardingKey)
        onboardingStep = .welcome
    }

    func identityConfigured(_ id: IdentityID) -> Bool {
        switch id {
        case .workFast: return !openaiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .deepWork: return !geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .hermes: return true // CLI auth is Hermes-side; readiness checked at send
        }
    }

    /// Propose R3 approval required before next Hermes computer-use send.
    @discardableResult
    func proposeComputerUseApproval(
        promptPreview: String,
        originTab: RailTab = .chat
    ) -> ConduitAction {
        let preview = String(promptPreview.prefix(120))
        let action = ConduitAction.propose(
            kind: .computerUseConsent,
            title: "Allow computer use (Hermes + CUA)",
            detail: "One run only. Agent may control UI via Accessibility. Preview: \(preview)",
            payload: .computerUseConsent(promptPreview: promptPreview, originTab: originTab.rawValue),
            risk: .r3External,
            objectiveID: activeObjectiveID,
            planStepID: activeObjective?.plan.currentStep?.id,
            sessionID: sessionID,
            fingerprint: "computer_use|\(sessionID)|\(originTab.rawValue)"
        )
        // Force awaiting approval + R3 (never auto-run)
        var forced = action
        forced.status = .awaitingApproval
        forced.risk = .r3External
        actionLog.insert(forced, at: 0)
        persistActionAudit()
        return forced
    }

    /// Returns false if blocked waiting for CU approval (proposed action). true if OK to proceed (with or without CU).
    func requireComputerUseApprovalIfNeeded(
        wantCU: Bool,
        promptPreview: String,
        originTab: RailTab
    ) -> Bool {
        guard wantCU else { return true }
        if computerUseApprovedForNextRun { return true }
        _ = proposeComputerUseApproval(promptPreview: promptPreview, originTab: originTab)
        selectedTab = .actions
        return false
    }

    /// Consumes one-shot CU approval when about to dispatch with computer use.
    func consumeComputerUseApprovalIfNeeded(wantCU: Bool) -> Bool {
        guard wantCU && computerUseApprovedForNextRun else { return false }
        computerUseApprovedForNextRun = false
        return true
    }

    // MARK: - Objectives

    @discardableResult
    func createObjective(title: String, outcome: String = "") -> Objective? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var obj = Objective.create(title: trimmed, outcome: outcome)
        // Mark first step in progress
        if !obj.plan.steps.isEmpty {
            obj.plan.steps[0].status = .inProgress
        }
        objectives.insert(obj, at: 0)
        resumeObjective(obj.id, persist: false)
        newObjectiveTitle = ""
        newObjectiveOutcome = ""
        persistObjectivesAndSessions()
        return obj
    }

    func resumeObjective(_ id: String, persist: Bool = true) {
        guard let idx = objectives.firstIndex(where: { $0.id == id }) else { return }
        activeObjectiveID = id
        objectives[idx].lastActiveAt = Date()
        if objectives[idx].status == .draft || objectives[idx].status == .archived {
            objectives[idx].status = .active
        }
        linkSessionToObjective(id, persist: false)
        defaults.set(id, forKey: activeObjectiveKey)
        if persist {
            persistObjectivesAndSessions()
        }
        actionFeedback = "Objective: \(objectives[idx].title)"
    }

    func completeActiveObjective() {
        guard let id = activeObjectiveID,
              let idx = objectives.firstIndex(where: { $0.id == id }) else { return }
        objectives[idx].status = .completed
        objectives[idx].lastActiveAt = Date()
        for i in objectives[idx].plan.steps.indices {
            if objectives[idx].plan.steps[i].status == .pending || objectives[idx].plan.steps[i].status == .inProgress {
                objectives[idx].plan.steps[i].status = .skipped
            }
        }
        objectives[idx].plan.bumpRevision()
        endCurrentSessionSummary(persist: false)
        persistObjectivesAndSessions()
    }

    func abandonActiveObjective() {
        guard let id = activeObjectiveID,
              let idx = objectives.firstIndex(where: { $0.id == id }) else { return }
        objectives[idx].status = .abandoned
        endCurrentSessionSummary(persist: false)
        persistObjectivesAndSessions()
    }

    func updateStepStatus(stepID: String, status: PlanStepStatus) {
        guard let objID = activeObjectiveID,
              let oIdx = objectives.firstIndex(where: { $0.id == objID }),
              let sIdx = objectives[oIdx].plan.steps.firstIndex(where: { $0.id == stepID }) else { return }

        objectives[oIdx].plan.steps[sIdx].status = status
        // Ensure only one in-progress
        if status == .inProgress {
            for i in objectives[oIdx].plan.steps.indices where i != sIdx {
                if objectives[oIdx].plan.steps[i].status == .inProgress {
                    objectives[oIdx].plan.steps[i].status = .pending
                }
            }
        }
        // Auto-advance: if done, start next pending
        if status == .done {
            if let next = objectives[oIdx].plan.steps.firstIndex(where: { $0.status == .pending }) {
                objectives[oIdx].plan.steps[next].status = .inProgress
            }
        }
        objectives[oIdx].plan.bumpRevision()
        objectives[oIdx].lastActiveAt = Date()
        persistObjectivesAndSessions()
    }

    func regeneratePlan() {
        guard let objID = activeObjectiveID,
              let oIdx = objectives.firstIndex(where: { $0.id == objID }) else { return }
        let title = objectives[oIdx].title
        objectives[oIdx].plan = WorkPlan.seedPlan(for: title)
        if !objectives[oIdx].plan.steps.isEmpty {
            objectives[oIdx].plan.steps[0].status = .inProgress
        }
        objectives[oIdx].plan.bumpRevision()
        persistObjectivesAndSessions()
    }

    func addCustomStep(_ description: String) {
        guard let objID = activeObjectiveID,
              let oIdx = objectives.firstIndex(where: { $0.id == objID }) else { return }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        objectives[oIdx].plan.steps.append(PlanStep.make(description: trimmed, owner: .user, risk: .r1Prepare))
        objectives[oIdx].plan.bumpRevision()
        persistObjectivesAndSessions()
    }

    private func linkSessionToObjective(_ objectiveID: String, persist: Bool = true) {
        if let sIdx = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[sIdx].objectiveID = objectiveID
        } else {
            sessions.insert(WorkSessionRecord.start(objectiveID: objectiveID, sessionID: sessionID), at: 0)
        }
        if let oIdx = objectives.firstIndex(where: { $0.id == objectiveID }) {
            if !objectives[oIdx].sessionIDs.contains(sessionID) {
                objectives[oIdx].sessionIDs.append(sessionID)
            }
        }
        if persist {
            persistObjectivesAndSessions()
        }
    }

    func recordFocusEvent(_ ctx: FocusedAppContext) {
        guard !sensingPaused, !ctx.bundleID.isEmpty else { return }
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        let last = sessions[sIdx].appTimeline.last
        // Debounce identical focus
        if last?.bundleID == ctx.bundleID && last?.windowTitle == ctx.windowTitle { return }
        let event = AppFocusEvent(
            bundleID: ctx.bundleID,
            appName: ctx.appName,
            windowTitle: ctx.windowTitle,
            secureFieldActive: ctx.secureFieldActive
        )
        sessions[sIdx].appTimeline.append(event)
        // Cap timeline
        if sessions[sIdx].appTimeline.count > 200 {
            sessions[sIdx].appTimeline.removeFirst(sessions[sIdx].appTimeline.count - 200)
        }
        if let objID = activeObjectiveID,
           let oIdx = objectives.firstIndex(where: { $0.id == objID }),
           !ctx.isExcluded,
           !objectives[oIdx].relatedApps.contains(ctx.bundleID) {
            objectives[oIdx].relatedApps.append(ctx.bundleID)
        }
        // Soft persist occasionally
        if sessions[sIdx].appTimeline.count % 5 == 0 {
            persistObjectivesAndSessions()
        }
    }

    func endCurrentSessionSummary(persist: Bool = true) {
        guard let sIdx = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[sIdx].endedAt = Date()
        let objTitle = activeObjective?.title ?? "No objective"
        let done = activeObjective?.plan.completedCount ?? 0
        let total = activeObjective?.plan.steps.count ?? 0
        let apps = Set(sessions[sIdx].appTimeline.map(\.appName)).sorted().joined(separator: ", ")
        sessions[sIdx].outcomeSummary =
            "Objective: \(objTitle). Plan \(done)/\(total) steps done. Apps: \(apps.isEmpty ? "—" : apps)."
        sessions[sIdx].summary = sessions[sIdx].outcomeSummary
        if persist {
            persistObjectivesAndSessions()
        }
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

    func newSession() {
        endCurrentSessionSummary()
        let id = "ses_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))"
        sessionID = id
        defaults.set(id, forKey: sessionKey)
        messages = []
        if let objID = activeObjectiveID {
            linkSessionToObjective(objID)
        }
        actionFeedback = "New session"
    }

    // MARK: - Actions (M3)

    @discardableResult
    func proposeAction(
        kind: ActionKind,
        title: String,
        detail: String,
        payload: ActionPayload,
        risk: RiskClass? = nil
    ) -> ConduitAction {
        let fp = ActionExecutor.fingerprint(kind: kind, payload: payload, focus: lastFocusContext)
        let action = ConduitAction.propose(
            kind: kind,
            title: title,
            detail: detail,
            payload: payload,
            risk: risk,
            objectiveID: activeObjectiveID,
            planStepID: activeObjective?.plan.currentStep?.id,
            sessionID: sessionID,
            fingerprint: fp
        )
        actionLog.insert(action, at: 0)
        persistActionAudit()

        if action.status == .blocked {
            actionFeedback = action.errorMessage ?? "Action blocked"
            return action
        }

        if action.status == .approved {
            Task { await executeAction(id: action.id) }
        } else {
            actionFeedback = "Approval needed: \(action.title)"
        }
        return action
    }

    func approveAction(id: String) {
        guard let idx = actionLog.firstIndex(where: { $0.id == id }) else { return }

        // Computer-use consent (does not execute native ActionExecutor)
        if actionLog[idx].kind == .computerUseConsent {
            actionLog[idx].status = .succeeded
            actionLog[idx].decidedAt = Date()
            actionLog[idx].completedAt = Date()
            actionLog[idx].evidence = "User approved one Hermes computer-use run"
            computerUseApprovedForNextRun = true
            actionFeedback = "Computer use approved — send your message now"
            if let raw = actionLog[idx].payload.originTab,
               let tab = RailTab(rawValue: raw) {
                selectedTab = tab
            } else {
                selectedTab = .chat
            }
            persistActionAudit()
            return
        }

        // Invalidate if focus/target fingerprint changed for insert-text
        let currentFP = ActionExecutor.fingerprint(
            kind: actionLog[idx].kind,
            payload: actionLog[idx].payload,
            focus: lastFocusContext
        )
        if actionLog[idx].kind == .insertTextFrontApp,
           currentFP != actionLog[idx].targetFingerprint {
            actionLog[idx].status = .cancelled
            actionLog[idx].errorMessage = "Target changed since proposal — re-propose the action"
            actionLog[idx].decidedAt = Date()
            persistActionAudit()
            actionFeedback = "Approval invalidated (target changed)"
            return
        }
        actionLog[idx].status = .approved
        actionLog[idx].decidedAt = Date()
        persistActionAudit()
        Task { await executeAction(id: id) }
    }

    func rejectAction(id: String) {
        guard let idx = actionLog.firstIndex(where: { $0.id == id }) else { return }
        let wasCU = actionLog[idx].kind == .computerUseConsent
        actionLog[idx].status = .cancelled
        actionLog[idx].decidedAt = Date()
        actionLog[idx].errorMessage = "Rejected by user"
        if wasCU {
            computerUseApprovedForNextRun = false
        }
        persistActionAudit()
        actionFeedback = "Action cancelled"
    }

    func executeAction(id: String) async {
        let snapshot: ConduitAction? = await MainActor.run {
            guard let idx = self.actionLog.firstIndex(where: { $0.id == id }) else { return nil }
            guard self.actionLog[idx].status == .approved || self.actionLog[idx].status == .executing else { return nil }
            self.actionLog[idx].status = .executing
            self.isExecutingAction = true
            self.actionFeedback = "Running: \(self.actionLog[idx].title)"
            return self.actionLog[idx]
        }
        guard let snapshot else { return }

        do {
            let evidence = try await ActionExecutor.run(snapshot)
            await MainActor.run {
                if let i = self.actionLog.firstIndex(where: { $0.id == id }) {
                    self.actionLog[i].status = .succeeded
                    self.actionLog[i].evidence = evidence
                    self.actionLog[i].completedAt = Date()
                    self.attachEvidenceToPlan(action: self.actionLog[i])
                }
                self.actionFeedback = evidence
                self.isExecutingAction = false
                // Success may attach evidence to plan steps (objectives + actions).
                self.persistAllLocalState()
            }
        } catch {
            await MainActor.run {
                if let i = self.actionLog.firstIndex(where: { $0.id == id }) {
                    self.actionLog[i].status = .failed
                    self.actionLog[i].errorMessage = error.localizedDescription
                    self.actionLog[i].completedAt = Date()
                    self.actionLog[i].evidence =
                        "Failed — manual fallback: \(self.manualFallback(for: self.actionLog[i])). Error: \(error.localizedDescription)"
                }
                self.actionFeedback = error.localizedDescription
                self.isExecutingAction = false
                self.persistActionAudit()
            }
        }
    }

    private func attachEvidenceToPlan(action: ConduitAction) {
        guard let objID = action.objectiveID,
              let stepID = action.planStepID,
              let oIdx = objectives.firstIndex(where: { $0.id == objID }),
              let sIdx = objectives[oIdx].plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        let note = "[\(action.kind.displayName)] \(action.evidence)"
        let existing = objectives[oIdx].plan.steps[sIdx].evidence
        objectives[oIdx].plan.steps[sIdx].evidence = existing.isEmpty ? note : existing + "\n" + note
        objectives[oIdx].plan.bumpRevision()
    }

    private func manualFallback(for action: ConduitAction) -> String {
        switch action.kind {
        case .openApp:
            return "Open \(action.payload.appName ?? action.payload.bundleID ?? "the app") from Launchpad"
        case .openURL:
            return "Paste \(action.payload.urlString ?? "the URL") into your browser"
        case .revealInFinder:
            return "In Finder, Go → Go to Folder → \(action.payload.path ?? "")"
        case .createTextEditDocument:
            return "Open TextEdit and paste the prepared text"
        case .insertTextFrontApp:
            return "Focus Notes/TextEdit and paste manually"
        case .prepareMailto:
            return "Compose the email manually in Mail"
        case .copyToClipboard:
            return "Select and copy the text manually"
        case .computerUseConsent:
            return "Approve computer use under Actions, then send or run again"
        }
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
