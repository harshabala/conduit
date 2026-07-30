import Foundation

struct Workspace: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    var name: String
    var localFolderBookmark: Data?
    var driveFolderId: String?
    var createdAt: Date
    var lastAccessedAt: Date

    init(id: UUID = UUID(), name: String, localFolderBookmark: Data? = nil, driveFolderId: String? = nil) {
        self.id = id
        self.name = name
        self.localFolderBookmark = localFolderBookmark
        self.driveFolderId = driveFolderId
        self.createdAt = Date()
        self.lastAccessedAt = Date()
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}