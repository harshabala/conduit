import Foundation

/// JSON persistence for objectives and sessions under Application Support.
final class ObjectiveStore {
    static let shared = ObjectiveStore()

    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private var rootURL: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Conduit", isDirectory: true)
    }

    private var objectivesURL: URL { rootURL.appendingPathComponent("objectives.json") }
    private var sessionsURL: URL { rootURL.appendingPathComponent("sessions.json") }

    private init() {
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    func loadObjectives() -> [Objective] {
        load([Objective].self, from: objectivesURL) ?? []
    }

    func saveObjectives(_ items: [Objective]) {
        save(items, to: objectivesURL)
    }

    func loadSessions() -> [WorkSessionRecord] {
        load([WorkSessionRecord].self, from: sessionsURL) ?? []
    }

    func saveSessions(_ items: [WorkSessionRecord]) {
        save(items, to: sessionsURL)
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
