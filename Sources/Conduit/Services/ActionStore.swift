import Foundation

final class ActionStore {
    static let shared = ActionStore()

    private let filename = "action_audit.json"

    private init() {}

    func load() -> [ConduitAction] {
        AppSupportJSON.load(filename: filename) ?? []
    }

    func save(_ actions: [ConduitAction]) {
        // Keep last 200
        let trimmed = Array(actions.prefix(200))
        AppSupportJSON.save(trimmed, filename: filename)
    }
}
