import ConduitCore
import Foundation

/// Read-only adapter for the existing Dayflow sidecar bridge. It converts
/// cards into the same safe local journal events used by Conduit capture.
final class DayflowJournalSource {
    func events(from timeline: DayflowTimelineDTO, sessionID: String, now: Date = Date()) -> [JournalEvent] {
        let projection = DayflowTimelineProjection(
            ok: timeline.ok == true,
            message: timeline.message,
            cards: (timeline.cards ?? []).map { card in
                DayflowCardProjection(
                    id: card.cardId.map(String.init),
                    start: card.start,
                    title: card.title,
                    summary: card.summary,
                    category: card.category
                )
            }
        )
        return DayflowJournalMapper.events(from: projection, sessionID: sessionID, now: now)
    }

    func load(client: SidecarHTTPClient, sessionID: String, now: Date = Date()) async -> [JournalEvent] {
        do {
            return events(from: try await client.dayflowTimeline(), sessionID: sessionID, now: now)
        } catch {
            return [JournalEvent.gap(
                at: now,
                source: .dayflow,
                reason: .dayflowUnavailable,
                sessionID: sessionID,
                summary: "Dayflow is unavailable"
            )]
        }
    }
}
