import Foundation

struct Memory: Identifiable, Codable, Equatable {
    let id: UUID
    var content: String
    var embedding: [Float]?
    var workspaceId: UUID?
    var scope: MemoryScope
    var accessCount: Int
    var lastAccessedAt: Date
    var createdAt: Date

    init(id: UUID = UUID(), content: String, embedding: [Float]? = nil, workspaceId: UUID? = nil, scope: MemoryScope = .workspace) {
        self.id = id
        self.content = content
        self.embedding = embedding
        self.workspaceId = workspaceId
        self.scope = scope
        self.accessCount = 0
        self.lastAccessedAt = Date()
        self.createdAt = Date()
    }
}

enum MemoryScope: String, Codable, Equatable {
    case session
    case workspace
    case global
}