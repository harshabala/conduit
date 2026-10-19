import ConduitCore
import Foundation

/// Shared Application Support/Conduit root + ISO8601 pretty JSON load/save.
enum AppSupportJSON {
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

    /// Tests point this at a temporary directory so they never touch real user state.
    static var rootOverride: URL?

    static var rootURL: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let root = rootOverride ?? base.appendingPathComponent("Conduit", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func load<T: Decodable>(filename: String) -> T? {
        let url = rootURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            quarantineCorruptFile(at: url)
            return nil
        }
    }

    /// Keep an unreadable state file as `<name>.corrupt-<unix time>` so the next save
    /// cannot silently overwrite the user's data, and record the event in the log.
    private static func quarantineCorruptFile(at url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        do {
            try fm.moveItem(at: url, to: aside)
            ConduitLog.error("State file \(url.lastPathComponent) unreadable; kept as \(aside.lastPathComponent)")
        } catch {
            ConduitLog.error("State file \(url.lastPathComponent) unreadable and could not be set aside")
        }
    }

    /// `~/Library/Application Support/Conduit/Logs` (sidecar log lives here).
    static var logsURL: URL {
        let dir = rootURL.appendingPathComponent("Logs", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func save<T: Encodable>(_ value: T, filename: String) {
        let url = rootURL.appendingPathComponent(filename)
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
