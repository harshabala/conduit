import Foundation
import ConduitCore

/// Action propose / approve / reject / execute pipeline + computer-use consent gate.
/// Mutates AppModel `@Published` state via explicit `model` parameter.
final class ActionPipeline {
    let actionStore = ActionStore.shared
    /// AppModel wires this into the shared activity/journal projection.
    var onComputerUseEvent: ((ComputerUseRunEvent) -> Void)?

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
        let normalized = ConduitLog.redact(text)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.count <= limit { return normalized }
        return String(normalized.prefix(limit)) + "…"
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

    private func emitComputerUseEvent(
        on model: AppModel,
        action: ConduitAction,
        phase: ComputerUseRunPhase,
        summary: String,
        reason: ComputerUseRevocationReason? = nil
    ) {
        let parts = action.targetFingerprint.split(separator: "|", omittingEmptySubsequences: false)
        let promptHash = parts.count >= 4 ? String(parts[3]) : action.payload.text.map(Self.stablePromptHash)
        let targetApp = model.lastFocusContext.bundleID.isEmpty ? nil : model.lastFocusContext.appName
        onComputerUseEvent?(ComputerUseRunEvent(
            runID: "cu_" + action.id,
            phase: phase,
            sessionID: action.sessionID,
            objectiveID: action.objectiveID,
            promptHash: promptHash,
            targetApp: targetApp,
            summary: summary,
            revocationReason: reason
        ))
    }

    private func emitBlockedComputerUse(
        on model: AppModel,
        promptPreview: String,
        reason: ComputerUseRevocationReason,
        summary: String
    ) {
        let targetApp = model.lastFocusContext.bundleID.isEmpty ? nil : model.lastFocusContext.appName
        onComputerUseEvent?(ComputerUseRunEvent(
            runID: "cu_pending_" + Self.stablePromptHash(promptPreview),
            phase: .blocked,
            sessionID: model.sessionID,
            objectiveID: model.activeObjectiveID,
            promptHash: Self.stablePromptHash(promptPreview),
            targetApp: targetApp,
            summary: summary,
            revocationReason: reason
        ))
    }

    private func approvedTargetBundleID(on model: AppModel) -> String? {
        guard let actionID = model.computerUseApprovedActionID,
              let action = model.actionLog.first(where: { $0.id == actionID }) else { return nil }
        let parts = action.targetFingerprint.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 5 else { return nil }
        return String(parts[4])
    }

    private func currentTargetBundleID(on model: AppModel) -> String {
        model.lastFocusContext.bundleID.isEmpty ? "none" : model.lastFocusContext.bundleID
    }

    @discardableResult
    func proposeComputerUseApproval(
        on model: AppModel,
        promptPreview: String,
        originTab: RailTab = .chat
    ) -> ConduitAction {
        let preview = Self.truncatedCUPreview(promptPreview)
        let promptHash = Self.stablePromptHash(promptPreview)
        let targetBundleID = currentTargetBundleID(on: model)
        let fingerprint = [
            "computer_use",
            model.sessionID,
            originTab.rawValue,
            promptHash,
            targetBundleID
        ].joined(separator: "|")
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
            emitComputerUseEvent(
                on: model,
                action: model.actionLog[idx],
                phase: .previewed,
                summary: "Computer-use request preview updated"
            )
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
        emitComputerUseEvent(on: model, action: forced, phase: .requested, summary: "Computer-use approval requested")
        emitComputerUseEvent(on: model, action: forced, phase: .previewed, summary: "Computer-use request previewed")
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
        if let reason = ComputerUsePromptPolicy.hardBlockReason(for: promptPreview) {
            emitBlockedComputerUse(
                on: model,
                promptPreview: promptPreview,
                reason: reason,
                summary: "Computer use is hard-blocked for this action"
            )
            clearComputerUseBind(on: model)
            model.selectedTab = .actions
            return false
        }
        if !model.accessibilityTrusted {
            emitBlockedComputerUse(
                on: model,
                promptPreview: promptPreview,
                reason: .permissionUnavailable,
                summary: "Computer use requires Accessibility permission"
            )
            clearComputerUseBind(on: model)
            model.selectedTab = .actions
            return false
        }
        if model.lastFocusContext.bundleID.isEmpty {
            emitBlockedComputerUse(
                on: model,
                promptPreview: promptPreview,
                reason: .targetChanged,
                summary: "Computer use needs a focused target app"
            )
            clearComputerUseBind(on: model)
            model.selectedTab = .actions
            return false
        }
        if model.lastFocusContext.secureFieldActive {
            emitBlockedComputerUse(
                on: model,
                promptPreview: promptPreview,
                reason: .secureField,
                summary: "Computer use blocked while a secure field is focused"
            )
            clearComputerUseBind(on: model)
            model.selectedTab = .actions
            return false
        }
        if model.lastFocusContext.isTCCDialog {
            emitBlockedComputerUse(
                on: model,
                promptPreview: promptPreview,
                reason: .tccDialog,
                summary: "Computer use is blocked while a macOS privacy dialog is focused"
            )
            clearComputerUseBind(on: model)
            model.selectedTab = .actions
            return false
        }
        if model.lastFocusContext.isExcluded {
            emitBlockedComputerUse(
                on: model,
                promptPreview: promptPreview,
                reason: .excludedApp,
                summary: "Computer use blocked for an excluded app"
            )
            clearComputerUseBind(on: model)
            model.selectedTab = .actions
            return false
        }
        if model.computerUseApprovedForNextRun {
            if let approvedTarget = approvedTargetBundleID(on: model),
               approvedTarget != currentTargetBundleID(on: model) {
                if let actionID = model.computerUseApprovedActionID,
                   let action = model.actionLog.first(where: { $0.id == actionID }) {
                    emitComputerUseEvent(
                        on: model,
                        action: action,
                        phase: .cancelled,
                        summary: "Computer-use approval invalidated because the target app changed",
                        reason: .targetChanged
                    )
                }
                clearComputerUseBind(on: model)
            }
            // Bind: if we stored a prompt hash, current draft/prompt must still match.
            if model.computerUseApprovedForNextRun,
               let approvedHash = model.computerUseApprovedPromptHash,
               Self.stablePromptHash(promptPreview) != approvedHash {
                if let actionID = model.computerUseApprovedActionID,
                   let action = model.actionLog.first(where: { $0.id == actionID }) {
                    emitComputerUseEvent(
                        on: model,
                        action: action,
                        phase: .cancelled,
                        summary: "Computer-use approval invalidated because the prompt changed",
                        reason: .promptChanged
                    )
                }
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
        if let approvedTarget = approvedTargetBundleID(on: model),
           approvedTarget != currentTargetBundleID(on: model) {
            if let actionID = model.computerUseApprovedActionID,
               let action = model.actionLog.first(where: { $0.id == actionID }) {
                emitComputerUseEvent(
                    on: model,
                    action: action,
                    phase: .cancelled,
                    summary: "Computer-use approval invalidated because the target app changed",
                    reason: .targetChanged
                )
            }
            clearComputerUseBind(on: model)
            return false
        }
        if let approvedHash = model.computerUseApprovedPromptHash,
           Self.stablePromptHash(promptPreview) != approvedHash {
            if let actionID = model.computerUseApprovedActionID,
               let action = model.actionLog.first(where: { $0.id == actionID }) {
                emitComputerUseEvent(
                    on: model,
                    action: action,
                    phase: .cancelled,
                    summary: "Computer-use approval invalidated because the prompt changed",
                    reason: .promptChanged
                )
            }
            clearComputerUseBind(on: model)
            return false
        }
        let targetMatches = approvedTargetBundleID(on: model).map {
            $0 == currentTargetBundleID(on: model)
        } ?? true
        let promptMatches = model.computerUseApprovedPromptHash.map {
            Self.stablePromptHash(promptPreview) == $0
        } ?? true
        let safetyContext = ComputerUseSafetyContext(
            approvalBound: true,
                promptHashMatches: promptMatches,
                targetMatches: targetMatches,
                secureFieldActive: model.lastFocusContext.secureFieldActive,
                tccDialogActive: model.lastFocusContext.isTCCDialog,
                excludedApp: model.lastFocusContext.isExcluded,
                hardBlocked: ComputerUsePromptPolicy.hardBlockReason(for: promptPreview) != nil
            )
        if case let .blocked(reason) = ComputerUseSafety.evaluate(safetyContext) {
            if let actionID = model.computerUseApprovedActionID,
               let action = model.actionLog.first(where: { $0.id == actionID }) {
                emitComputerUseEvent(
                    on: model,
                    action: action,
                    phase: .cancelled,
                    summary: "Computer-use safety check blocked the run",
                    reason: reason
                )
            }
            clearComputerUseBind(on: model)
            return false
        }
        clearComputerUseBind(on: model)
        return true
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
            model.actionLog[idx].status = .approved
            model.actionLog[idx].decidedAt = Date()
            model.actionLog[idx].completedAt = nil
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
            emitComputerUseEvent(on: model, action: action, phase: .approved, summary: "Computer-use run approved")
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
        let wasCU = isComputerUseConsent(model.actionLog[idx])
        model.actionLog[idx].status = .cancelled
        model.actionLog[idx].decidedAt = Date()
        model.actionLog[idx].errorMessage = "Rejected by user"
        // Only clear one-shot when rejecting the action that granted it (not stacked/stale rows).
        if wasCU, model.computerUseApprovedActionID == id {
            clearComputerUseBind(on: model)
        }
        persist(on: model)
        if wasCU {
            emitComputerUseEvent(
                on: model,
                action: model.actionLog[idx],
                phase: .cancelled,
                summary: "Computer-use run rejected",
                reason: .userRejected
            )
        }
        model.actionFeedback = "Action cancelled"
    }

    /// Revokes the currently pending or one-shot approved computer-use grant.
    /// This never reaches ActionExecutor; it only clears the consent binding
    /// and leaves the normal redacted cancellation event in the audit trail.
    func revokeComputerUseApproval(on model: AppModel) {
        if let approvedID = model.computerUseApprovedActionID {
            rejectAction(on: model, id: approvedID)
            return
        }
        if let pending = model.actionLog.first(where: {
            isComputerUseConsent($0) && $0.status == .awaitingApproval
        }) {
            rejectAction(on: model, id: pending.id)
        }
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
        }
    }
}
