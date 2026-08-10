import XCTest
import ConduitCore

final class DayflowJournalSourceTests: XCTestCase {
    func testValidTimelineMapsToSafeJournalEvents() throws {
        let payload = Data("""
        {
          "ok": true,
          "cards": [
            {
              "id": 42,
              "start": "2025-07-28T12:00:00Z",
              "title": "Drafted handoff",
              "summary": "Reviewed the current build",
              "category": "Editor"
            }
          ]
        }
        """.utf8)

        let events = DayflowJournalMapper.events(
            from: payload,
            sessionID: "ses_test",
            now: Date(timeIntervalSince1970: 0)
        )

        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].id, "dayflow_42")
        XCTAssertEqual(events[0].source, .dayflow)
        XCTAssertEqual(events[0].sessionID, "ses_test")
        XCTAssertEqual(events[0].appName, "Editor")
        XCTAssertTrue(events[0].summary.contains("Drafted handoff"))
    }

    func testUnavailableTimelineProducesGap() {
        let projection = DayflowTimelineProjection(
            ok: false,
            message: "Dayflow database not found",
            cards: []
        )

        let events = DayflowJournalMapper.events(from: projection, sessionID: "ses_test")

        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].kind, .gap)
        XCTAssertEqual(events[0].gapReason, .dayflowUnavailable)
    }

    func testMalformedTimelineProducesGapWithoutPersistingRawResponse() {
        let events = DayflowJournalMapper.events(
            from: Data("not-json".utf8),
            sessionID: "ses_test"
        )

        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].gapReason, .malformedSource)
        XCTAssertFalse(events[0].summary.contains("not-json"))
    }
}
