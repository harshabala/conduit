import CSQLite
import Foundation

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

actor SQLiteContinuityStore: ContinuityStore {
    static let currentSchemaVersion = 1

    private var database: OpaquePointer?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            throw ContinuityStoreError.openFailed(
                path: url.path,
                code: -1,
                message: error.localizedDescription
            )
        }

        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(url.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite did not return a handle"
            if let opened { sqlite3_close(opened) }
            throw ContinuityStoreError.openFailed(path: url.path, code: result, message: message)
        }
        self.database = opened

        do {
            try Self.execute(opened, sql: "PRAGMA foreign_keys = ON")
            try Self.execute(opened, sql: "PRAGMA journal_mode = WAL")
            try Self.execute(opened, sql: "PRAGMA synchronous = FULL")
            try Self.migrate(opened)
        } catch {
            sqlite3_close(opened)
            self.database = nil
            if let error = error as? ContinuityStoreError { throw error }
            throw ContinuityStoreError.migrationFailed(message: error.localizedDescription)
        }
    }

    deinit {
        if let database { sqlite3_close(database) }
    }

    func transaction(_ body: (ContinuityStoreTransaction) throws -> Void) throws {
        guard let database else { throw ContinuityStoreError.transactionFailed(message: "Database is closed") }
        try Self.execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
        let writer = SQLiteContinuityWriter(database: database, encoder: encoder)
        let transaction = ContinuityStoreTransaction(writer: writer)
        do {
            try body(transaction)
            transaction.close()
            try Self.execute(database, sql: "COMMIT TRANSACTION")
        } catch {
            transaction.close()
            try? Self.execute(database, sql: "ROLLBACK TRANSACTION")
            throw error
        }
    }

    func objectives() throws -> [Objective] {
        try decodeRecords(kind: .objective, objectiveID: nil, type: Objective.self)
    }

    func events(objectiveID: String) throws -> [ContinuityEvent] {
        try decodeRecords(kind: .continuityEvent, objectiveID: objectiveID, type: ContinuityEvent.self)
    }

    func contextSnapshots(objectiveID: String?) throws -> [ContextSnapshot] {
        try decodeRecords(kind: .contextSnapshot, objectiveID: objectiveID, type: ContextSnapshot.self)
    }

    func engineRuns(objectiveID: String?) throws -> [EngineRun] {
        try decodeRecords(kind: .engineRun, objectiveID: objectiveID, type: EngineRun.self)
    }

    func approvals(objectiveID: String?) throws -> [ApprovalRecord] {
        try decodeRecords(kind: .approvalRecord, objectiveID: objectiveID, type: ApprovalRecord.self)
    }

    func actionEvidence(objectiveID: String?) throws -> [ActionEvidence] {
        try decodeRecords(kind: .actionEvidence, objectiveID: objectiveID, type: ActionEvidence.self)
    }

    func sessionSummaries(objectiveID: String?) throws -> [SessionSummary] {
        try decodeRecords(kind: .sessionSummary, objectiveID: objectiveID, type: SessionSummary.self)
    }

    func integrityCheck() throws {
        guard let database else { throw ContinuityStoreError.integrityFailed(message: "Database is closed") }
        let statement = try Self.prepare(database, sql: "PRAGMA integrity_check")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw ContinuityStoreError.integrityFailed(message: "SQLite returned no integrity result")
        }
        let result = String(cString: value)
        guard result == "ok" else { throw ContinuityStoreError.integrityFailed(message: result) }
    }

    func compact(now: Date = Date()) throws {
        guard let database else { throw ContinuityStoreError.transactionFailed(message: "Database is closed") }
        try Self.execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
        do {
            let metadataCutoff = now.addingTimeInterval(-30 * 24 * 60 * 60).timeIntervalSince1970
            let snippetCutoff = now.addingTimeInterval(-7 * 24 * 60 * 60).timeIntervalSince1970
            let runCutoff = metadataCutoff
            try Self.execute(
                database,
                sql: "DELETE FROM continuity_records WHERE kind = ? AND created_at < ? AND instr(CAST(payload_json AS TEXT), '\"pinned\":true') = 0 AND instr(CAST(payload_json AS TEXT), '\"sensitivity\":\"metadata_only\"') > 0"
            ) { statement in
                try Self.bind(ContinuityRecordKind.contextSnapshot.rawValue, at: 1, to: statement)
                try Self.bind(metadataCutoff, at: 2, to: statement)
            }
            try Self.execute(
                database,
                sql: "DELETE FROM continuity_records WHERE kind = ? AND created_at < ?"
            ) { statement in
                try Self.bind(ContinuityRecordKind.engineRun.rawValue, at: 1, to: statement)
                try Self.bind(runCutoff, at: 2, to: statement)
            }
            try Self.execute(
                database,
                sql: "DELETE FROM continuity_records WHERE kind = ? AND created_at < ?"
            ) { statement in
                try Self.bind(ContinuityRecordKind.continuityEvent.rawValue, at: 1, to: statement)
                try Self.bind(metadataCutoff, at: 2, to: statement)
            }
            // Approved snippets are retained for seven days unless pinned. The
            // JSON predicate keeps the schema generic while preserving typed reads.
            try Self.execute(
                database,
                sql: "DELETE FROM continuity_records WHERE kind = ? AND created_at < ? AND instr(CAST(payload_json AS TEXT), '\"pinned\":true') = 0 AND instr(CAST(payload_json AS TEXT), '\"sensitivity\":\"user_approved_snippet\"') > 0"
            ) { statement in
                try Self.bind(ContinuityRecordKind.contextSnapshot.rawValue, at: 1, to: statement)
                try Self.bind(snippetCutoff, at: 2, to: statement)
            }
            try Self.execute(database, sql: "COMMIT TRANSACTION")
        } catch {
            try? Self.execute(database, sql: "ROLLBACK TRANSACTION")
            throw error
        }
    }

    func deleteObjective(id: String) throws {
        try transaction { try $0.deleteObjective(id: id) }
    }

    func deleteAllLocalHistory() throws {
        guard let database else { throw ContinuityStoreError.transactionFailed(message: "Database is closed") }
        try Self.execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
        do {
            try Self.execute(database, sql: "DELETE FROM continuity_records")
            try Self.execute(database, sql: "COMMIT TRANSACTION")
        } catch {
            try? Self.execute(database, sql: "ROLLBACK TRANSACTION")
            throw error
        }
        try Self.execute(database, sql: "PRAGMA wal_checkpoint(TRUNCATE)")
    }

    private func decodeRecords<T: Decodable>(
        kind: ContinuityRecordKind,
        objectiveID: String?,
        type: T.Type
    ) throws -> [T] {
        guard let database else { throw ContinuityStoreError.transactionFailed(message: "Database is closed") }
        let sql: String
        if objectiveID == nil {
            sql = "SELECT id, payload_json FROM continuity_records WHERE kind = ? AND objective_id IS NULL ORDER BY created_at ASC, id ASC"
        } else {
            sql = "SELECT id, payload_json FROM continuity_records WHERE kind = ? AND objective_id = ? ORDER BY created_at ASC, id ASC"
        }
        let statement = try Self.prepare(database, sql: sql)
        defer { sqlite3_finalize(statement) }
        try Self.bind(kind.rawValue, at: 1, to: statement)
        if let objectiveID { try Self.bind(objectiveID, at: 2, to: statement) }

        var values: [T] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else {
                throw Self.stepError(database, sql: sql, code: result)
            }
            guard let idPointer = sqlite3_column_text(statement, 0),
                  let blob = sqlite3_column_blob(statement, 1) else {
                throw ContinuityStoreError.decodeFailed(kind: kind.rawValue, id: "?", message: "Missing record columns")
            }
            let id = String(cString: idPointer)
            let length = Int(sqlite3_column_bytes(statement, 1))
            let data = Data(bytes: blob, count: length)
            do {
                values.append(try decoder.decode(T.self, from: data))
            } catch {
                throw ContinuityStoreError.decodeFailed(
                    kind: kind.rawValue,
                    id: id,
                    message: error.localizedDescription
                )
            }
        }
        return values
    }

    private static func migrate(_ database: OpaquePointer) throws {
        try execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
        do {
            try execute(database, sql: "CREATE TABLE IF NOT EXISTS schema_meta(version INTEGER NOT NULL)")
            let version = try schemaVersion(database)
            if let version, version < 0 || version > currentSchemaVersion {
                throw ContinuityStoreError.unsupportedSchema(version: Int(version))
            }
            try execute(
                database,
                sql: """
                CREATE TABLE IF NOT EXISTS continuity_records(
                  kind TEXT NOT NULL,
                  id TEXT NOT NULL,
                  objective_id TEXT,
                  created_at REAL NOT NULL,
                  payload_json BLOB NOT NULL,
                  PRIMARY KEY(kind, id)
                )
                """
            )
            try execute(
                database,
                sql: "CREATE INDEX IF NOT EXISTS continuity_records_objective_time ON continuity_records(objective_id, created_at, kind)"
            )
            if version == nil {
                try execute(database, sql: "INSERT INTO schema_meta(version) VALUES (?)") { statement in
                    try bind(Int32(currentSchemaVersion), at: 1, to: statement)
                }
            } else if let version, version < currentSchemaVersion {
                try execute(database, sql: "UPDATE schema_meta SET version = ?") { statement in
                    try bind(Int32(currentSchemaVersion), at: 1, to: statement)
                }
            }
            try execute(database, sql: "COMMIT TRANSACTION")
        } catch {
            try? execute(database, sql: "ROLLBACK TRANSACTION")
            if let error = error as? ContinuityStoreError { throw error }
            throw ContinuityStoreError.migrationFailed(message: error.localizedDescription)
        }
    }

    private static func schemaVersion(_ database: OpaquePointer) throws -> Int32? {
        let statement = try prepare(database, sql: "SELECT version FROM schema_meta ORDER BY rowid DESC LIMIT 1")
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw stepError(database, sql: "SELECT version FROM schema_meta", code: result)
        }
        return result == SQLITE_ROW ? sqlite3_column_int(statement, 0) : nil
    }

    fileprivate static func execute(
        _ database: OpaquePointer,
        sql: String,
        bind: ((OpaquePointer) throws -> Void)? = nil
    ) throws {
        let statement = try prepare(database, sql: sql)
        defer { sqlite3_finalize(statement) }
        try bind?(statement)
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw stepError(database, sql: sql, code: result) }
    }

    fileprivate static func prepare(_ database: OpaquePointer, sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw ContinuityStoreError.prepareFailed(
                sql: sql,
                message: String(cString: sqlite3_errmsg(database))
            )
        }
        return statement
    }

    fileprivate static func bind(_ value: String, at index: Int32, to statement: OpaquePointer) throws {
        let result = sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
        guard result == SQLITE_OK else {
            throw ContinuityStoreError.bindFailed(sql: "prepared statement", index: index, message: "SQLite code \(result)")
        }
    }

    fileprivate static func bind(_ value: Int32, at index: Int32, to statement: OpaquePointer) throws {
        let result = sqlite3_bind_int(statement, index, value)
        guard result == SQLITE_OK else {
            throw ContinuityStoreError.bindFailed(sql: "prepared statement", index: index, message: "SQLite code \(result)")
        }
    }

    fileprivate static func bind(_ value: Double, at index: Int32, to statement: OpaquePointer) throws {
        let result = sqlite3_bind_double(statement, index, value)
        guard result == SQLITE_OK else {
            throw ContinuityStoreError.bindFailed(sql: "prepared statement", index: index, message: "SQLite code \(result)")
        }
    }

    fileprivate static func stepError(_ database: OpaquePointer, sql: String, code: Int32) -> ContinuityStoreError {
        .stepFailed(sql: sql, code: code, message: String(cString: sqlite3_errmsg(database)))
    }
}

final class SQLiteContinuityWriter {
    private let database: OpaquePointer
    private let encoder: JSONEncoder
    private let lifecycleLock = NSLock()
    private var active = true

    init(database: OpaquePointer, encoder: JSONEncoder) {
        self.database = database
        self.encoder = encoder
    }

    func invalidate() {
        lifecycleLock.lock()
        active = false
        lifecycleLock.unlock()
    }

    private func withActive<T>(_ operation: () throws -> T) throws -> T {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        guard active else {
            throw ContinuityStoreError.transactionFailed(message: "Transaction is no longer active")
        }
        return try operation()
    }

    func upsert(_ objective: Objective) throws {
        try withActive {
            try write(
                kind: .objective,
                id: objective.id,
                objectiveID: nil,
                createdAt: objective.updatedAt,
                payload: objective,
                upsert: true
            )
        }
    }

    func insert(_ event: ContinuityEvent) throws {
        try withActive {
            try validateObjective(event.objectiveID)
            try write(kind: .continuityEvent, id: event.id.uuidString, objectiveID: event.objectiveID, createdAt: event.timestamp, payload: event)
        }
    }

    func insert(_ snapshot: ContextSnapshot) throws {
        try withActive {
            guard snapshot.sensitivity != .metadataOnly || snapshot.snippet == nil else {
                throw ContinuityStoreError.transactionFailed(message: "Metadata-only context cannot include a snippet")
            }
            if let objectiveID = snapshot.objectiveID { try validateObjective(objectiveID) }
            try write(kind: .contextSnapshot, id: snapshot.id.uuidString, objectiveID: snapshot.objectiveID, createdAt: snapshot.capturedAt, payload: snapshot)
        }
    }

    func insert(_ run: EngineRun) throws {
        try withActive {
            if let objectiveID = run.objectiveID { try validateObjective(objectiveID) }
            try write(kind: .engineRun, id: run.id.uuidString, objectiveID: run.objectiveID, createdAt: run.startedAt, payload: run)
        }
    }

    func insert(_ approval: ApprovalRecord) throws {
        try withActive {
            if let objectiveID = approval.objectiveID { try validateObjective(objectiveID) }
            try write(kind: .approvalRecord, id: approval.id.uuidString, objectiveID: approval.objectiveID, createdAt: approval.requestedAt, payload: approval)
        }
    }

    func insert(_ evidence: ActionEvidence) throws {
        try withActive {
            if let objectiveID = evidence.objectiveID { try validateObjective(objectiveID) }
            try write(kind: .actionEvidence, id: evidence.id.uuidString, objectiveID: evidence.objectiveID, createdAt: evidence.recordedAt, payload: evidence)
        }
    }

    func upsert(_ summary: SessionSummary) throws {
        try withActive {
            try validateObjective(summary.objectiveID)
            try write(kind: .sessionSummary, id: summary.id, objectiveID: summary.objectiveID, createdAt: summary.startedAt, payload: summary, upsert: true)
        }
    }

    func deleteObjective(id: String) throws {
        try withActive {
            try SQLiteContinuityStore.execute(database, sql: "DELETE FROM continuity_records WHERE objective_id = ? OR (kind = ? AND id = ?)") { statement in
                try SQLiteContinuityStore.bind(id, at: 1, to: statement)
                try SQLiteContinuityStore.bind(ContinuityRecordKind.objective.rawValue, at: 2, to: statement)
                try SQLiteContinuityStore.bind(id, at: 3, to: statement)
            }
        }
    }

    private func validateObjective(_ id: String) throws {
        let statement = try SQLiteContinuityStore.prepare(database, sql: "SELECT 1 FROM continuity_records WHERE kind = ? AND id = ? LIMIT 1")
        defer { sqlite3_finalize(statement) }
        try SQLiteContinuityStore.bind(ContinuityRecordKind.objective.rawValue, at: 1, to: statement)
        try SQLiteContinuityStore.bind(id, at: 2, to: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw SQLiteContinuityStore.stepError(database, sql: "SELECT objective", code: result)
        }
        guard result == SQLITE_ROW else {
            throw ContinuityStoreError.transactionFailed(message: "Objective \(id) does not exist")
        }
    }

    private func write<T: Encodable>(
        kind: ContinuityRecordKind,
        id: String,
        objectiveID: String?,
        createdAt: Date,
        payload: T,
        upsert: Bool = false
    ) throws {
        let data: Data
        do {
            data = try encoder.encode(payload)
        } catch {
            throw ContinuityStoreError.transactionFailed(message: "Couldn’t encode \(kind.rawValue)/\(id): \(error.localizedDescription)")
        }
        guard let json = String(data: data, encoding: .utf8) else {
            throw ContinuityStoreError.transactionFailed(message: "Couldn’t represent \(kind.rawValue)/\(id) as UTF-8")
        }
        let sql: String
        if upsert {
            sql = "INSERT INTO continuity_records(kind, id, objective_id, created_at, payload_json) VALUES (?, ?, ?, ?, ?) ON CONFLICT(kind, id) DO UPDATE SET objective_id = excluded.objective_id, created_at = excluded.created_at, payload_json = excluded.payload_json"
        } else {
            sql = "INSERT INTO continuity_records(kind, id, objective_id, created_at, payload_json) VALUES (?, ?, ?, ?, ?)"
        }
        let statement = try SQLiteContinuityStore.prepare(database, sql: sql)
        defer { sqlite3_finalize(statement) }
        try SQLiteContinuityStore.bind(kind.rawValue, at: 1, to: statement)
        try SQLiteContinuityStore.bind(id, at: 2, to: statement)
        if let objectiveID {
            try SQLiteContinuityStore.bind(objectiveID, at: 3, to: statement)
        } else {
            let result = sqlite3_bind_null(statement, 3)
            guard result == SQLITE_OK else {
                throw ContinuityStoreError.bindFailed(sql: sql, index: 3, message: "SQLite code \(result)")
            }
        }
        try SQLiteContinuityStore.bind(createdAt.timeIntervalSince1970, at: 4, to: statement)
        try SQLiteContinuityStore.bind(json, at: 5, to: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE else {
            throw SQLiteContinuityStore.stepError(database, sql: sql, code: result)
        }
    }
}
