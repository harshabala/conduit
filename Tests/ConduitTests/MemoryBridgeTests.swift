import XCTest
import ConduitCore

final class MemoryBridgeTests: XCTestCase {
    func testRepeatedExplicitSavesUseDistinctAppendOnlyFiles() throws {
        let files = InMemoryFileSystem()
        let access = TestVaultAccess()
        let ids = SequenceSaveIDProvider(ids: ["mem_one", "mem_two"])
        let bridge = MemoryBridge(
            vaultAccess: access,
            fileSystem: files,
            saveIDProvider: ids,
            clock: FixedClock(now: Date(timeIntervalSince1970: 1_754_563_200)),
            calendar: utcCalendar()
        )

        let first = try bridge.save(makeDraft())
        let second = try bridge.save(makeDraft())

        XCTAssertNotEqual(first.relativePath, second.relativePath)
        XCTAssertEqual(files.fileContents.count, 2)
        XCTAssertTrue(files.fileContents.keys.allSatisfy { !$0.contains(".tmp") })
        XCTAssertEqual(access.beginCount, 2)
        XCTAssertEqual(access.stopCount, 2)
    }

    func testAtomicMoveFailureRemovesTemporaryFile() {
        let files = InMemoryFileSystem()
        files.failMove = true
        let bridge = MemoryBridge(
            vaultAccess: TestVaultAccess(),
            fileSystem: files,
            saveIDProvider: SequenceSaveIDProvider(ids: ["mem_fail"]),
            clock: FixedClock(now: Date(timeIntervalSince1970: 1_754_563_200)),
            calendar: utcCalendar()
        )

        XCTAssertThrowsError(try bridge.save(makeDraft())) { error in
            XCTAssertEqual(error as? MemoryBridgeError, .atomicWriteFailed)
        }
        XCTAssertTrue(files.fileContents.isEmpty)
        XCTAssertTrue(files.temporaryPaths.isEmpty)
    }

    func testNoVaultConfiguredDoesNotCreateDirectories() {
        let files = InMemoryFileSystem()
        let access = TestVaultAccess(error: .notConfigured)
        let bridge = MemoryBridge(
            vaultAccess: access,
            fileSystem: files,
            saveIDProvider: SequenceSaveIDProvider(ids: ["mem_missing"]),
            clock: FixedClock(now: Date(timeIntervalSince1970: 1_754_563_200)),
            calendar: utcCalendar()
        )

        XCTAssertThrowsError(try bridge.save(makeDraft())) { error in
            XCTAssertEqual(error as? MemoryBridgeError, .noVaultConfigured)
        }
        XCTAssertTrue(files.createdDirectories.isEmpty)
        XCTAssertTrue(files.fileContents.isEmpty)
    }

    func testExistingDestinationIsNeverReplaced() throws {
        let files = InMemoryFileSystem()
        let bridge = MemoryBridge(
            vaultAccess: TestVaultAccess(),
            fileSystem: files,
            saveIDProvider: SequenceSaveIDProvider(ids: ["mem_same", "mem_same"]),
            clock: FixedClock(now: Date(timeIntervalSince1970: 1_754_563_200)),
            calendar: utcCalendar()
        )

        _ = try bridge.save(makeDraft())
        XCTAssertThrowsError(try bridge.save(makeDraft())) { error in
            XCTAssertEqual(error as? MemoryBridgeError, .destinationExists)
        }
        XCTAssertEqual(files.fileContents.count, 1)
    }

    private func makeDraft() -> MemorySnapshotDraft {
        MemorySnapshotDraft(
            sessionID: "ses_test",
            objectiveID: "obj_test",
            startedAt: Date(timeIntervalSince1970: 1_754_559_600),
            endedAt: nil,
            objectiveTitle: "Test objective",
            desiredOutcome: "A saved snapshot",
            objectiveStatus: "active",
            planSteps: [MemoryPlanStep(description: "Save it", status: "done")],
            sessionOutcome: "Complete",
            appNames: ["Safari"]
        )
    }

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

private struct FixedClock: MemoryClock {
    let now: Date
}

private final class SequenceSaveIDProvider: MemorySaveIDProviding {
    private var ids: [String]
    private var index = 0

    init(ids: [String]) {
        self.ids = ids
    }

    func makeSaveID() -> String {
        let value = ids[min(index, ids.count - 1)]
        index += 1
        return value
    }
}

private final class TestVaultAccess: MemoryVaultAccessing {
    let rootURL = URL(fileURLWithPath: "/tmp/conduit-test-vault", isDirectory: true)
    let error: MemoryVaultAccessError?
    private(set) var beginCount = 0
    private(set) var stopCount = 0

    init(error: MemoryVaultAccessError? = nil) {
        self.error = error
    }

    func resolveVaultURL() throws -> URL {
        if let error { throw error }
        return rootURL
    }

    func beginAccessing(_ url: URL) throws {
        beginCount += 1
        if let error { throw error }
    }

    func stopAccessing(_ url: URL) {
        stopCount += 1
    }
}

private final class InMemoryFileSystem: MemoryFileSystem {
    private(set) var createdDirectories: Set<String> = []
    private(set) var fileContents: [String: Data] = [:]
    var failMove = false

    var temporaryPaths: Set<String> {
        Set(fileContents.keys.filter { $0.contains(".tmp") })
    }

    func createDirectory(at url: URL) throws {
        createdDirectories.insert(url.path)
    }

    func fileExists(at url: URL) -> Bool {
        fileContents[url.path] != nil
    }

    func write(_ data: Data, to url: URL) throws {
        fileContents[url.path] = data
    }

    func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        if failMove { throw NSError(domain: "test", code: 1) }
        guard let data = fileContents.removeValue(forKey: sourceURL.path) else {
            throw NSError(domain: "test", code: 2)
        }
        guard fileContents[destinationURL.path] == nil else {
            throw NSError(domain: "test", code: 3)
        }
        fileContents[destinationURL.path] = data
    }

    func removeItem(at url: URL) throws {
        fileContents.removeValue(forKey: url.path)
    }
}
