import Foundation

public enum JournalStoreError: Error, Equatable, Sendable {
    case eventTooLarge
    case readFailed
    case metadataWriteFailed
    case frameWriteFailed
}

public protocol JournalFileSystem {
    func createDirectory(at url: URL) throws
    func fileExists(at url: URL) -> Bool
    func readData(at url: URL) throws -> Data
    func writeData(_ data: Data, to url: URL) throws
    func removeItem(at url: URL) throws
}

public struct FileManagerJournalFileSystem: JournalFileSystem {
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

    public func readData(at url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    public func writeData(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
    }

    public func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }
}

public actor WorkJournalStore {
    public let rootURL: URL
    private let fileSystem: any JournalFileSystem
    private let maxEvents: Int
    private let maxBytes: Int
    private let calendar: Calendar

    public init(
        rootURL: URL? = nil,
        fileSystem: any JournalFileSystem = FileManagerJournalFileSystem(),
        maxEvents: Int = 1_000,
        maxBytes: Int = 1_000_000,
        calendar: Calendar = .current
    ) {
        self.rootURL = rootURL ?? Self.defaultRootURL()
        self.fileSystem = fileSystem
        self.maxEvents = max(1, maxEvents)
        self.maxBytes = max(1, maxBytes)
        self.calendar = calendar
    }

    @discardableResult
    public func append(_ event: JournalEvent, frameData: Data? = nil) throws -> JournalEvent {
        let day = dayString(for: event.at)
        let metadataDirectory = rootURL.appendingPathComponent("journal", isDirectory: true)
        let metadataURL = metadataDirectory.appendingPathComponent("\(day).jsonl")
        let existingLines = try readLines(at: metadataURL)

        var storedEvent = event.withFrameRelativePath(nil)
        var frameURL: URL?
        if let frameData {
            let frameDirectory = rootURL
                .appendingPathComponent("journal-frames", isDirectory: true)
                .appendingPathComponent(day, isDirectory: true)
            let framePath = "journal-frames/\(day)/\(event.id).png"
            frameURL = rootURL.appendingPathComponent(framePath)
            do {
                try fileSystem.createDirectory(at: frameDirectory)
                try fileSystem.writeData(frameData, to: frameURL!)
            } catch {
                throw JournalStoreError.frameWriteFailed
            }
            storedEvent = event.withFrameRelativePath(framePath)
        }

        let encodedLine: String
        do {
            encodedLine = try encodeLine(storedEvent)
        } catch {
            if let frameURL { try? fileSystem.removeItem(at: frameURL) }
            throw JournalStoreError.metadataWriteFailed
        }
        guard encodedLine.utf8.count <= maxBytes else {
            if let frameURL { try? fileSystem.removeItem(at: frameURL) }
            throw JournalStoreError.eventTooLarge
        }

        var retained = existingLines
        retained.append(encodedLine)
        var droppedFramePaths: [String] = []
        while retained.count > maxEvents || joinedByteCount(retained) > maxBytes {
            guard retained.count > 1 else { break }
            let removed = retained.removeFirst()
            if let decoded = try? decodeLine(removed), let path = decoded.frameRelativePath {
                droppedFramePaths.append(path)
            }
        }

        for path in droppedFramePaths where path.hasPrefix("journal-frames/") {
            let oldFrameURL = rootURL.appendingPathComponent(path)
            if fileSystem.fileExists(at: oldFrameURL) {
                try? fileSystem.removeItem(at: oldFrameURL)
            }
        }

        do {
            try fileSystem.createDirectory(at: metadataDirectory)
            let data = Data((retained.joined(separator: "\n") + "\n").utf8)
            try fileSystem.writeData(data, to: metadataURL)
        } catch {
            if let frameURL { try? fileSystem.removeItem(at: frameURL) }
            throw JournalStoreError.metadataWriteFailed
        }

        return storedEvent
    }

    public func events(on date: Date) throws -> [JournalEvent] {
        let url = rootURL
            .appendingPathComponent("journal", isDirectory: true)
            .appendingPathComponent("\(dayString(for: date)).jsonl")
        return try readLines(at: url).compactMap { try? decodeLine($0) }
    }

    private func readLines(at url: URL) throws -> [String] {
        guard fileSystem.fileExists(at: url) else { return [] }
        do {
            let data = try fileSystem.readData(at: url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw JournalStoreError.readFailed
            }
            return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        } catch let error as JournalStoreError {
            throw error
        } catch {
            throw JournalStoreError.readFailed
        }
    }

    private func encodeLine(_ event: JournalEvent) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return String(data: try encoder.encode(event), encoding: .utf8)!
    }

    private func decodeLine(_ line: String) throws -> JournalEvent {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(JournalEvent.self, from: Data(line.utf8))
    }

    private func joinedByteCount(_ lines: [String]) -> Int {
        lines.joined(separator: "\n").utf8.count + 1
    }

    private func dayString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("Conduit", isDirectory: true)
    }
}
