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
    case directoryCreationFailed(
        collection: ObjectiveStoreCollection,
        directory: URL,
        underlying: any Error
    )
    case readFailed(collection: ObjectiveStoreCollection, underlying: any Error)
    case decodeFailed(collection: ObjectiveStoreCollection, underlying: any Error)

    var collection: ObjectiveStoreCollection {
        switch self {
        case let .directoryCreationFailed(collection, _, _):
            return collection
        case let .readFailed(collection, _):
            return collection
        case let .decodeFailed(collection, _):
            return collection
        }
    }

    var errorDescription: String? {
        switch self {
        case let .directoryCreationFailed(collection, directory, underlying):
            return "Couldn’t create " + directory.path + " for " + collection.filename + ": "
                + underlying.localizedDescription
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
            case let .directoryCreationFailed(_, directory, underlying):
                return .failure(
                    .directoryCreationFailed(
                        collection: collection,
                        directory: directory,
                        underlying: underlying
                    )
                )
            case let .readFailed(_, underlying):
                return .failure(.readFailed(collection: collection, underlying: underlying))
            case let .decodeFailed(_, underlying):
                return .failure(.decodeFailed(collection: collection, underlying: underlying))
            }
        }
    }
}
