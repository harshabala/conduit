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
    case encodingFailed(collection: ObjectiveStoreCollection, underlying: any Error)
    case writeFailed(collection: ObjectiveStoreCollection, underlying: any Error)

    var collection: ObjectiveStoreCollection {
        switch self {
        case let .directoryCreationFailed(collection, _, _):
            return collection
        case let .readFailed(collection, _):
            return collection
        case let .decodeFailed(collection, _):
            return collection
        case let .encodingFailed(collection, _):
            return collection
        case let .writeFailed(collection, _):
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
        case let .encodingFailed(collection, underlying):
            return "Couldn’t encode " + collection.filename + ": " + underlying.localizedDescription
        case let .writeFailed(collection, underlying):
            return "Couldn’t save " + collection.filename + ": " + underlying.localizedDescription
        }
    }
}

protocol ObjectiveStoreProtocol {
    func loadObjectives() -> Result<[Objective], ObjectiveStoreError>
    @discardableResult
    func saveObjectives(_ items: [Objective]) -> Result<Void, ObjectiveStoreError>
    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError>
    @discardableResult
    func saveSessions(_ items: [WorkSessionRecord]) -> Result<Void, ObjectiveStoreError>
}

/// JSON persistence for objectives and sessions under Application Support.
final class ObjectiveStore: ObjectiveStoreProtocol {
    static let shared = ObjectiveStore()

    private init() {}

    func loadObjectives() -> Result<[Objective], ObjectiveStoreError> {
        load(collection: .objectives)
    }

    @discardableResult
    func saveObjectives(_ items: [Objective]) -> Result<Void, ObjectiveStoreError> {
        save(items, collection: .objectives)
    }

    func loadSessions() -> Result<[WorkSessionRecord], ObjectiveStoreError> {
        load(collection: .sessions)
    }

    @discardableResult
    func saveSessions(_ items: [WorkSessionRecord]) -> Result<Void, ObjectiveStoreError> {
        save(items, collection: .sessions)
    }

    private func load<T: Decodable>(
        collection: ObjectiveStoreCollection
    ) -> Result<[T], ObjectiveStoreError> {
        switch AppSupportJSON.loadResult(filename: collection.filename) as Result<[T]?, AppSupportJSON.LoadError> {
        case let .success(value):
            return .success(value ?? [])
        case let .failure(error):
            switch error {
            case let .directoryCreationFailed(directory, underlying):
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

    private func save<T: Encodable>(
        _ value: T,
        collection: ObjectiveStoreCollection
    ) -> Result<Void, ObjectiveStoreError> {
        switch AppSupportJSON.save(value, filename: collection.filename) {
        case .success:
            return .success(())
        case let .failure(error):
            switch error {
            case let .directoryCreationFailed(directory, underlying):
                return .failure(
                    .directoryCreationFailed(
                        collection: collection,
                        directory: directory,
                        underlying: underlying
                    )
                )
            case let .encodingFailed(_, underlying):
                return .failure(.encodingFailed(collection: collection, underlying: underlying))
            case let .writeFailed(_, underlying):
                return .failure(.writeFailed(collection: collection, underlying: underlying))
            }
        }
    }
}
