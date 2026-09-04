import Foundation
import XCTest
@testable import Conduit

final class ContinuityStoreTests: XCTestCase {
    private var temporaryDirectories: [URL] = []

    override func tearDown() {
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories.removeAll()
        super.tearDown()
    }

    func testSchemaPersistsRecordsAndOrdersEventsChronologically() async throws {
        let url = try temporaryDatabaseURL()
        let objective = Objective.create(title: "Ship the continuity engine")
        let later = ContinuityEvent(
            objectiveID: objective.id,
            kind: .objectiveUpdated,
            timestamp: Date(timeIntervalSince1970: 20),
            source: .user,
            summary: "Later"
        )
        let earlier = ContinuityEvent(
            objectiveID: objective.id,
            kind: .objectiveCreated,
            timestamp: Date(timeIntervalSince1970: 10),
            source: .system,
            summary: "Earlier"
        )

        let store = try SQLiteContinuityStore(url: url)
        try await store.transaction { transaction in
            try transaction.upsert(objective)
            try transaction.insert(later)
            try transaction.insert(earlier)
        }
        try await store.integrityCheck()

        let reopened = try SQLiteContinuityStore(url: url)
        let reopenedObjectives = try await reopened.objectives()
        let reopenedEvents = try await reopened.events(objectiveID: objective.id)
        XCTAssertEqual(reopenedObjectives, [objective])
        XCTAssertEqual(reopenedEvents.map(\.summary), ["Earlier", "Later"])
    }

    func testTransactionRollsBackEveryRecordWhenOneWriteFails() async throws {
        let store = try SQLiteContinuityStore(url: try temporaryDatabaseURL())
        let objective = Objective.create(title: "Rollback this write")
        let invalidEvent = ContinuityEvent(
            objectiveID: "missing-objective",
            kind: .objectiveUpdated,
            source: .system,
            summary: "Should not persist"
        )

        do {
            try await store.transaction { transaction in
                try transaction.upsert(objective)
                try transaction.insert(invalidEvent)
            }
            XCTFail("The invalid event should roll back the transaction")
        } catch {
            XCTAssertFalse(String(describing: error).isEmpty)
        }

        let objectives = try await store.objectives()
        let events = try await store.events(objectiveID: objective.id)
        XCTAssertTrue(objectives.isEmpty)
        XCTAssertTrue(events.isEmpty)
    }

    func testObjectiveDeletionRemovesOwnedRecordsButKeepsOtherObjectives() async throws {
        let store = try SQLiteContinuityStore(url: try temporaryDatabaseURL())
        let first = Objective.create(title: "First")
        let second = Objective.create(title: "Second")
        let firstEvent = ContinuityEvent(
            objectiveID: first.id,
            kind: .objectiveCreated,
            source: .system,
            summary: "First event"
        )
        let secondEvent = ContinuityEvent(
            objectiveID: second.id,
            kind: .objectiveCreated,
            source: .system,
            summary: "Second event"
        )

        try await store.transaction { transaction in
            try transaction.upsert(first)
            try transaction.upsert(second)
            try transaction.insert(firstEvent)
            try transaction.insert(secondEvent)
        }
        try await store.deleteObjective(id: first.id)

        let objectives = try await store.objectives()
        let firstEvents = try await store.events(objectiveID: first.id)
        let secondEvents = try await store.events(objectiveID: second.id)
        XCTAssertEqual(objectives, [second])
        XCTAssertTrue(firstEvents.isEmpty)
        XCTAssertEqual(secondEvents, [secondEvent])
    }

    func testDeleteAllLocalHistoryRemovesEveryRecord() async throws {
        let store = try SQLiteContinuityStore(url: try temporaryDatabaseURL())
        let objective = Objective.create(title: "Delete all")
        try await store.transaction { transaction in
            try transaction.upsert(objective)
            try transaction.insert(
                ContinuityEvent(
                    objectiveID: objective.id,
                    kind: .objectiveCreated,
                    source: .system,
                    summary: "Created"
                )
            )
        }

        try await store.deleteAllLocalHistory()

        let objectives = try await store.objectives()
        let events = try await store.events(objectiveID: objective.id)
        XCTAssertTrue(objectives.isEmpty)
        XCTAssertTrue(events.isEmpty)
        try await store.integrityCheck()
    }

    func testCompactionHonorsMetadataSnippetAndPinnedRetention() async throws {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let store = try SQLiteContinuityStore(url: try temporaryDatabaseURL())
        let objective = Objective.create(title: "Compact history")
        let old = now.addingTimeInterval(-31 * 24 * 60 * 60)
        let eightDaysAgo = now.addingTimeInterval(-8 * 24 * 60 * 60)

        try await store.transaction { transaction in
            try transaction.upsert(objective)
            try transaction.insert(
                ContextSnapshot(
                    objectiveID: objective.id,
                    capturedAt: old,
                    source: .focusSensor,
                    sensitivity: .metadataOnly,
                    appName: "Old metadata"
                )
            )
            try transaction.insert(
                ContextSnapshot(
                    objectiveID: objective.id,
                    capturedAt: old,
                    source: .user,
                    sensitivity: .userApprovedSnippet,
                    snippet: "Old unpinned snippet"
                )
            )
            try transaction.insert(
                ContextSnapshot(
                    objectiveID: objective.id,
                    capturedAt: eightDaysAgo,
                    source: .user,
                    sensitivity: .userApprovedSnippet,
                    snippet: "Pinned snippet",
                    pinned: true
                )
            )
        }

        try await store.compact(now: now)

        let snapshots = try await store.contextSnapshots(objectiveID: objective.id)
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots.first?.snippet, "Pinned snippet")
    }

    func testLegacyObjectiveDecodingUsesLastActiveAtWhenUpdatedAtIsMissing() throws {
        let objective = Objective.create(title: "Legacy objective")
        let data = try JSONEncoder().encode(objective)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object.removeValue(forKey: "updatedAt")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(Objective.self, from: legacy)

        XCTAssertEqual(decoded.updatedAt, decoded.lastActiveAt)
    }

    private func temporaryDatabaseURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConduitContinuity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryDirectories.append(directory)
        return directory.appendingPathComponent("continuity.sqlite")
    }
}
