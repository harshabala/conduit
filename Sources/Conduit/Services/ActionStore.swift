import Foundation

final class ActionStore {
    static let shared = ActionStore()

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

    private var url: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let root = base.appendingPathComponent("Conduit", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("action_audit.json")
    }

    private init() {}

    func load() -> [ConduitAction] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([ConduitAction].self, from: data)) ?? []
    }

    func save(_ actions: [ConduitAction]) {
        // Keep last 200
        let trimmed = Array(actions.prefix(200))
        guard let data = try? encoder.encode(trimmed) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
