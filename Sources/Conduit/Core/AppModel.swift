import Foundation
import Combine
import ConduitCore
import SwiftUI
import AppKit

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
    let memoryVault = MemoryVaultAccess()
    let journalStore = WorkJournalStore()
    let permissionDoctor = PermissionDoctor()
    lazy var memoryBridge = MemoryBridge(vaultAccess: memoryVault)
    lazy var journalCapture: WorkJournalCaptureController = {
        let controller = WorkJournalCaptureController(
            store: journalStore,
            focusProvider: { [weak self] in self?.lastFocusContext ?? .empty },
            sessionIDProvider: { [weak self] in self?.sessionID ?? "" },
            objectiveIDProvider: { [weak self] in self?.activeObjectiveID }
        )
        controller.onEvent = { [weak self] event in
            DispatchQueue.main.async {
                self?.receiveJournalEvent(event)
            }
        }
        return controller
    }()
    /// RuntimeManager uses this boundary hook to revoke an active run before
    /// session/objective/provider state changes underneath it.
    var onComputerUseBoundary: ((ComputerUseRevocationReason, String) -> Void)?
    private var cancellables = Set<AnyCancellable>()
    private var lastJournalActivitySignature: String?
    private var lastJournalActivityAt: Date?
    private var lastJournalFocusSignature: String?
    private var dayflowEvents: [JournalEvent] = []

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

    // Agent presence, local journal, and explicit memory export.
    @Published var presenceSnapshot: AgentPresenceSnapshot = .defaultSnapshot
    @Published var activityEvents: [AgentActivityEvent] = []
    @Published var latestComputerUseEvent: ComputerUseRunEvent?
    @Published var journalCaptureState: JournalCaptureState = .off
    @Published var journalLastGapReason: JournalGapReason?
    @Published var journalEvents: [JournalEvent] = []
    @Published var memoryVaultName: String?
    @Published var memoryFeedback: String?
    @Published private(set) var accessibilityTrusted = false
    @Published private(set) var screenRecordingAuthorized = false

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
        memoryVaultName = memoryVault.configuredVaultName
        accessibilityTrusted = permissionDoctor.accessibilityTrusted
        screenRecordingAuthorized = permissionDoctor.screenRecordingAuthorized

        let capture = journalCapture
        capture.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in self?.journalCaptureState = state }
            .store(in: &cancellables)
        capture.$lastGapReason
            .receive(on: RunLoop.main)
            .sink { [weak self] reason in self?.journalLastGapReason = reason }
            .store(in: &cancellables)
        permissionDoctor.$accessibilityTrusted
            .receive(on: RunLoop.main)
            .sink { [weak self] value in self?.accessibilityTrusted = value }
            .store(in: &cancellables)
        permissionDoctor.$screenRecordingAuthorized
            .receive(on: RunLoop.main)
            .sink { [weak self] value in self?.screenRecordingAuthorized = value }
            .store(in: &cancellables)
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

    var activeComputerUseTarget: String? {
        guard let event = latestComputerUseEvent,
              event.phase == .started else {
            return nil
        }
        return event.targetApp ?? "Computer use"
    }

    var journalCaptureLabel: String? {
        switch journalCaptureState {
        case .capturing: return "on"
        case .paused: return "paused"
        default: return nil
        }
    }

    // MARK: - Load / persist

    func loadPersisted() {
        CredentialsStore.loadInto(self)
        let graph = workGraph.load()
        objectives = graph.objectives
        sessions = graph.sessions
        activeObjectiveID = graph.activeID
        actionLog = actions.load()
        memoryVaultName = memoryVault.configuredVaultName
        refreshJournalTimeline()

        // Ensure chat session is linked if objective active
        if let objID = activeObjectiveID {
            workGraph.linkSessionToObjective(on: self, objectiveID: objID)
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

    // MARK: - Agent presence and local journal

    func receiveActivityEvent(_ event: AgentActivityEvent) {
        presenceSnapshot = AgentPresenceReducer.reduce(presenceSnapshot, event: event)
        activityEvents.insert(event, at: 0)
        if activityEvents.count > 120 {
            activityEvents.removeLast(activityEvents.count - 120)
        }

        guard journalCaptureState == .capturing,
              event.source != .capture else { return }
        let activitySignature = [
            event.kind.rawValue,
            event.phase.rawValue,
            event.targetApp ?? "",
            event.persistedSummary
        ].joined(separator: "|")
        if lastJournalActivitySignature == activitySignature,
           let lastJournalActivityAt,
           event.at.timeIntervalSince(lastJournalActivityAt) < 2 {
            return
        }
        lastJournalActivitySignature = activitySignature
        lastJournalActivityAt = event.at
        let journalEvent = JournalEvent(
            id: "activity_" + event.id,
            at: event.at,
            source: .conduit,
            kind: .activity,
            sessionID: event.sessionID,
            objectiveID: event.objectiveID,
            appName: event.targetApp,
            summary: event.persistedSummary
        )
        recordJournalEvent(journalEvent)
    }

    func receiveComputerUseEvent(_ event: ComputerUseRunEvent) {
        latestComputerUseEvent = event
        updateComputerUseAudit(event)
        receiveActivityEvent(event.activityEvent)
    }

    private func updateComputerUseAudit(_ event: ComputerUseRunEvent) {
        guard event.runID.hasPrefix("cu_") else { return }
        let actionID = String(event.runID.dropFirst(3))
        guard let index = actionLog.firstIndex(where: { $0.id == actionID }) else { return }
        switch event.phase {
        case .requested, .previewed:
            break
        case .approved:
            actionLog[index].status = .approved
            actionLog[index].decidedAt = event.at
        case .started:
            actionLog[index].status = .executing
            actionLog[index].evidence = event.summary
        case .completed:
            actionLog[index].status = .succeeded
            actionLog[index].evidence = event.summary
            actionLog[index].completedAt = event.at
        case .cancelled:
            actionLog[index].status = .cancelled
            actionLog[index].evidence = event.summary
            actionLog[index].errorMessage = event.revocationReason?.rawValue
            actionLog[index].completedAt = event.at
        case .blocked:
            actionLog[index].status = .blocked
            actionLog[index].evidence = event.summary
            actionLog[index].errorMessage = event.revocationReason?.rawValue
            actionLog[index].completedAt = event.at
        case .failed:
            actionLog[index].status = .failed
            actionLog[index].evidence = event.summary
            actionLog[index].errorMessage = event.revocationReason?.rawValue
            actionLog[index].completedAt = event.at
        }
        persistActionAudit()
    }

    func markRailInteraction() {
        let event = AgentActivityEvent(
            source: .system,
            kind: .system,
            phase: .running,
            sessionID: sessionID,
            objectiveID: activeObjectiveID,
            summary: "Rail interaction"
        )
        receiveActivityEvent(event)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.activityEvents.first?.id == event.id else { return }
            self.receiveActivityEvent(AgentActivityEvent(
                source: .system,
                kind: .system,
                phase: .completed,
                sessionID: self.sessionID,
                objectiveID: self.activeObjectiveID,
                summary: "Ready"
            ))
        }
    }

    func receiveJournalEvent(_ event: JournalEvent) {
        var localEvents = journalEvents.filter { $0.source != .dayflow }
        localEvents.insert(event, at: 0)
        rebuildJournalTimeline(localEvents: localEvents)
    }

    private func recordJournalEvent(_ event: JournalEvent) {
        receiveJournalEvent(event)
        Task { [journalStore] in
            try? await journalStore.append(event)
        }
    }

    func refreshJournalTimeline() {
        Task { [weak self] in
            guard let self else { return }
            let events = (try? await journalStore.events(on: Date())) ?? []
            await MainActor.run {
                self.rebuildJournalTimeline(localEvents: events)
            }
        }
    }

    /// Reveals a locally stored journal frame in Finder. The relative path is
    /// validated again at the UI boundary so a malformed event can never
    /// escape the journal root, and the frame is never sent through runtime
    /// or model APIs.
    func revealJournalFrame(_ event: JournalEvent) {
        guard let relativePath = event.frameRelativePath,
              !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.contains(".."),
              !relativePath.contains("\\") else {
            actionFeedback = "This journal event has no safe local frame"
            return
        }

        let store = journalStore
        Task { [weak self] in
            let rootURL = await store.rootURL.standardizedFileURL
            let frameURL = rootURL
                .appendingPathComponent(relativePath)
                .standardizedFileURL
            let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
            guard frameURL.path.hasPrefix(rootPrefix) else {
                await MainActor.run { [weak self] in
                    self?.actionFeedback = "This journal frame is outside the local journal"
                }
                return
            }

            await MainActor.run { [weak self] in
                guard FileManager.default.fileExists(atPath: frameURL.path) else {
                    self?.actionFeedback = "That local frame is no longer available"
                    return
                }
                NSWorkspace.shared.activateFileViewerSelecting([frameURL])
            }
        }
    }

    func refreshDayflow(client: SidecarHTTPClient) {
        let source = DayflowJournalSource()
        Task { [weak self] in
            guard let self else { return }
            let events = await source.load(client: client, sessionID: self.sessionID)
            await MainActor.run {
                self.dayflowEvents = events
                let localEvents = self.journalEvents.filter { $0.source != .dayflow }
                self.rebuildJournalTimeline(localEvents: localEvents)
            }
        }
    }

    private func rebuildJournalTimeline(localEvents: [JournalEvent]) {
        let merged = (localEvents + dayflowEvents)
            .filter { event in
                event.sessionID == nil || event.sessionID == sessionID
            }
            .sorted {
                if $0.at != $1.at { return $0.at > $1.at }
                return $0.id > $1.id
            }
        journalEvents = Array(merged.prefix(120))
    }

    func enableJournalCapture() {
        guard activeSession != nil else {
            actionFeedback = "Create or resume an objective before enabling Work Journal"
            return
        }
        lastJournalActivitySignature = nil
        lastJournalActivityAt = nil
        lastJournalFocusSignature = nil
        journalCapture.enable()
        recordJournalEvent(JournalEvent(
            source: .system,
            kind: .system,
            sessionID: sessionID,
            objectiveID: activeObjectiveID,
            summary: "Work Journal enabled"
        ))
        actionFeedback = "Work Journal enabled — local capture only"
    }

    func toggleJournalCapturePause() {
        switch journalCaptureState {
        case .capturing:
            journalCapture.pause()
            recordJournalEvent(.gap(
                source: .system,
                reason: .paused,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                summary: "Work Journal paused by the user"
            ))
        case .paused:
            journalCapture.resume()
            recordJournalEvent(JournalEvent(
                source: .system,
                kind: .system,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                summary: "Work Journal resumed"
            ))
        default:
            break
        }
    }

    func endJournalCapture() {
        guard journalCaptureState == .armed || journalCaptureState == .capturing || journalCaptureState == .paused else {
            return
        }
        journalCapture.end()
        lastJournalActivitySignature = nil
        lastJournalActivityAt = nil
        lastJournalFocusSignature = nil
        recordJournalEvent(JournalEvent(
            source: .system,
            kind: .system,
            sessionID: sessionID,
            objectiveID: activeObjectiveID,
            summary: "Work Journal ended"
        ))
        refreshJournalTimeline()
    }

    // MARK: Permission doctor

    func refreshPermissions() {
        permissionDoctor.refresh()
    }

    func requestAccessibilityPermission() {
        permissionDoctor.requestAccessibility()
    }

    func openAccessibilitySettings() {
        permissionDoctor.openAccessibilitySettings()
    }

    func requestScreenRecordingPermission() {
        permissionDoctor.requestScreenRecording()
    }

    func openScreenRecordingSettings() {
        permissionDoctor.openScreenRecordingSettings()
    }

    // MARK: - Explicit memory export

    func chooseMemoryVault() {
        do {
            memoryVaultName = try memoryVault.chooseVault()
            memoryFeedback = "Memory vault connected"
        } catch {
            memoryFeedback = memoryErrorMessage(error)
        }
    }

    func testMemoryVault() {
        do {
            let url = try memoryVault.resolveVaultURL()
            try memoryVault.beginAccessing(url)
            memoryVault.stopAccessing(url)
            memoryVaultName = url.lastPathComponent
            memoryFeedback = "Memory vault is available"
        } catch {
            memoryFeedback = memoryErrorMessage(error)
        }
    }

    func clearMemoryVault() {
        memoryVault.clearVault()
        memoryVaultName = nil
        memoryFeedback = "Memory vault disconnected"
    }

    func saveActiveSessionToMemory() {
        guard let objective = activeObjective, let session = activeSession else {
            memoryFeedback = "Create or resume an objective before saving to memory"
            return
        }
        let draft = MemorySnapshotDraft(
            sessionID: session.id,
            objectiveID: objective.id,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            objectiveTitle: objective.title,
            desiredOutcome: objective.desiredOutcome,
            objectiveStatus: objective.status.rawValue,
            planSteps: objective.plan.steps.map {
                MemoryPlanStep(description: $0.description, status: $0.status.rawValue)
            },
            sessionOutcome: session.outcomeSummary,
            appNames: Array(Set(session.appTimeline.map(\.appName))).sorted()
        )
        do {
            let result = try memoryBridge.save(draft)
            memoryFeedback = "Saved to memory · \(result.relativePath)"
        } catch {
            memoryFeedback = memoryErrorMessage(error)
        }
    }

    private func memoryErrorMessage(_ error: Error) -> String {
        if let error = error as? MemoryBridgeError {
            switch error {
            case .invalidSnapshot: return "Memory export needs an active objective and session"
            case .noVaultConfigured: return "Choose a memory vault in Settings first"
            case .staleVaultAuthorization: return "Memory vault authorization expired — choose it again"
            case .vaultUnavailable: return "Memory vault is unavailable"
            case .vaultAccessDenied: return "Memory vault access was denied"
            case .directoryCreationFailed: return "Could not create the Conduit memory folder"
            case .destinationExists: return "That memory snapshot already exists — try saving again"
            case .renderingFailed: return "Could not render the memory snapshot"
            case .atomicWriteFailed: return "Memory snapshot write failed; no partial file was kept"
            }
        }
        if let error = error as? MemoryVaultAccessError {
            switch error {
            case .notConfigured: return "Choose a memory vault in Settings first"
            case .staleBookmark: return "Memory vault authorization expired — choose it again"
            case .accessDenied: return "Memory vault access was denied"
            case .notDirectory, .unavailable: return "Memory vault is unavailable"
            }
        }
        return "Memory operation failed"
    }

    // MARK: - Settings

    /// Auto-persist Hermes Chat routing (no Keychain touch).
    func setUseHermesEngine(_ value: Bool) {
        useHermesEngine = value
        if !value {
            onComputerUseBoundary?(.preferenceDisabled, "Computer-use provider preference disabled")
        }
        CredentialsStore.setHermesEngine(value)
    }

    /// Auto-persist computer-use-with-agent preference (no Keychain touch).
    /// Turning CU off clears any live one-shot bind so a later re-enable cannot reuse consent.
    func setHermesComputerUse(_ value: Bool) {
        hermesComputerUse = value
        if !value {
            onComputerUseBoundary?(.preferenceDisabled, "Computer-use preference disabled")
            if computerUseApprovedActionID != nil
                || actionLog.contains(where: { $0.kind == .computerUseConsent && $0.status == .awaitingApproval }) {
                actions.revokeComputerUseApproval(on: self)
            } else {
                computerUseApprovedForNextRun = false
                computerUseApprovedActionID = nil
                computerUseApprovedPromptHash = nil
            }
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
        onComputerUseBoundary?(.objectiveChanged, "Computer-use run stopped because the objective completed")
        endJournalCapture()
        workGraph.completeActiveObjective(on: self)
    }

    func abandonActiveObjective() {
        onComputerUseBoundary?(.objectiveChanged, "Computer-use run stopped because the objective changed")
        endJournalCapture()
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
        guard (journalCaptureState == .capturing || journalCaptureState == .paused), !ctx.bundleID.isEmpty else {
            return
        }
        let focusSignature = [
            ctx.bundleID,
            ctx.appName,
            ctx.isExcluded ? "excluded" : "included",
            ctx.secureFieldActive ? "secure" : "normal",
            ctx.axTrusted ? "trusted" : "untrusted"
        ].joined(separator: "|")
        guard lastJournalFocusSignature != focusSignature else { return }
        lastJournalFocusSignature = focusSignature
        if journalCaptureState == .paused {
            recordJournalEvent(.gap(
                at: ctx.updatedAt,
                source: .focus,
                reason: .paused,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                appName: ctx.appName,
                summary: "Work Journal paused"
            ))
        } else if ctx.isTCCDialog {
            recordJournalEvent(.gap(
                at: ctx.updatedAt,
                source: .focus,
                reason: .tccDialog,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                appName: ctx.appName,
                summary: "Privacy dialog focused; journal content hidden"
            ))
        } else if !ctx.axTrusted {
            recordJournalEvent(.gap(
                at: ctx.updatedAt,
                source: .focus,
                reason: .accessibilityUnavailable,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                appName: ctx.appName,
                summary: "Accessibility context unavailable; journal content hidden"
            ))
        } else if ctx.isExcluded {
            recordJournalEvent(.gap(
                at: ctx.updatedAt,
                source: .focus,
                reason: .excludedApp,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                appName: ctx.appName,
                summary: "Focused app is excluded from the Work Journal"
            ))
        } else if ctx.secureFieldActive {
            recordJournalEvent(.gap(
                at: ctx.updatedAt,
                source: .focus,
                reason: .secureField,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                appName: ctx.appName,
                summary: "Secure field focused; journal content hidden"
            ))
        } else {
            recordJournalEvent(JournalEvent(
                at: ctx.updatedAt,
                source: .focus,
                kind: .focus,
                sessionID: sessionID,
                objectiveID: activeObjectiveID,
                appName: ctx.appName,
                summary: "Focused app changed"
            ))
        }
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
        onComputerUseBoundary?(.sessionEnded, "Computer-use run stopped for a new session")
        endJournalCapture()
        lastJournalActivitySignature = nil
        lastJournalActivityAt = nil
        lastJournalFocusSignature = nil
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

    func revokeComputerUseApproval() {
        actions.revokeComputerUseApproval(on: self)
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
