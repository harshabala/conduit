import Foundation

actor MemoryStore: MemoryStoreProtocol {
    private let database: DatabaseManager
    private let embeddingService: EmbeddingService?
    private let rerankingEnabled: Bool
    private let rrfK: Int = 60
    
    private var recentSearches: [String: [Memory]] = [:]
    private let cacheTTL: TimeInterval = 30.0
    private var cacheTimestamps: [String: Date] = [:]
    
    init(
        database: DatabaseManager = .shared,
        embeddingService: EmbeddingService? = nil,
        rerankingEnabled: Bool = false
    ) {
        self.database = database
        self.embeddingService = embeddingService
        self.rerankingEnabled = rerankingEnabled
    }
    
    func store(_ memory: Memory) async throws {
        var memoryToStore = memory
        
        if memoryToStore.embedding == nil, let service = embeddingService {
            memoryToStore.embedding = try await service.generateEmbedding(text: memory.content)
        }
        
        try await database.saveMemory(memoryToStore)
        
        if let embedding = memoryToStore.embedding {
            try await database.saveMemoryVector(id: memoryToStore.id, embedding: embedding)
        }
        
        clearCache()
    }
    
    func search(query: String, workspaceId: UUID?, limit: Int = 5) async -> [Memory] {
        do {
            return try await hybridSearch(query: query, workspaceId: workspaceId, limit: limit)
        } catch {
            Logger.memory.error("Hybrid search failed: \(error.localizedDescription)")
            return []
        }
    }
    
    func delete(id: UUID) async throws {
        try await database.deleteMemory(id: id)
        clearCache()
    }
    
    func cleanup(olderThan date: Date) async throws {
        try await database.cleanupMemories(olderThan: date)
        clearCache()
    }
    
    func clearSession() {
        clearCache()
    }
    
    func getAll() async -> [Memory] {
        return (try? await database.loadMemories(workspaceId: nil)) ?? []
    }
    
    func hybridSearch(
        query: String,
        workspaceId: UUID?,
        limit: Int = 8,
        minScore: Float = 0.3
    ) async throws -> [Memory] {
        let cacheKey = "\(query)_\(workspaceId?.uuidString ?? "global")"
        if let cached = getCached(key: cacheKey) {
            return cached
        }
        
        let bm25Results = try await database.searchBM25(
            query: query,
            workspaceId: workspaceId,
            limit: limit * 2
        )
        
        let embedding: [Float]
        if let service = embeddingService {
            embedding = try await service.generateEmbedding(text: query)
        } else {
            return bm25Results.prefix(limit).map { $0.memory.toMemory() }
        }
        
        let vectorResults = try await database.searchVector(
            embedding: embedding,
            workspaceId: workspaceId,
            limit: limit * 2
        )
        
        let fused = rrfFusion(bm25: bm25Results, vector: vectorResults, k: rrfK)
        
        let results = fused
            .filter { $0.fusedScore >= minScore }
            .prefix(limit)
            .map { $0.memory.toMemory() }
        
        cache(key: cacheKey, results: results)
        
        return results
    }
    
    private func rrfFusion(
        bm25: [ScoredResult],
        vector: [ScoredResult],
        k: Int
    ) -> [ScoredResult] {
        var scores: [String: (result: ScoredResult, fusedScore: Float)] = [:]
        
        for (rank, item) in bm25.enumerated() {
            let score = 1.0 / Float(rank + k)
            if let existing = scores[item.id.uuidString] {
                scores[item.id.uuidString] = (existing.result, existing.fusedScore + score)
            } else {
                scores[item.id.uuidString] = (item, score)
            }
        }
        
        for (rank, item) in vector.enumerated() {
            let score = 1.0 / Float(rank + k)
            if let existing = scores[item.id.uuidString] {
                scores[item.id.uuidString] = (existing.result, existing.fusedScore + score)
            } else {
                scores[item.id.uuidString] = (item, score)
            }
        }
        
        return scores.values
            .sorted { $0.fusedScore > $1.fusedScore }
            .map { ScoredResult(id: $0.result.id, memory: $0.result.memory, bm25Score: $0.result.bm25Score, vectorScore: $0.result.vectorScore, fusedScore: $0.fusedScore) }
    }
    
    private func getCached(key: String) -> [Memory]? {
        guard let timestamp = cacheTimestamps[key],
              Date().timeIntervalSince(timestamp) < cacheTTL else {
            return nil
        }
        return recentSearches[key]
    }
    
    private func cache(key: String, results: [Memory]) {
        recentSearches[key] = results
        cacheTimestamps[key] = Date()
        
        if recentSearches.count > 100 {
            let oldest = cacheTimestamps.sorted { $0.value < $1.value }.prefix(50)
            for (key, _) in oldest {
                recentSearches.removeValue(forKey: key)
                cacheTimestamps.removeValue(forKey: key)
            }
        }
    }
    
    func clearCache() {
        recentSearches.removeAll()
        cacheTimestamps.removeAll()
    }
}

extension MemoryRecord {
    func toMemory() -> Memory {
        Memory(
            id: UUID(uuidString: id)!,
            content: content,
            embedding: nil,
            workspaceId: workspaceId.flatMap { UUID(uuidString: $0) },
            scope: MemoryScope(rawValue: scope) ?? .workspace
        )
    }
}
