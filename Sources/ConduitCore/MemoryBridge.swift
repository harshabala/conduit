import Foundation

public enum MemoryVaultAccessError: Error, Equatable, Sendable {
    case notConfigured
    case staleBookmark
    case unavailable
    case accessDenied
    case notDirectory
}

public enum MemoryBridgeError: Error, Equatable, Sendable {
    case invalidSnapshot
    case noVaultConfigured
    case staleVaultAuthorization
    case vaultUnavailable
    case vaultAccessDenied
    case directoryCreationFailed
    case destinationExists
    case renderingFailed
    case atomicWriteFailed
}

public protocol MemoryVaultAccessing {
    func resolveVaultURL() throws -> URL
    func beginAccessing(_ url: URL) throws
    func stopAccessing(_ url: URL)
}

public protocol MemoryFileSystem {
    func createDirectory(at url: URL) throws
    func fileExists(at url: URL) -> Bool
    func write(_ data: Data, to url: URL) throws
    func moveItem(at sourceURL: URL, to destinationURL: URL) throws
    func removeItem(at url: URL) throws
}

public protocol MemorySaveIDProviding {
    func makeSaveID() -> String
}

public protocol MemoryClock {
    var now: Date { get }
}

public struct SystemMemoryClock: MemoryClock, Sendable {
    public init() {}
    public var now: Date { Date() }
}

public struct UUIDMemorySaveIDProvider: MemorySaveIDProviding, Sendable {
    public init() {}

    public func makeSaveID() -> String {
        "mem_" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
    }
}

public struct FileManagerMemoryFileSystem: MemoryFileSystem {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func createDirectory(at url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func fileExists(at url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
    }

    public func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
    }

    public func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        try fileManager.moveItem(at: sourceURL, to: destinationURL)
    }

    public func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }
}

public struct MemorySaveResult: Equatable, Sendable {
    public let relativePath: String
    public let snapshot: MemorySnapshot

    public init(relativePath: String, snapshot: MemorySnapshot) {
        self.relativePath = relativePath
        self.snapshot = snapshot
    }
}

/// Coordinates one explicit, append-only snapshot export.
public final class MemoryBridge {
    private let vaultAccess: any MemoryVaultAccessing
    private let fileSystem: any MemoryFileSystem
    private let saveIDProvider: any MemorySaveIDProviding
    private let clock: any MemoryClock
    private let calendar: Calendar
    private let renderer: any MemorySnapshotRendering

    public init(
        vaultAccess: any MemoryVaultAccessing,
        fileSystem: any MemoryFileSystem = FileManagerMemoryFileSystem(),
        saveIDProvider: any MemorySaveIDProviding = UUIDMemorySaveIDProvider(),
        clock: any MemoryClock = SystemMemoryClock(),
        calendar: Calendar = .current,
        renderer: any MemorySnapshotRendering = MemorySnapshotRenderer()
    ) {
        self.vaultAccess = vaultAccess
        self.fileSystem = fileSystem
        self.saveIDProvider = saveIDProvider
        self.clock = clock
        self.calendar = calendar
        self.renderer = renderer
    }

    public func save(_ draft: MemorySnapshotDraft) throws -> MemorySaveResult {
        guard !draft.sessionID.isEmpty, !draft.objectiveID.isEmpty else {
            throw MemoryBridgeError.invalidSnapshot
        }

        let snapshot = MemorySnapshot(
            draft: draft,
            saveID: saveIDProvider.makeSaveID(),
            createdAt: clock.now
        )
        let document: String
        do {
            document = try renderer.render(snapshot)
        } catch {
            throw MemoryBridgeError.renderingFailed
        }

        let day = localDay(for: snapshot.createdAt)
        let relativeDirectoryPath = "Sources/Conduit/sessions/\(day)"
        let filename = "\(snapshot.sessionID)-\(snapshot.saveID).md"
        let relativePath = "\(relativeDirectoryPath)/\(filename)"

        let vaultURL: URL
        do {
            vaultURL = try vaultAccess.resolveVaultURL()
        } catch let error as MemoryVaultAccessError {
            throw map(error)
        } catch {
            throw MemoryBridgeError.vaultUnavailable
        }

        do {
            try vaultAccess.beginAccessing(vaultURL)
        } catch let error as MemoryVaultAccessError {
            throw map(error)
        } catch {
            throw MemoryBridgeError.vaultAccessDenied
        }
        defer { vaultAccess.stopAccessing(vaultURL) }

        let absoluteDirectory = vaultURL.appendingPathComponent(relativeDirectoryPath, isDirectory: true)
        do {
            try fileSystem.createDirectory(at: absoluteDirectory)
        } catch {
            throw MemoryBridgeError.directoryCreationFailed
        }

        let absoluteDestination = absoluteDirectory.appendingPathComponent(filename)
        guard !fileSystem.fileExists(at: absoluteDestination) else {
            throw MemoryBridgeError.destinationExists
        }

        let absoluteTemporary = absoluteDirectory.appendingPathComponent(".\(filename).tmp")
        var temporaryWritten = false
        do {
            try fileSystem.write(Data(document.utf8), to: absoluteTemporary)
            temporaryWritten = true
            try fileSystem.moveItem(at: absoluteTemporary, to: absoluteDestination)
            temporaryWritten = false
        } catch {
            if temporaryWritten || fileSystem.fileExists(at: absoluteTemporary) {
                try? fileSystem.removeItem(at: absoluteTemporary)
            }
            throw MemoryBridgeError.atomicWriteFailed
        }

        return MemorySaveResult(relativePath: relativePath, snapshot: snapshot)
    }

    private func localDay(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func map(_ error: MemoryVaultAccessError) -> MemoryBridgeError {
        switch error {
        case .notConfigured: return .noVaultConfigured
        case .staleBookmark: return .staleVaultAuthorization
        case .unavailable, .notDirectory: return .vaultUnavailable
        case .accessDenied: return .vaultAccessDenied
        }
    }
}
