import XCTest
import ConduitCore

final class WorkJournalStoreTests: XCTestCase {
    func testAppendPersistsJsonlAndFrameReference() async throws {
        let files = InMemoryJournalFileSystem()
        let root = URL(fileURLWithPath: "/tmp/conduit-journal-test", isDirectory: true)
        let store = WorkJournalStore(
            rootURL: root,
            fileSystem: files,
            maxEvents: 20,
            maxBytes: 20_000,
            calendar: utcCalendar()
        )
        let date = Date(timeIntervalSince1970: 1_754_563_200)
        let event = JournalEvent(
            id: "evt_one",
            at: date,
            source: .screenCapture,
            kind: .screenshot,
            sessionID: "ses_test",
            summary: "Frame"
        )

        let stored = try await store.append(event, frameData: Data([1, 2, 3]))
        let events = try await store.events(on: date)

        XCTAssertEqual(events, [stored])
        XCTAssertEqual(stored.frameRelativePath, "journal-frames/2025-08-07/evt_one.png")
        XCTAssertTrue(files.data.keys.contains { $0.contains("evt_one.png") })
        XCTAssertTrue(files.data.keys.contains { $0.hasSuffix("2025-08-07.jsonl") })
    }

    func testRetentionDropsOldestEventsAndFramesBeforeMetadataWrite() async throws {
        let files = InMemoryJournalFileSystem()
        let root = URL(fileURLWithPath: "/tmp/conduit-journal-retention", isDirectory: true)
        let store = WorkJournalStore(
            rootURL: root,
            fileSystem: files,
            maxEvents: 2,
            maxBytes: 20_000,
            calendar: utcCalendar()
        )
        let date = Date(timeIntervalSince1970: 1_754_563_200)

        for id in ["evt_one", "evt_two", "evt_three"] {
            _ = try await store.append(
                JournalEvent(id: id, at: date, source: .conduit, kind: .activity, summary: id),
                frameData: Data([7])
            )
        }

        let events = try await store.events(on: date)
        XCTAssertEqual(events.map(\.id), ["evt_two", "evt_three"])
        XCTAssertFalse(files.data.keys.contains { $0.contains("evt_one.png") })
        XCTAssertTrue(files.data.keys.contains { $0.contains("evt_two.png") })
        XCTAssertTrue(files.data.keys.contains { $0.contains("evt_three.png") })
    }

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

private final class InMemoryJournalFileSystem: JournalFileSystem {
    private(set) var directories: Set<String> = []
    private(set) var data: [String: Data] = [:]

    func createDirectory(at url: URL) throws {
        directories.insert(url.path)
    }

    func fileExists(at url: URL) -> Bool {
        data[url.path] != nil
    }

    func readData(at url: URL) throws -> Data {
        guard let value = data[url.path] else {
            throw NSError(domain: "test", code: 1)
        }
        return value
    }

    func writeData(_ value: Data, to url: URL) throws {
        data[url.path] = value
    }

    func removeItem(at url: URL) throws {
        data.removeValue(forKey: url.path)
    }
}
