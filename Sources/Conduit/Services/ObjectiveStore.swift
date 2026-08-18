import Foundation

protocol ObjectiveStoreProtocol {
    func loadObjectives() -> [Objective]
    func saveObjectives(_ items: [Objective])
    func loadSessions() -> [WorkSessionRecord]
    func saveSessions(_ items: [WorkSessionRecord])
}

/// JSON persistence for objectives and sessions under Application Support.
final class ObjectiveStore: ObjectiveStoreProtocol {
    static let shared = ObjectiveStore()

    private let objectivesFile = "objectives.json"
    private let sessionsFile = "sessions.json"

    private init() {}

    func loadObjectives() -> [Objective] {
        AppSupportJSON.load(filename: objectivesFile) ?? []
    }

    func saveObjectives(_ items: [Objective]) {
        AppSupportJSON.save(items, filename: objectivesFile)
    }

    func loadSessions() -> [WorkSessionRecord] {
        AppSupportJSON.load(filename: sessionsFile) ?? []
    }

    func saveSessions(_ items: [WorkSessionRecord]) {
        AppSupportJSON.save(items, filename: sessionsFile)
    }
}
