import Foundation

enum LegacyContinuityMigrationError: Error, LocalizedError {
    case objectives(ObjectiveStoreError)
    case sessions(ObjectiveStoreError)
    case actions(ActionStoreError)
    case continuity(Error)

    var errorDescription: String? {
        switch self {
        case let .objectives(error):
            return "Couldn’t import legacy objectives: \(error.localizedDescription)"
        case let .sessions(error):
            return "Couldn’t import legacy sessions: \(error.localizedDescription)"
        case let .actions(error):
            return "Couldn’t import legacy actions: \(error.localizedDescription)"
        case let .continuity(error):
            return "Couldn’t commit local continuity history: \(error.localizedDescription)"
        }
    }
}

/// Imports the pre-SQLite JSON files once, without deleting or rewriting them.
/// The completion marker is committed in the same SQLite transaction as all rows.
final class LegacyContinuityMigrator {
    static let markerKey = "legacy_import_v1"
    static let markerValue = "complete"

    private let store: any ContinuityStore
    private let objectiveStore: ObjectiveStoreProtocol
    private let actionStore: ActionStoreProtocol

    init(
        store: any ContinuityStore,
        objectiveStore: ObjectiveStoreProtocol = ObjectiveStore.shared,
        actionStore: ActionStoreProtocol = ActionStore.shared
    ) {
        self.store = store
        self.objectiveStore = objectiveStore
        self.actionStore = actionStore
    }

    func runIfNeeded() async throws {
        let objectives: [Objective]
        switch objectiveStore.loadObjectives() {
        case let .success(value):
            objectives = value
        case let .failure(error):
            throw LegacyContinuityMigrationError.objectives(error)
        }

        let sessions: [WorkSessionRecord]
        switch objectiveStore.loadSessions() {
        case let .success(value):
            sessions = value
        case let .failure(error):
            throw LegacyContinuityMigrationError.sessions(error)
        }

        let actions: [ConduitAction]
        switch actionStore.load() {
        case let .success(value):
            actions = value
        case let .failure(error):
            throw LegacyContinuityMigrationError.actions(error)
        }

        let objectiveIDs = Set(objectives.map(\.id))
        do {
            try await store.transaction { transaction in
                if try transaction.metadataValue(for: Self.markerKey) == Self.markerValue {
                    return
                }
                for objective in objectives {
                    try transaction.upsert(objective)
                    try transaction.insert(
                        ContinuityEvent(
                            objectiveID: objective.id,
                            kind: .objectiveCreated,
                            timestamp: objective.createdAt,
                            source: .migration,
                            summary: "Imported legacy objective: \(objective.title)"
                        )
                    )
                }

                for session in sessions where objectiveIDs.contains(session.objectiveID) {
                    try transaction.upsert(
                        SessionSummary(
                            id: session.id,
                            objectiveID: session.objectiveID,
                            startedAt: session.startedAt,
                            endedAt: session.endedAt,
                            summary: session.summary.isEmpty ? session.outcomeSummary : session.summary
                        )
                    )
                    try transaction.insert(
                        ContinuityEvent(
                            objectiveID: session.objectiveID,
                            kind: .sessionStarted,
                            timestamp: session.startedAt,
                            source: .migration,
                            summary: "Imported legacy session (session.id)"
                        )
                    )
                }

                for action in actions {
                    var importedAction = action
                    if let objectiveID = importedAction.objectiveID,
                       !objectiveIDs.contains(objectiveID) {
                        importedAction.objectiveID = nil
                        importedAction.planStepID = nil
                    }
                    try transaction.upsert(importedAction)
                    try transaction.insert(
                        ApprovalRecord(
                            objectiveID: importedAction.objectiveID,
                            digest: importedAction.targetFingerprint,
                            actionKind: importedAction.kind.rawValue,
                            targetSummary: importedAction.title,
                            riskSummary: importedAction.risk.displayName,
                            requestedAt: importedAction.createdAt,
                            decidedAt: importedAction.decidedAt,
                            approved: importedAction.status == .approved || importedAction.status == .succeeded
                        )
                    )
                    if !importedAction.evidence.isEmpty || importedAction.errorMessage != nil {
                        try transaction.insert(
                            ActionEvidence(
                                actionID: importedAction.id,
                                objectiveID: importedAction.objectiveID,
                                outcome: importedAction.status.rawValue,
                                redactedSummary: importedAction.evidence.isEmpty
                                    ? (importedAction.errorMessage ?? "")
                                    : importedAction.evidence,
                                targetSummary: importedAction.title,
                                recordedAt: importedAction.completedAt ?? importedAction.createdAt
                            )
                        )
                    }
                }

                try transaction.setMetadataValue(Self.markerValue, for: Self.markerKey)
            }
        } catch {
            if let error = error as? LegacyContinuityMigrationError {
                throw error
            }
            throw LegacyContinuityMigrationError.continuity(error)
        }
    }
}
