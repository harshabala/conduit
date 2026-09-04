import Foundation

struct ContinuityLoadResult {
    let objectives: [Objective]
    let sessions: [WorkSessionRecord]
    let actions: [ConduitAction]
}

enum ContinuityServiceError: Error, LocalizedError {
    case unavailable
    case bootstrap(Error)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Continuity history is unavailable on this Mac."
        case let .bootstrap(error):
            return error.localizedDescription
        }
    }
}

/// The live persistence façade. All app-owned work mutations pass through this
/// service; JSON stores remain readable only for the one-time migration.
final class ContinuityService: @unchecked Sendable {
    let store: any ContinuityStore
    let migrator: LegacyContinuityMigrator

    private let pendingLock = NSLock()
    private var pendingWrite: Task<Void, Never>?

    init(
        store: any ContinuityStore,
        migrator: LegacyContinuityMigrator? = nil
    ) {
        self.store = store
        self.migrator = migrator ?? LegacyContinuityMigrator(store: store)
    }

    static func live() throws -> ContinuityService {
        let databaseURL = AppSupportJSON.rootURL.appendingPathComponent("continuity.sqlite")
        let store = try SQLiteContinuityStore(url: databaseURL)
        return ContinuityService(store: store)
    }

    func bootstrap() async throws -> ContinuityLoadResult {
        do {
            try await migrator.runIfNeeded()
            let objectives = try await store.objectives()
            var sessions: [WorkSessionRecord] = []
            var actionsByID: [String: ConduitAction] = [:]

            for objective in objectives {
                let summaries = try await store.sessionSummaries(objectiveID: objective.id)
                sessions.append(contentsOf: summaries.map(Self.session(from:)))
                let actions = try await store.actions(objectiveID: objective.id)
                for action in actions { actionsByID[action.id] = action }
            }

            for action in try await store.actions(objectiveID: nil) {
                actionsByID[action.id] = action
            }

            sessions.sort { $0.startedAt > $1.startedAt }
            let actions = actionsByID.values.sorted { $0.createdAt > $1.createdAt }
            return ContinuityLoadResult(objectives: objectives, sessions: sessions, actions: actions)
        } catch {
            throw ContinuityServiceError.bootstrap(error)
        }
    }

    func enqueuePersist(
        objectives: [Objective],
        sessions: [WorkSessionRecord],
        actions: [ConduitAction],
        onError: @escaping (Error) -> Void,
        onSuccess: @escaping () -> Void = {}
    ) {
        enqueue(onError: onError, onSuccess: onSuccess) { [store] in
            try await store.transaction { transaction in
                for objective in objectives { try transaction.upsert(objective) }
                for session in sessions {
                    guard objectives.contains(where: { $0.id == session.objectiveID }) else { continue }
                    try transaction.upsert(
                        SessionSummary(
                            id: session.id,
                            objectiveID: session.objectiveID,
                            startedAt: session.startedAt,
                            endedAt: session.endedAt,
                            summary: session.summary.isEmpty ? session.outcomeSummary : session.summary
                        )
                    )
                }
                for action in actions {
                    try transaction.upsert(action)
                }
            }
        }
    }

    func enqueueActions(_ actions: [ConduitAction], onError: @escaping (Error) -> Void) {
        enqueue(onError: onError) { [store] in
            try await store.transaction { transaction in
                for action in actions { try transaction.upsert(action) }
            }
        }
    }

    func enqueueEngineRun(_ run: EngineRun, onError: @escaping (Error) -> Void) {
        enqueue(onError: onError) { [store] in
            try await store.transaction { transaction in
                try transaction.upsert(run)
            }
        }
    }

    func enqueue(
        onError: @escaping (Error) -> Void,
        onSuccess: @escaping () -> Void = {},
        operation: @escaping () async throws -> Void
    ) {
        pendingLock.lock()
        let previous = pendingWrite
        let next = Task {
            await previous?.value
            do {
                try await operation()
                onSuccess()
            } catch {
                onError(error)
            }
        }
        pendingWrite = next
        pendingLock.unlock()
    }

    func flush() async {
        let pending = pendingWriteSnapshot()
        await pending?.value
    }

    private func pendingWriteSnapshot() -> Task<Void, Never>? {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return pendingWrite
    }

    private static func session(from summary: SessionSummary) -> WorkSessionRecord {
        WorkSessionRecord(
            id: summary.id,
            objectiveID: summary.objectiveID,
            startedAt: summary.startedAt,
            endedAt: summary.endedAt,
            summary: summary.summary,
            appTimeline: [],
            outcomeSummary: summary.summary
        )
    }
}
