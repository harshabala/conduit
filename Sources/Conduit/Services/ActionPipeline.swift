import ConduitCore
import Foundation

/// Action propose / approve / reject / execute pipeline + computer-use consent gate.
/// Mutates AppModel `@Published` state via explicit `model` parameter.
final class ActionPipeline {
    let actionStore = ActionStore.shared

    /// Max characters of CU prompt preview written to action audit (detail + payload).
    private static let cuAuditPreviewLimit = 120

    func load() -> [ConduitAction] {
        var actions = actionStore.load()
        // One-shot soft migrate: legacy openApp rows with computer_use fingerprint → typed CU.
        var changed = false
        for i in actions.indices {
            if actions[i].kind == .openApp,
               actions[i].targetFingerprint.hasPrefix("computer_use|") {
                actions[i].kind = .computerUseConsent
                changed = true
            }
        }
        if changed {
            actionStore.save(actions)
        }
        return actions
    }

    func persist(on model: AppModel) {
        actionStore.save(model.actionLog)
    }

    // MARK: - Computer-use consent

    /// Stable non-crypto fingerprint of a prompt string (bind one-shot to approved text).
    static func stablePromptHash(_ text: String) -> String {
        var hash: UInt64 = 5381
        for byte in text.utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(byte)
        }
        return String(hash, radix: 16)
    }

    /// Truncate CU prompt for audit storage (do not persist multi-paragraph secrets).
    static func truncatedCUPreview(_ text: String) -> String {
        let limit = cuAuditPreviewLimit
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "…"
    }

    private func clearComputerUseBind(on model: AppModel) {
        model.computerUseApprovedForNextRun = false
        model.computerUseApprovedActionID = nil
        model.computerUseApprovedPromptHash = nil
    }

    /// Typed computer-use consent only (legacy openApp title/fp match removed).
    private func isComputerUseConsent(_ action: ConduitAction) -> Bool {
        action.kind == .computerUseConsent
    }

    @discardableResult
    func proposeComputerUseApproval(
        on model: AppModel,
        promptPreview: String,
        originTab: RailTab = .chat
    ) -> ConduitAction {
        let preview = Self.truncatedCUPreview(promptPreview)
        let promptHash = Self.stablePromptHash(promptPreview)
        let fingerprint = "computer_use|\(model.sessionID)|\(originTab.rawValue)|\(promptHash)"
        let detail = "One run only. Agent may control UI via Accessibility. Preview: \(preview)"

        // Stacking: reuse existing awaiting CU row — update preview/origin only.
        if let idx = model.actionLog.firstIndex(where: {
            isComputerUseConsent($0) && $0.status == .awaitingApproval
        }) {
            model.actionLog[idx].detail = detail
            model.actionLog[idx].payload = .computerUseConsent(
                promptPreview: preview,
                originTab: originTab.rawValue
            )
            model.actionLog[idx].targetFingerprint = fingerprint
            persist(on: model)
            return model.actionLog[idx]
        }

        let action = ConduitAction.propose(
            kind: .computerUseConsent,
            title: "Allow computer use (Hermes + CUA)",
            detail: detail,
            payload: .computerUseConsent(promptPreview: preview, originTab: originTab.rawValue),
            risk: .r3External,
            objectiveID: model.activeObjectiveID,
            planStepID: model.activeObjective?.plan.currentStep?.id,
            sessionID: model.sessionID,
            fingerprint: fingerprint
        )
        // Force awaiting approval + R3 (never auto-run)
        var forced = action
        forced.status = .awaitingApproval
        forced.risk = .r3External
        model.actionLog.insert(forced, at: 0)
        persist(on: model)
        return forced
    }

    /// Returns false if blocked waiting for CU approval (proposed action). true if OK to proceed.
    func requireComputerUseApprovalIfNeeded(
        on model: AppModel,
        wantCU: Bool,
        promptPreview: String,
        originTab: RailTab
    ) -> Bool {
        guard wantCU else { return true }
        if model.computerUseApprovedForNextRun {
            // Bind: if we stored a prompt hash, current draft/prompt must still match.
            if let approvedHash = model.computerUseApprovedPromptHash,
               Self.stablePromptHash(promptPreview) != approvedHash {
                clearComputerUseBind(on: model)
                // Fall through — re-propose with the new preview.
            } else {
                return true
            }
        }
        _ = proposeComputerUseApproval(on: model, promptPreview: promptPreview, originTab: originTab)
        model.selectedTab = .actions
        return false
    }

    /// Consumes one-shot CU approval when about to dispatch with computer use.
    /// Clears bind fields. If prompt hash mismatches, clears and returns false (caller should not enable CU).
    func consumeComputerUseApprovalIfNeeded(
        on model: AppModel,
        wantCU: Bool,
        promptPreview: String
    ) -> Bool {
        guard wantCU && model.computerUseApprovedForNextRun else { return false }
        if let approvedHash = model.computerUseApprovedPromptHash,
           Self.stablePromptHash(promptPreview) != approvedHash {
            clearComputerUseBind(on: model)
            return false
        }
        clearComputerUseBind(on: model)
        return true
    }

    // MARK: - Goal step approvals

    /// Turns a sidecar inbox approval into a normal action: same risk policy, same audit log.
    /// Returns nil when one is already pending for that step or the tier needs no approval here.
    @discardableResult
    func proposeGoalApproval(on model: AppModel, item: InboxItemDTO) -> ConduitAction? {
        let key = GoalApprovalKey.make(goalID: item.goalID, stepID: item.stepID, fingerprint: item.fingerprint)
        if model.actionLog.contains(where: { $0.targetFingerprint == key && $0.status == .awaitingApproval }) {
            return nil
        }
        guard let risk = RiskClass(rawValue: item.risk) else { return nil }
        let detail = "Goal: \(item.goalTitle). Reads: \(item.reads.joined(separator: ", ").nonEmptyOr("nothing")). "
            + "Writes: \(item.writes.joined(separator: ", ").nonEmptyOr("nothing"))."
        let action = ConduitAction.propose(
            kind: .goalStep,
            title: item.stepTitle,
            detail: detail,
            payload: .text(item.stepTitle),
            risk: risk,
            objectiveID: nil,
            planStepID: nil,
            sessionID: model.sessionID,
            fingerprint: key
        )
        // Only tiers the policy holds for approval become a card; anything else is not ours to run.
        guard action.status == .awaitingApproval else { return nil }
        model.actionLog.insert(action, at: 0)
        persist(on: model)
        return action
    }

    /// Consent request for one browser; approving it (in the normal approval flow) is the only way consent is granted.
    @discardableResult
    func proposeBrowserConsent(on model: AppModel, browser: BrowserKind) -> ConduitAction? {
        let key = "browser|\(browser.rawValue)"
        if model.actionLog.contains(where: { $0.targetFingerprint == key && $0.status == .awaitingApproval }) { return nil }
        let action = ConduitAction.propose(
            kind: .browserConsent,
            title: "Allow reading \(browser.displayName) tabs",
            detail: "Conduit may read tab titles and web addresses of \(browser.displayName) when you ask. "
                + "Private windows and excluded sites are skipped. Page text stays off unless you turn it on.",
            payload: .text(browser.displayName),
            risk: .r3External,
            objectiveID: nil, planStepID: nil, sessionID: model.sessionID, fingerprint: key
        )
        model.actionLog.insert(action, at: 0)
        persist(on: model)
        model.selectedTab = .actions
        return action
    }

    /// Audit row for one read: counts only, never titles, URLs or page text.
    func recordTabRead(on model: AppModel, summary: String, risk: RiskClass = .r1Prepare) {
        var a = ConduitAction.propose(
            kind: .readBrowserTabs, title: "Read browser tabs", detail: summary, payload: .text(""),
            risk: risk, objectiveID: nil, planStepID: nil, sessionID: model.sessionID, fingerprint: "tabs-read"
        )
        a.status = .succeeded
        a.completedAt = Date()
        a.evidence = summary
        model.actionLog.insert(a, at: 0)
        persist(on: model)
    }

    private func decideGoalStep(on model: AppModel, index idx: Int, approve: Bool) {
        let action = model.actionLog[idx]
        model.actionLog[idx].decidedAt = Date()
        if approve {
            model.actionLog[idx].status = .succeeded
            model.actionLog[idx].completedAt = Date()
            model.actionLog[idx].evidence = "Owner approved this goal step; the runtime runs it"
        } else {
            model.actionLog[idx].status = .cancelled
            model.actionLog[idx].errorMessage = "Rejected by user"
        }
        persist(on: model)
        model.sendGoalDecision(actionID: action.id, key: action.targetFingerprint, approve: approve)
    }

    // MARK: - Propose / approve / reject / execute

    @discardableResult
    func proposeAction(
        on model: AppModel,
        kind: ActionKind,
        title: String,
        detail: String,
        payload: ActionPayload,
        risk: RiskClass? = nil
    ) -> ConduitAction {
        let fp = ActionExecutor.fingerprint(kind: kind, payload: payload, focus: model.lastFocusContext)
        let action = ConduitAction.propose(
            kind: kind,
            title: title,
            detail: detail,
            payload: payload,
            risk: risk,
            objectiveID: model.activeObjectiveID,
            planStepID: model.activeObjective?.plan.currentStep?.id,
            sessionID: model.sessionID,
            fingerprint: fp
        )
        model.actionLog.insert(action, at: 0)
        persist(on: model)

        if action.status == .blocked {
            model.actionFeedback = action.errorMessage ?? "Action blocked"
            return action
        }

        if action.status == .approved {
            Task { await executeAction(on: model, id: action.id) }
        } else {
            model.actionFeedback = "Approval needed: \(action.title)"
        }
        return action
    }

    func approveAction(on model: AppModel, id: String) {
        guard let idx = model.actionLog.firstIndex(where: { $0.id == id }) else { return }

        // Computer-use consent (typed or legacy openApp placeholder) — one-shot flag only; never ActionExecutor
        if isComputerUseConsent(model.actionLog[idx]) {
            let action = model.actionLog[idx]
            model.actionLog[idx].status = .succeeded
            model.actionLog[idx].decidedAt = Date()
            model.actionLog[idx].completedAt = Date()
            model.actionLog[idx].evidence = "User approved one Hermes computer-use run"
            model.computerUseApprovedForNextRun = true
            model.computerUseApprovedActionID = action.id
            // Prefer full-prompt hash from fingerprint (4th segment); fall back to redacted payload text.
            let fpParts = action.targetFingerprint.split(separator: "|", omittingEmptySubsequences: false)
            if fpParts.count >= 4, !fpParts[3].isEmpty {
                model.computerUseApprovedPromptHash = String(fpParts[3])
            } else {
                model.computerUseApprovedPromptHash = Self.stablePromptHash(action.payload.text ?? "")
            }
            model.actionFeedback = "Computer use approved — send your message now"
            if let raw = action.payload.originTab,
               let tab = RailTab(rawValue: raw) {
                model.selectedTab = tab
            } else {
                model.selectedTab = .chat
            }
            persist(on: model)
            return
        }

        if model.actionLog[idx].kind == .browserConsent {
            guard model.actionLog[idx].status == .awaitingApproval else { return }
            model.actionLog[idx].status = .succeeded
            model.actionLog[idx].decidedAt = Date()
            model.actionLog[idx].completedAt = Date()
            model.actionLog[idx].evidence = "Owner allowed Conduit to read tabs of this browser"
            if let raw = model.actionLog[idx].targetFingerprint.split(separator: "|").last,
               let browser = BrowserKind(rawValue: String(raw)) {
                model.grantTabConsent(browser)
            }
            persist(on: model)
            return
        }
        if model.actionLog[idx].kind == .goalStep {
            guard model.actionLog[idx].status == .awaitingApproval else { return }
            decideGoalStep(on: model, index: idx, approve: true)
            return
        }

        // Invalidate if focus/target fingerprint changed for insert-text
        let currentFP = ActionExecutor.fingerprint(
            kind: model.actionLog[idx].kind,
            payload: model.actionLog[idx].payload,
            focus: model.lastFocusContext
        )
        if model.actionLog[idx].kind == .insertTextFrontApp,
           currentFP != model.actionLog[idx].targetFingerprint {
            model.actionLog[idx].status = .cancelled
            model.actionLog[idx].errorMessage = "Target changed since proposal — re-propose the action"
            model.actionLog[idx].decidedAt = Date()
            persist(on: model)
            model.actionFeedback = "Approval invalidated (target changed)"
            return
        }
        model.actionLog[idx].status = .approved
        model.actionLog[idx].decidedAt = Date()
        persist(on: model)
        Task { await executeAction(on: model, id: id) }
    }

    func rejectAction(on model: AppModel, id: String) {
        guard let idx = model.actionLog.firstIndex(where: { $0.id == id }) else { return }
        if model.actionLog[idx].kind == .goalStep {
            guard model.actionLog[idx].status == .awaitingApproval else { return }
            decideGoalStep(on: model, index: idx, approve: false)
            return
        }
        let wasCU = isComputerUseConsent(model.actionLog[idx])
        model.actionLog[idx].status = .cancelled
        model.actionLog[idx].decidedAt = Date()
        model.actionLog[idx].errorMessage = "Rejected by user"
        // Only clear one-shot when rejecting the action that granted it (not stacked/stale rows).
        if wasCU, model.computerUseApprovedActionID == id {
            clearComputerUseBind(on: model)
        }
        persist(on: model)
        model.actionFeedback = "Action cancelled"
    }

    func executeAction(on model: AppModel, id: String) async {
        let snapshot: ConduitAction? = await MainActor.run {
            guard let idx = model.actionLog.firstIndex(where: { $0.id == id }) else { return nil }
            // App-wide lock: only one execute in flight (M1)
            if model.isExecutingAction { return nil }
            // Only .approved → .executing; re-entry when already .executing is a no-op
            if model.actionLog[idx].status == .executing { return nil }
            guard model.actionLog[idx].status == .approved else { return nil }
            model.actionLog[idx].status = .executing
            model.isExecutingAction = true
            model.actionFeedback = "Running: \(model.actionLog[idx].title)"
            return model.actionLog[idx]
        }
        guard let snapshot else { return }

        do {
            let evidence = try await ActionExecutor.run(snapshot)
            await MainActor.run {
                if let i = model.actionLog.firstIndex(where: { $0.id == id }) {
                    model.actionLog[i].status = .succeeded
                    model.actionLog[i].evidence = evidence
                    model.actionLog[i].completedAt = Date()
                    model.workGraph.attachEvidenceToPlan(on: model, action: model.actionLog[i])
                }
                model.actionFeedback = evidence
                model.isExecutingAction = false
                // Success may attach evidence to plan steps (objectives + actions).
                model.persistAllLocalState()
            }
        } catch {
            await MainActor.run {
                if let i = model.actionLog.firstIndex(where: { $0.id == id }) {
                    model.actionLog[i].status = .failed
                    model.actionLog[i].errorMessage = error.localizedDescription
                    model.actionLog[i].completedAt = Date()
                    model.actionLog[i].evidence =
                        "Failed — manual fallback: \(manualFallback(for: model.actionLog[i])). Error: \(error.localizedDescription)"
                }
                model.actionFeedback = error.localizedDescription
                model.isExecutingAction = false
                persist(on: model)
            }
        }
    }

    func manualFallback(for action: ConduitAction) -> String {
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
        case .browserConsent, .readBrowserTabs:
            return "Open the browser and look at the tabs yourself"
        case .goalStep:
            return "Open the goal folder and do the step yourself"
        }
    }
}

private extension String {
    func nonEmptyOr(_ fallback: String) -> String { isEmpty ? fallback : self }
}
