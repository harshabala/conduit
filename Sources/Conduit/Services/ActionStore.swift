import Foundation

enum ActionStoreError: Error, LocalizedError {
    case directoryCreationFailed(directory: URL, underlying: any Error)
    case readFailed(underlying: any Error)
    case decodeFailed(underlying: any Error)
    case encodingFailed(underlying: any Error)
    case writeFailed(underlying: any Error)

    var errorDescription: String? {
        switch self {
        case let .directoryCreationFailed(directory, underlying):
            return "Couldn’t create " + directory.path + " for action audit: "
                + underlying.localizedDescription
        case let .readFailed(underlying):
            return "Couldn’t read action_audit.json: " + underlying.localizedDescription
        case let .decodeFailed(underlying):
            return "Couldn’t decode action_audit.json: " + underlying.localizedDescription
        case let .encodingFailed(underlying):
            return "Couldn’t encode action_audit.json: " + underlying.localizedDescription
        case let .writeFailed(underlying):
            return "Couldn’t save action_audit.json: " + underlying.localizedDescription
        }
    }
}

protocol ActionStoreProtocol {
    func load() -> Result<[ConduitAction], ActionStoreError>
    @discardableResult
    func save(_ actions: [ConduitAction]) -> Result<Void, ActionStoreError>
}

final class ActionStore: ActionStoreProtocol {
    static let shared = ActionStore()

    private let filename = "action_audit.json"
    private let rootURL: URL?

    init(rootURL: URL? = nil) {
        self.rootURL = rootURL
    }

    func load() -> Result<[ConduitAction], ActionStoreError> {
        switch AppSupportJSON.loadResult(filename: filename, rootURL: rootURL)
            as Result<[ConduitAction]?, AppSupportJSON.LoadError> {
        case let .success(actions):
            // A missing audit file is a normal first-run state.
            return .success(actions ?? [])
        case let .failure(error):
            return .failure(Self.mapLoadError(error))
        }
    }

    @discardableResult
    func save(_ actions: [ConduitAction]) -> Result<Void, ActionStoreError> {
        // Keep last 200
        let trimmed = Array(actions.prefix(200))
        switch AppSupportJSON.save(trimmed, filename: filename, rootURL: rootURL) {
        case .success:
            return .success(())
        case let .failure(error):
            return .failure(Self.mapSaveError(error))
        }
    }

    private static func mapLoadError(_ error: AppSupportJSON.LoadError) -> ActionStoreError {
        switch error {
        case let .directoryCreationFailed(directory, underlying):
            return .directoryCreationFailed(directory: directory, underlying: underlying)
        case let .readFailed(_, underlying):
            return .readFailed(underlying: underlying)
        case let .decodeFailed(_, underlying):
            return .decodeFailed(underlying: underlying)
        }
    }

    private static func mapSaveError(_ error: AppSupportJSON.SaveError) -> ActionStoreError {
        switch error {
        case let .directoryCreationFailed(directory, underlying):
            return .directoryCreationFailed(directory: directory, underlying: underlying)
        case let .encodingFailed(_, underlying):
            return .encodingFailed(underlying: underlying)
        case let .writeFailed(_, underlying):
            return .writeFailed(underlying: underlying)
        }
    }
}
