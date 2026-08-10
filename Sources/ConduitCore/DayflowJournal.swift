import Foundation

public struct DayflowCardProjection: Codable, Equatable, Sendable {
    public let id: String?
    public let start: String?
    public let title: String?
    public let summary: String?
    public let category: String?

    public init(id: String?, start: String?, title: String?, summary: String?, category: String?) {
        self.id = id
        self.start = start
        self.title = title
        self.summary = summary
        self.category = category
    }

    private enum CodingKeys: String, CodingKey {
        case id, start, title, summary, category
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let stringID = try? container.decode(String.self, forKey: .id) {
            id = stringID
        } else if let integerID = try? container.decode(Int.self, forKey: .id) {
            id = String(integerID)
        } else {
            id = nil
        }
        start = try container.decodeIfPresent(String.self, forKey: .start)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        category = try container.decodeIfPresent(String.self, forKey: .category)
    }
}

public struct DayflowTimelineProjection: Codable, Equatable, Sendable {
    public let ok: Bool
    public let message: String?
    public let cards: [DayflowCardProjection]

    public init(ok: Bool, message: String?, cards: [DayflowCardProjection]) {
        self.ok = ok
        self.message = message
        self.cards = cards
    }

    private enum CodingKeys: String, CodingKey {
        case ok, message, cards
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        message = try container.decodeIfPresent(String.self, forKey: .message)
        cards = try container.decodeIfPresent([DayflowCardProjection].self, forKey: .cards) ?? []
    }
}

public enum DayflowJournalMapper {
    public static func events(
        from projection: DayflowTimelineProjection,
        sessionID: String,
        now: Date = Date()
    ) -> [JournalEvent] {
        guard projection.ok else {
            return [JournalEvent.gap(
                at: now,
                source: .dayflow,
                reason: .dayflowUnavailable,
                sessionID: sessionID,
                summary: projection.message ?? "Dayflow is unavailable"
            )]
        }

        return projection.cards.enumerated().compactMap { index, card in
            // Dayflow cards can contain window-derived text. Keep the journal
            // projection categorical and bounded; raw titles/summaries never
            // become durable Conduit events or memory-export input.
            let category = safeCategory(card.category)
            return JournalEvent(
                id: card.id.map { "dayflow_\($0)" } ?? "dayflow_\(index)",
                at: parseDate(card.start) ?? now,
                source: .dayflow,
                kind: .dayflow,
                sessionID: sessionID,
                summary: category.map { "Dayflow activity: \($0)" } ?? "Dayflow activity recorded"
            )
        }
    }

    public static func events(
        from data: Data,
        sessionID: String,
        now: Date = Date()
    ) -> [JournalEvent] {
        let decoder = JSONDecoder()
        guard let projection = try? decoder.decode(DayflowTimelineProjection.self, from: data) else {
            return [JournalEvent.gap(
                at: now,
                source: .dayflow,
                reason: .malformedSource,
                sessionID: sessionID,
                summary: "Dayflow returned an unreadable timeline"
            )]
        }
        return events(from: projection, sessionID: sessionID, now: now)
    }

    private static func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds, .withColonSeparatorInTimeZone]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func safeCategory(_ value: String?) -> String? {
        guard let value else { return nil }
        let cleaned = ConduitLog.redact(value)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(80))
    }
}
