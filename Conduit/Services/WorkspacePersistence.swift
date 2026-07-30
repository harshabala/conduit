import Foundation

actor WorkspacePersistence {
    private let database: DatabaseManager
    
    init(database: DatabaseManager = .shared) {
        self.database = database
    }
    
    func save(_ workspace: Workspace) async throws {
        try await database.saveWorkspace(workspace)
    }
    
    func loadAll() async throws -> [Workspace] {
        return try await database.loadWorkspaces()
    }
    
    func delete(_ workspace: Workspace) async throws {
        try await database.deleteWorkspace(workspace)
    }
    
    func saveMessage(_ message: Message, workspaceId: UUID) async throws {
        try await database.saveMessage(message, workspaceId: workspaceId)
    }
    
    func loadMessages(workspaceId: UUID, limit: Int = 100) async throws -> [Message] {
        return try await database.loadMessages(workspaceId: workspaceId, limit: limit)
    }
    
    func createDefaultWorkspace() async throws -> Workspace {
        let defaultWorkspace = Workspace(name: "General")
        try await save(defaultWorkspace)
        return defaultWorkspace
    }
}
