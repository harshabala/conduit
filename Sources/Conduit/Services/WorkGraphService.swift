import Foundation

struct WorkGraphLoadError: Error, LocalizedError {
    let failures: [ObjectiveStoreError]

    var errorDescription: String? {
        failures.map { $0.localizedDescription }.joined(separator: " ")
    }
}

struct WorkGraphLoadResult {
    let objectives: [Objective]
    let sessions: [WorkSessionRecord]
    let activeID: String?
    let loadError: WorkGraphLoadError?
}

/// Work graph domain: objectives, plan steps, sessions, focus timeline.
/// Mutates AppModel `@Published` state via explicit `model` parameter (thin extraction, no ObservableObject).
final class WorkGraphService {
    let store: ObjectiveStoreProtocol
    let defaults: UserDefaults
    let continuityService: ContinuityService?
    let activeObjectiveKey = "conduit.active_objective_id"

    init(
        store: ObjectiveStoreProtocol = ObjectiveStore.shared,
        defaults: UserDefaults = .standard,
        continuityService: ContinuityService? = nil
    ) {
        self.store = store
        self.defaults = defaults
        self.continuityService = continuityService
    }

    func load() -> WorkGraphLoadResult {
        let objectiveResult = store.loadObjectives()
        let sessionResult = store.loadSessions()
        var failures: [ObjectiveStoreError] = []

        let objectives: [Objective]
        switch objectiveResult {
        case let .success(value):
            objectives = value
        case let .failure(error):
            objectives = []
            failures.append(error)
        }

        let sessions: [WorkSessionRecord]
        switch sessionResult {
        case let .success(value):
            sessions = value
        case let .failure(error):
            sessions = []
            failures.append(error)
        }

        var activeID: String?
        let persistedActiveID = defaults.string(forKey: activeObjectiveKey)
        if case .failure = objectiveResult {
            activeID = nil
        } else {
            activeID = persistedActiveID
            if let id = activeID {
                if let objective = objectives.first(where: { $0.id == id }) {
                    if objective.status == .completed || objective.status == .abandoned {
                        activeID = nil
                    }
                } else {
                    activeID = objectives.first {
                        $0.status != .completed && $0.status != .abandoned
                    }?.id
                }
            }

            if activeID != persistedActiveID {
                if let activeID {
                    defaults.set(activeID, forKey: activeObjectiveKey)
                } else {
                    defaults.removeObject(forKey: activeObjectiveKey)
                }
            }
        }

        return WorkGraphLoadResult(
            objectives: objectives,
            sessions: sessions,
            activeID: activeID,
            loadError: failures.isEmpty ? nil : WorkGraphLoadError(failures: failures)
        )
    }

    @discardableResult
    func persist(on model: AppModel) -> Bool {
        guard !model.localStatePersistenceBlocked else { return false }

        if let continuityService {
            let objectives = model.objectives
            let sessions = model.sessions
            let actions = model.actionLog
            let defaults = self.defaults
            let activeObjectiveKey = self.activeObjectiveKey
            continuityService.enqueuePersist(
                objectives: objectives,
                sessions: sessions,
                actions: actions,
                onError: { [weak model] error in
                    DispatchQueue.main.async {
                        model?.surfaceContinuityPersistenceFailure(error)
                    }
                },
                onSuccess: { [weak model] in
                    DispatchQueue.main.async {
                        guard let model else { return }
                        defaults.set(model.activeObjectiveID, forKey: activeObjectiveKey)
                        model.clearLocalStatePersistenceError()
                    }
                }
            )
            return true
        }

        switch store.saveObjectives(model.objectives) {
        case .success:
            break
        case let .failure(error):
            surfacePersistenceFailure(error, on: model)
            return false
        }

        switch store.saveSessions(model.sessions) {
        case .success:
            break
        case let .failure(error):
            surfacePersistenceFailure(error, on: model)
            return false
        }

        // Single write site for active-objective default, after both collections persist.
        defaults.set(model.activeObjectiveID, forKey: activeObjectiveKey)
        model.clearLocalStatePersistenceError()
        return true
    }

    private func surfacePersistenceFailure(_ error: ObjectiveStoreError, on model: AppModel) {
        model.surfaceLocalStatePersistenceFailure(error)
    }

    /// Resolve active objective, apply mutation, bump plan revision, persist.
    private func mutateActive(on model: AppModel, _ body: (inout Objective) -> Void) {
        guard let objID = model.activeObjectiveID,
              let oIdx = model.objectives.firstIndex(where: { $0.id == objID }) else { return }
        body(&model.objectives[oIdx])
        model.objectives[oIdx].plan.bumpRevision()
        persist(on: model)
    }

    @discardableResult
    func createObjective(on model: AppModel, title: String, outcome: String = "") -> Objective? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var obj = Objective.create(title: trimmed, outcome: outcome)
        obj.plan.markFirstInProgress()
        model.objectives.insert(obj, at: 0)
        resumeObjective(on: model, id: obj.id, persist: false)
        guard persist(on: model) else { return nil }
        model.newObjectiveTitle = ""
        model.newObjectiveOutcome = ""
        model.actionFeedback = "Objective: \(obj.title)"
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
        if persist {
            guard self.persist(on: model) else { return }
            model.actionFeedback = "Objective: \(model.objectives[idx].title)"
        }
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
        model.activeObjectiveID = nil
        persist(on: model)
    }

    func abandonActiveObjective(on model: AppModel) {
        guard let id = model.activeObjectiveID,
              let idx = model.objectives.firstIndex(where: { $0.id == id }) else { return }
        model.objectives[idx].status = .abandoned
        endCurrentSessionSummary(on: model, persist: false)
        model.activeObjectiveID = nil
        persist(on: model)
    }

    func updateStepStatus(on model: AppModel, stepID: String, status: PlanStepStatus) {
        // Pre-check step exists so we do not bump/persist on miss.
        guard let objID = model.activeObjectiveID,
              let oIdx = model.objectives.firstIndex(where: { $0.id == objID }),
              model.objectives[oIdx].plan.steps.contains(where: { $0.id == stepID }) else { return }
        mutateActive(on: model) { obj in
            guard let sIdx = obj.plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
            obj.plan.steps[sIdx].status = status
            // Ensure only one in-progress
            if status == .inProgress {
                for i in obj.plan.steps.indices where i != sIdx {
                    if obj.plan.steps[i].status == .inProgress {
                        obj.plan.steps[i].status = .pending
                    }
                }
            }
            // Auto-advance: if done, start next pending
            if status == .done {
                if let next = obj.plan.steps.firstIndex(where: { $0.status == .pending }) {
                    obj.plan.steps[next].status = .inProgress
                }
            }
            obj.lastActiveAt = Date()
        }
    }

    func regeneratePlan(on model: AppModel) {
        mutateActive(on: model) { obj in
            let title = obj.title
            obj.plan = WorkPlan.seedPlan(for: title)
            obj.plan.markFirstInProgress()
        }
    }

    func addCustomStep(on model: AppModel, _ description: String) {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutateActive(on: model) { obj in
            obj.plan.steps.append(
                PlanStep.make(description: trimmed, owner: .user, risk: .r1Prepare)
            )
        }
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
