import Foundation

/// Shared Application Support/Conduit root + ISO8601 pretty JSON load/save.
enum AppSupportJSON {
    enum LoadError: Error, LocalizedError {
        case directoryCreationFailed(directory: URL, underlying: any Error)
        case readFailed(filename: String, underlying: any Error)
        case decodeFailed(filename: String, underlying: any Error)

        var errorDescription: String? {
            switch self {
            case let .directoryCreationFailed(directory, underlying):
                return "Couldn’t create " + directory.path + ": " + underlying.localizedDescription
            case let .readFailed(filename, underlying):
                return "Couldn’t read " + filename + ": " + underlying.localizedDescription
            case let .decodeFailed(filename, underlying):
                return "Couldn’t decode " + filename + ": " + underlying.localizedDescription
            }
        }
    }

    enum SaveError: Error, LocalizedError {
        case directoryCreationFailed(directory: URL, underlying: any Error)
        case encodingFailed(filename: String, underlying: any Error)
        case writeFailed(filename: String, underlying: any Error)

        var errorDescription: String? {
            switch self {
            case let .directoryCreationFailed(directory, underlying):
                return "Couldn’t create " + directory.path + ": " + underlying.localizedDescription
            case let .encodingFailed(filename, underlying):
                return "Couldn’t encode " + filename + ": " + underlying.localizedDescription
            case let .writeFailed(filename, underlying):
                return "Couldn’t save " + filename + ": " + underlying.localizedDescription
            }
        }
    }

    private static let fm = FileManager.default

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static var rootURL: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Conduit", isDirectory: true)
    }

    static func load<T: Decodable>(filename: String) -> T? {
        switch loadResult(filename: filename) as Result<T?, LoadError> {
        case let .success(value):
            return value
        case .failure:
            return nil
        }
    }

    static func loadResult<T: Decodable>(
        filename: String,
        rootURL: URL? = nil
    ) -> Result<T?, LoadError> {
        let directory = rootURL ?? self.rootURL
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .failure(.directoryCreationFailed(directory: directory, underlying: error))
        }

        let url = directory.appendingPathComponent(filename)
        guard fm.fileExists(atPath: url.path) else { return .success(nil) }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure(.readFailed(filename: filename, underlying: error))
        }

        do {
            return .success(try decoder.decode(T.self, from: data))
        } catch {
            return .failure(.decodeFailed(filename: filename, underlying: error))
        }
    }

    @discardableResult
    static func save<T: Encodable>(
        _ value: T,
        filename: String,
        rootURL: URL? = nil
    ) -> Result<Void, SaveError> {
        let directory = rootURL ?? self.rootURL
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return .failure(.directoryCreationFailed(directory: directory, underlying: error))
        }

        let url = directory.appendingPathComponent(filename)
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            return .failure(.encodingFailed(filename: filename, underlying: error))
        }

        do {
            try data.write(to: url, options: .atomic)
            return .success(())
        } catch {
            return .failure(.writeFailed(filename: filename, underlying: error))
        }
    }
}
