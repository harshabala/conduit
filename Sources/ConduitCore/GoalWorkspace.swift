import Foundation

public enum GoalWorkspaceError: Error, Equatable {
    case invalidGoalID
    case pathEscapesWorkspace
}

/// Per-goal folders under `<root>/Goals/<goal id>/`. The sidecar keeps engine state
/// (`goal.json`, `events.jsonl`) there and everything a goal makes under `files/`, so the owner
/// can open it in Finder. Goal ids are validated so a crafted id can never leave `Goals/`.
public struct GoalWorkspace: Sendable {
    public let goalsRoot: URL

    public init(root: URL) {
        goalsRoot = root.appendingPathComponent("Goals", isDirectory: true)
    }

    public static func isValidGoalID(_ id: String) -> Bool {
        guard (1...64).contains(id.count) else { return false }
        return id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    public func directory(forGoalID id: String) throws -> URL {
        guard Self.isValidGoalID(id) else { throw GoalWorkspaceError.invalidGoalID }
        return goalsRoot.appendingPathComponent(id, isDirectory: true)
    }

    public func filesDirectory(forGoalID id: String) throws -> URL {
        try directory(forGoalID: id).appendingPathComponent("files", isDirectory: true)
    }

    /// Creates `Goals/<id>/files/` if needed and returns the files folder.
    @discardableResult
    public func ensure(goalID id: String) throws -> URL {
        let files = try filesDirectory(forGoalID: id)
        try FileManager.default.createDirectory(
            at: files, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        return files
    }

    /// Resolves a relative path inside the goal's `files/`, refusing absolute paths, `..`,
    /// and symlinks that point outside the folder.
    public func resolve(goalID id: String, relativePath: String) throws -> URL {
        let base = try filesDirectory(forGoalID: id).resolvingSymlinksInPath().standardizedFileURL
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"), !relativePath.hasPrefix("~") else {
            throw GoalWorkspaceError.pathEscapesWorkspace
        }
        let candidate = base.appendingPathComponent(relativePath).resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path == base.path || candidate.path.hasPrefix(base.path + "/") else {
            throw GoalWorkspaceError.pathEscapesWorkspace
        }
        return candidate
    }

    /// Relative paths of every regular file the goal has made, sorted.
    public func listFiles(goalID id: String) throws -> [String] {
        let base = try filesDirectory(forGoalID: id)
        guard let walker = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        var out: [String] = []
        let prefix = base.resolvingSymlinksInPath().path + "/"
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let full = url.resolvingSymlinksInPath().path
            if full.hasPrefix(prefix) { out.append(String(full.dropFirst(prefix.count))) }
        }
        return out.sorted()
    }
}
