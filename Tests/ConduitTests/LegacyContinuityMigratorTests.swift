import Foundation
import XCTest
@testable import Conduit

final class LegacyContinuityMigratorTests: XCTestCase {
    private var temporaryDirectories: [URL] = []

    override func tearDown() {
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories.removeAll()
        super.tearDown()
    }

    func testMigrationIsIdempotentAndKeepsLegacySourcesReadable() async throws {
        let url = try temporaryDatabaseURL()
        let objective = Objective.create(title: "Imported objective")
        let session = WorkSessionRecord.start(objectiveID: objective.id, sessionID: "session-1")
        let action = ConduitAction.propose(
            kind: .copyToClipboard,
            title: "Imported action",
            detail: "Legacy action",
            payload: .text("redacted preview"),
            objectiveID: objective.id,
            planStepID: nil,
            sessionID: session.id,
            fingerprint: "legacy-fingerprint"
        )
        let objectiveStore = MigratorObjectiveStore(objectives: [objective], sessions: [session])
        let actionStore = MigratorActionStore(actions: [action])
        let store = try SQLiteContinuityStore(url: url)
        let migrator = LegacyContinuityMigrator(
            store: store,
            objectiveStore: objectiveStore,
            actionStore: actionStore
        )

        try await migrator.runIfNeeded()
        try await migrator.runIfNeeded()

        let objectives = try await store.objectives()
        let marker = try await store.metadataValue(for: LegacyContinuityMigrator.markerKey)
        let actions = try await store.actions(objectiveID: objective.id)
        XCTAssertEqual(objectives, [objective])
        XCTAssertEqual(marker, "complete")
        XCTAssertEqual(actions, [action])
        XCTAssertEqual(objectiveStore.objectiveLoads, 1)
        XCTAssertEqual(actionStore.loads, 1)
    }

    func testDanglingLegacyReferencesDoNotAbortValidImport() async throws {
        let objective = Objective.create(title: "Valid objective")
        let danglingSession = WorkSessionRecord.start(objectiveID: "missing", sessionID: "dangling-session")
        var danglingAction = ConduitAction.propose(
            kind: .openURL,
            title: "Dangling action",
            detail: "Should remain recoverable",
            payload: .url("https://example.com"),
            objectiveID: "missing",
            planStepID: "missing-step",
            sessionID: "session",
            fingerprint: "dangling"
        )
        danglingAction.status = .failed
        let store = try SQLiteContinuityStore(url: try temporaryDatabaseURL())
        let migrator = LegacyContinuityMigrator(
            store: store,
            objectiveStore: MigratorObjectiveStore(objectives: [objective], sessions: [danglingSession]),
            actionStore: MigratorActionStore(actions: [danglingAction])
        )

        try await migrator.runIfNeeded()

        let objectives = try await store.objectives()
        let actions = try await store.actions(objectiveID: nil)
        let summaries = try await store.sessionSummaries(objectiveID: objective.id)
        XCTAssertEqual(objectives, [objective])
        XCTAssertEqual(actions.count, 1)
        XCTAssertNil(actions.first?.objectiveID)
        XCTAssertTrue(summaries.isEmpty)
    }

    private func temporaryDatabaseURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConduitMigration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryDirectories.append(directory)
        return directory.appendingPathComponent("continuity.sqlite")
    }
}

private final class MigratorObjectiveStore: ObjectiveStoreProtocol {
    let objectives: [Objective]
    let sessions: [WorkSessionRecord]
    private(set) var objectiveLoads = 0
    private(set) var sessionLoads = 0

    init(objectives: [Objective], sessions: [WorkSessionRecord]) {
        self.objectives = objectives
        self.sessions = sessions
    }

    func loadObjectives() -> Result<[Objective], ObjectiveStoreError> {
        objectiveLoads += 1
        return .success(objectives)
    }

    func saveObjectives(_ items: [Objective]) -> Result<Void, ObjectiveStoreError> {
        .success(())
    }

    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError> {
        sessionLoads += 1
        return .success(sessions)
    }

    func saveSessions(_ items: [WorkSessionRecord]) -> Result<Void, ObjectiveStoreError> {
        .success(())
    }
}

private final class MigratorActionStore: ActionStoreProtocol {
    let actions: [ConduitAction]
    private(set) var loads = 0

    init(actions: [ConduitAction]) {
        self.actions = actions
    }

    func load() -> Result<[ConduitAction], ActionStoreError> {
        loads += 1
        return .success(actions)
    }

    func save(_ actions: [ConduitAction]) -> Result<Void, ActionStoreError> {
        .success(())
    }
}
