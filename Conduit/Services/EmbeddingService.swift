import Foundation

actor EmbeddingService {
    private let geminiClient: GeminiClient
    private var cache: [String: [Float]] = [:]
    private let cacheLimit = 1000
    
    init(geminiClient: GeminiClient) {
        self.geminiClient = geminiClient
    }
    
    func generateEmbedding(text: String) async throws -> [Float] {
        let normalizedText = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let cached = cache[normalizedText] {
            return cached
        }
        
        let embedding = try await geminiClient.generateEmbedding(text: text)
        
        addToCache(normalizedText, embedding: embedding)
        
        return embedding
    }
    
    func generateEmbeddings(texts: [String]) async throws -> [[Float]] {
        var embeddings: [[Float]] = []
        
        for text in texts {
            let embedding = try await generateEmbedding(text: text)
            embeddings.append(embedding)
        }
        
        return embeddings
    }
    
    func chunkAndEmbed(text: String, chunkSize: Int = 1500, overlap: Int = 200) async throws -> [(String, [Float])] {
        let chunks = chunkText(text, chunkSize: chunkSize, overlap: overlap)
        var results: [(String, [Float])] = []
        
        for chunk in chunks {
            let embedding = try await generateEmbedding(text: chunk)
            results.append((chunk, embedding))
        }
        
        return results
    }
    
    private func chunkText(_ text: String, chunkSize: Int, overlap: Int) -> [String] {
        let words = text.split(separator: " ")
        var chunks: [String] = []
        var currentChunk: [String] = []
        var currentTokenCount = 0
        
        for word in words {
            let wordTokens = word.count / 4
            
            if currentTokenCount + wordTokens > chunkSize && !currentChunk.isEmpty {
                chunks.append(currentChunk.joined(separator: " "))
                
                let overlapWords = currentChunk.suffix(overlap / 4)
                currentChunk = Array(overlapWords)
                currentTokenCount = overlapWords.reduce(0) { $0 + $1.count / 4 }
            }
            
            currentChunk.append(String(word))
            currentTokenCount += wordTokens
        }
        
        if !currentChunk.isEmpty {
            chunks.append(currentChunk.joined(separator: " "))
        }
        
        return chunks
    }
    
    private func addToCache(_ text: String, embedding: [Float]) {
        if cache.count >= cacheLimit {
            cache.removeAll()
        }
        cache[text] = embedding
    }
    
    func clearCache() {
        cache.removeAll()
    }
}