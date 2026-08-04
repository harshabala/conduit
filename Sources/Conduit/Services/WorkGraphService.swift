import Foundation

/// Work graph domain: objectives, plan steps, sessions, focus timeline.
/// Mutates AppModel `@Published` state via explicit `model` parameter (thin extraction, no ObservableObject).
final class WorkGraphService {
    let store = ObjectiveStore.shared
    let defaults = UserDefaults.standard
    let activeObjectiveKey = "conduit.active_objective_id"

    func load() -> (objectives: [Objective], sessions: [WorkSessionRecord], activeID: String?) {
        let objectives = store.loadObjectives()
        let sessions = store.loadSessions()
        var activeID = defaults.string(forKey: activeObjectiveKey)
        if let id = activeID, !objectives.contains(where: { $0.id == id }) {
            activeID = objectives.first?.id
        }
        return (objectives, sessions, activeID)
    }

    func persist(on model: AppModel) {
        store.saveObjectives(model.objectives)
        store.saveSessions(model.sessions)
        defaults.set(model.activeObjectiveID, forKey: activeObjectiveKey)
    }

    @discardableResult
    func createObjective(on model: AppModel, title: String, outcome: String = "") -> Objective? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var obj = Objective.create(title: trimmed, outcome: outcome)
        obj.plan.markFirstInProgress()
        model.objectives.insert(obj, at: 0)
        resumeObjective(on: model, id: obj.id, persist: false)
        model.newObjectiveTitle = ""
        model.newObjectiveOutcome = ""
        persist(on: model)
        return obj
    }

    func resumeObjective(on model: AppModel, id: String, persist: Bool = true) {
        guard let idx = model.objectives.firstIndex(where: { $0.id == id }) else { return }
        model.activeObjectiveID = id
        model.objectives[idx].lastActiveAt = Date()
        if model.objectives[idx].status == .draft || model.objectives[idx].status == .archived {
            model.objectives[idx].status = .active
        }
        linkSessionToObjective(on: model, objectiveID: id, persist: false)
        defaults.set(id, forKey: activeObjectiveKey)
        if persist {
            self.persist(on: model)
        }
        model.actionFeedback = "Objective: \(model.objectives[idx].title)"
    }

    func completeActiveObjective(on model: AppModel) {
        guard let id = model.activeObjectiveID,
              let idx = model.objectives.firstIndex(where: { $0.id == id }) else { return }
        model.objectives[idx].status = .completed
        model.objectives[idx].lastActiveAt = Date()
        for i in model.objectives[idx].plan.steps.indices {
            if model.objectives[idx].plan.steps[i].status == .pending
                || model.objectives[idx].plan.steps[i].status == .inProgress {
                model.objectives[idx].plan.steps[i].status = .skipped
            }
        }
        model.objectives[idx].plan.bumpRevision()
        endCurrentSessionSummary(on: model, persist: false)
        persist(on: model)
    }

    func abandonActiveObjective(on model: AppModel) {
        guard let id = model.activeObjectiveID,
              let idx = model.objectives.firstIndex(where: { $0.id == id }) else { return }
        model.objectives[idx].status = .abandoned
        endCurrentSessionSummary(on: model, persist: false)
        persist(on: model)
    }

    func updateStepStatus(on model: AppModel, stepID: String, status: PlanStepStatus) {
        guard let objID = model.activeObjectiveID,
              let oIdx = model.objectives.firstIndex(where: { $0.id == objID }),
              let sIdx = model.objectives[oIdx].plan.steps.firstIndex(where: { $0.id == stepID }) else { return }

        model.objectives[oIdx].plan.steps[sIdx].status = status
        // Ensure only one in-progress
        if status == .inProgress {
            for i in model.objectives[oIdx].plan.steps.indices where i != sIdx {
                if model.objectives[oIdx].plan.steps[i].status == .inProgress {
                    model.objectives[oIdx].plan.steps[i].status = .pending
                }
            }
        }
        // Auto-advance: if done, start next pending
        if status == .done {
            if let next = model.objectives[oIdx].plan.steps.firstIndex(where: { $0.status == .pending }) {
                model.objectives[oIdx].plan.steps[next].status = .inProgress
            }
        }
        model.objectives[oIdx].plan.bumpRevision()
        model.objectives[oIdx].lastActiveAt = Date()
        persist(on: model)
    }

    func regeneratePlan(on model: AppModel) {
        guard let objID = model.activeObjectiveID,
              let oIdx = model.objectives.firstIndex(where: { $0.id == objID }) else { return }
        let title = model.objectives[oIdx].title
        model.objectives[oIdx].plan = WorkPlan.seedPlan(for: title)
        model.objectives[oIdx].plan.markFirstInProgress()
        model.objectives[oIdx].plan.bumpRevision()
        persist(on: model)
    }

    func addCustomStep(on model: AppModel, _ description: String) {
        guard let objID = model.activeObjectiveID,
              let oIdx = model.objectives.firstIndex(where: { $0.id == objID }) else { return }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.objectives[oIdx].plan.steps.append(
            PlanStep.make(description: trimmed, owner: .user, risk: .r1Prepare)
        )
        model.objectives[oIdx].plan.bumpRevision()
        persist(on: model)
    }

    func linkSessionToObjective(on model: AppModel, objectiveID: String, persist: Bool = true) {
        if let sIdx = model.sessions.firstIndex(where: { $0.id == model.sessionID }) {
            model.sessions[sIdx].objectiveID = objectiveID
        } else {
            model.sessions.insert(
                WorkSessionRecord.start(objectiveID: objectiveID, sessionID: model.sessionID),
                at: 0
            )
        }
        if let oIdx = model.objectives.firstIndex(where: { $0.id == objectiveID }) {
            if !model.objectives[oIdx].sessionIDs.contains(model.sessionID) {
                model.objectives[oIdx].sessionIDs.append(model.sessionID)
            }
        }
        if persist {
            self.persist(on: model)
        }
    }

    func recordFocusEvent(on model: AppModel, _ ctx: FocusedAppContext) {
        guard !model.sensingPaused, !ctx.bundleID.isEmpty else { return }
        guard let sIdx = model.sessions.firstIndex(where: { $0.id == model.sessionID }) else { return }
        let last = model.sessions[sIdx].appTimeline.last
        // Debounce identical focus
        if last?.bundleID == ctx.bundleID && last?.windowTitle == ctx.windowTitle { return }
        let event = AppFocusEvent(
            bundleID: ctx.bundleID,
            appName: ctx.appName,
            windowTitle: ctx.windowTitle,
            secureFieldActive: ctx.secureFieldActive
        )
        model.sessions[sIdx].appTimeline.append(event)
        // Cap timeline
        if model.sessions[sIdx].appTimeline.count > 200 {
            model.sessions[sIdx].appTimeline.removeFirst(model.sessions[sIdx].appTimeline.count - 200)
        }
        if let objID = model.activeObjectiveID,
           let oIdx = model.objectives.firstIndex(where: { $0.id == objID }),
           !ctx.isExcluded,
           !model.objectives[oIdx].relatedApps.contains(ctx.bundleID) {
            model.objectives[oIdx].relatedApps.append(ctx.bundleID)
        }
        // Soft persist occasionally
        if model.sessions[sIdx].appTimeline.count % 5 == 0 {
            persist(on: model)
        }
    }

    func endCurrentSessionSummary(on model: AppModel, persist: Bool = true) {
        guard let sIdx = model.sessions.firstIndex(where: { $0.id == model.sessionID }) else { return }
        model.sessions[sIdx].endedAt = Date()
        let objTitle = model.activeObjective?.title ?? "No objective"
        let done = model.activeObjective?.plan.completedCount ?? 0
        let total = model.activeObjective?.plan.steps.count ?? 0
        let apps = Set(model.sessions[sIdx].appTimeline.map(\.appName)).sorted().joined(separator: ", ")
        model.sessions[sIdx].outcomeSummary =
            "Objective: \(objTitle). Plan \(done)/\(total) steps done. Apps: \(apps.isEmpty ? "—" : apps)."
        model.sessions[sIdx].summary = model.sessions[sIdx].outcomeSummary
        if persist {
            self.persist(on: model)
        }
    }

    /// Attach successful action evidence onto the linked plan step (if any).
    func attachEvidenceToPlan(on model: AppModel, action: ConduitAction) {
        guard let objID = action.objectiveID,
              let stepID = action.planStepID,
              let oIdx = model.objectives.firstIndex(where: { $0.id == objID }),
              let sIdx = model.objectives[oIdx].plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        let note = "[\(action.kind.displayName)] \(action.evidence)"
        let existing = model.objectives[oIdx].plan.steps[sIdx].evidence
        model.objectives[oIdx].plan.steps[sIdx].evidence = existing.isEmpty ? note : existing + "\n" + note
        model.objectives[oIdx].plan.bumpRevision()
    }
}
