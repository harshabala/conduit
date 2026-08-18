import Foundation

enum ObjectiveStoreCollection: Hashable {
    case objectives
    case sessions

    var filename: String {
        switch self {
        case .objectives: return "objectives.json"
        case .sessions: return "sessions.json"
        }
    }
}

enum ObjectiveStoreError: Error, LocalizedError {
    case readFailed(collection: ObjectiveStoreCollection, underlying: any Error)
    case decodeFailed(collection: ObjectiveStoreCollection, underlying: any Error)

    var collection: ObjectiveStoreCollection {
        switch self {
        case let .readFailed(collection, _), let .decodeFailed(collection, _):
            return collection
        }
    }

    var errorDescription: String? {
        switch self {
        case let .readFailed(collection, underlying):
            return "Couldn’t read " + collection.filename + ": " + underlying.localizedDescription
        case let .decodeFailed(collection, underlying):
            return "Couldn’t decode " + collection.filename + ": " + underlying.localizedDescription
        }
    }
}

protocol ObjectiveStoreProtocol {
    func loadObjectives() -> Result<[Objective], ObjectiveStoreError>
    func saveObjectives(_ items: [Objective])
    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError>
    func saveSessions(_ items: [WorkSessionRecord])
}

/// JSON persistence for objectives and sessions under Application Support.
final class ObjectiveStore: ObjectiveStoreProtocol {
    static let shared = ObjectiveStore()

    private init() {}

    func loadObjectives() -> Result<[Objective], ObjectiveStoreError> {
        load(collection: .objectives)
    }

    func saveObjectives(_ items: [Objective]) {
        AppSupportJSON.save(items, filename: ObjectiveStoreCollection.objectives.filename)
    }

    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError> {
        load(collection: .sessions)
    }

    func saveSessions(_ items: [WorkSessionRecord]) {
        AppSupportJSON.save(items, filename: ObjectiveStoreCollection.sessions.filename)
    }

    private func load<T: Decodable>(
        collection: ObjectiveStoreCollection
    ) -> Result<[T], ObjectiveStoreError> {
        switch AppSupportJSON.loadResult(filename: collection.filename) as Result<[T]?, AppSupportJSON.LoadError> {
        case let .success(value):
            return .success(value ?? [])
        case let .failure(error):
            switch error {
            case let .readFailed(_, underlying):
                return .failure(.readFailed(collection: collection, underlying: underlying))
            case let .decodeFailed(_, underlying):
                return .failure(.decodeFailed(collection: collection, underlying: underlying))
            }
        }
    }
}
