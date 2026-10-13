import Foundation

enum ContinuityStoreError: Error, LocalizedError, Equatable {
    case openFailed(path: String, code: Int32, message: String)
    case migrationFailed(message: String)
    case prepareFailed(sql: String, message: String)
    case bindFailed(sql: String, index: Int32, message: String)
    case stepFailed(sql: String, code: Int32, message: String)
    case decodeFailed(kind: String, id: String, message: String)
    case integrityFailed(message: String)
    case transactionFailed(message: String)
    case unsupportedSchema(version: Int)

    var errorDescription: String? {
        switch self {
        case let .openFailed(path, code, message):
            return "Couldn’t open continuity history at \(path) (\(code)): \(message)"
        case let .migrationFailed(message):
            return "Couldn’t prepare continuity history: \(message)"
        case let .prepareFailed(_, message):
            return "Couldn’t prepare a continuity query: \(message)"
        case let .bindFailed(_, index, message):
            return "Couldn’t bind continuity value \(index): \(message)"
        case let .stepFailed(_, code, message):
            return "Continuity storage failed (\(code)): \(message)"
        case let .decodeFailed(kind, id, message):
            return "Couldn’t decode continuity record \(kind)/\(id): \(message)"
        case let .integrityFailed(message):
            return "Continuity history failed its integrity check: \(message)"
        case let .transactionFailed(message):
            return "Continuity transaction failed: \(message)"
        case let .unsupportedSchema(version):
            return "Continuity history schema \(version) is not supported by this app."
        }
    }
}

protocol ContinuityStore: Sendable {
    func transaction(_ body: (ContinuityStoreTransaction) throws -> Void) async throws
    func objectives() async throws -> [Objective]
    func events(objectiveID: String) async throws -> [ContinuityEvent]
    func contextSnapshots(objectiveID: String?) async throws -> [ContextSnapshot]
    func engineRuns(objectiveID: String?) async throws -> [EngineRun]
    func actions(objectiveID: String?) async throws -> [ConduitAction]
    func approvals(objectiveID: String?) async throws -> [ApprovalRecord]
    func actionEvidence(objectiveID: String?) async throws -> [ActionEvidence]
    func sessionSummaries(objectiveID: String?) async throws -> [SessionSummary]
    func metadataValue(for key: String) async throws -> String?
    func integrityCheck() async throws
    func compact(now: Date) async throws
    func deleteObjective(id: String) async throws
    func deleteAllLocalHistory() async throws
}

final class ContinuityStoreTransaction {
    fileprivate let writer: SQLiteContinuityWriter
    private let lock = NSLock()
    private var closed = false

    init(writer: SQLiteContinuityWriter) {
        self.writer = writer
    }

    func close() {
        lock.lock()
        closed = true
        lock.unlock()
        writer.invalidate()
    }

    private func requireOpen() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else {
            throw ContinuityStoreError.transactionFailed(message: "Transaction is no longer active")
        }
    }

    func upsert(_ objective: Objective) throws {
        try requireOpen()
        try writer.upsert(objective)
    }

    func insert(_ event: ContinuityEvent) throws {
        try requireOpen()
        try writer.insert(event)
    }

    func insert(_ snapshot: ContextSnapshot) throws {
        try requireOpen()
        try writer.insert(snapshot)
    }

    func insert(_ run: EngineRun) throws {
        try requireOpen()
        try writer.insert(run)
    }

    func upsert(_ run: EngineRun) throws {
        try requireOpen()
        try writer.upsert(run)
    }

    func upsert(_ action: ConduitAction) throws {
        try requireOpen()
        try writer.upsert(action)
    }

    func insert(_ approval: ApprovalRecord) throws {
        try requireOpen()
        try writer.insert(approval)
    }

    func insert(_ evidence: ActionEvidence) throws {
        try requireOpen()
        try writer.insert(evidence)
    }

    func upsert(_ summary: SessionSummary) throws {
        try requireOpen()
        try writer.upsert(summary)
    }

    func deleteObjective(id: String) throws {
        try requireOpen()
        try writer.deleteObjective(id: id)
    }

    func setMetadataValue(_ value: String, for key: String) throws {
        try requireOpen()
        try writer.setMetadataValue(value, for: key)
    }

    func metadataValue(for key: String) throws -> String? {
        try requireOpen()
        return try writer.metadataValue(for: key)
    }
}
