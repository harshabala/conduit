import AppKit
import ConduitCore
import Foundation

/// Owns the native folder picker and security-scoped bookmark lifecycle for
/// explicit memory exports. It never stores or logs an absolute path as the
/// authorization source of truth.
final class MemoryVaultAccess: MemoryVaultAccessing {
    static let bookmarkKey = "conduit.memory_vault_bookmark_v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasConfiguredVault: Bool {
        defaults.data(forKey: Self.bookmarkKey) != nil
    }

    var configuredVaultName: String? {
        guard let url = try? resolveVaultURL() else { return nil }
        return url.lastPathComponent.isEmpty ? nil : url.lastPathComponent
    }

    @discardableResult
    func chooseVault() throws -> String {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Vault"
        guard panel.runModal() == .OK, let url = panel.url else {
            throw MemoryVaultAccessError.unavailable
        }
        guard url.hasDirectoryPath else {
            throw MemoryVaultAccessError.notDirectory
        }
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(bookmark, forKey: Self.bookmarkKey)
        return url.lastPathComponent
    }

    func clearVault() {
        defaults.removeObject(forKey: Self.bookmarkKey)
    }

    func resolveVaultURL() throws -> URL {
        guard let bookmark = defaults.data(forKey: Self.bookmarkKey) else {
            throw MemoryVaultAccessError.notConfigured
        }
        var stale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
        } catch {
            throw MemoryVaultAccessError.unavailable
        }
        guard !stale else { throw MemoryVaultAccessError.staleBookmark }
        guard url.hasDirectoryPath else { throw MemoryVaultAccessError.notDirectory }
        return url
    }

    func beginAccessing(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else {
            throw MemoryVaultAccessError.accessDenied
        }
    }

    func stopAccessing(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}
