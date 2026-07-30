import Foundation

struct FileContext: Equatable {
    let id: UUID
    let path: String
    let content: String
    let workspaceId: UUID
}

struct ContextAssembler {
    let maxTokens: Int
    let budget: TokenBudget

    struct TokenBudget {
        let systemPercent: Double
        let messagesPercent: Double
        let memoryPercent: Double
        let filesPercent: Double
        let reservePercent: Double

        static let standard = TokenBudget(
            systemPercent: 0.10,
            messagesPercent: 0.30,
            memoryPercent: 0.20,
            filesPercent: 0.30,
            reservePercent: 0.10
        )
    }

    init(maxTokens: Int = 30000, budget: TokenBudget = .standard) {
        self.maxTokens = maxTokens
        self.budget = budget
    }

    func assemble(
        systemPrompt: String,
        recentMessages: [Message],
        memories: [Memory],
        files: [FileContext],
        workspaceId: UUID
    ) -> AssembledContext {
        var systemPrompt = systemPrompt
        let effectiveMaxTokens = Int(Double(maxTokens) * (1.0 - budget.reservePercent))

        var systemTokens = ContextBlock.estimateTokens(systemPrompt)
        var messageBlocks = buildMessageBlocks(recentMessages)
        var memoryBlocks = buildMemoryBlocks(memories, workspaceId: workspaceId)
        var fileBlocks = buildFileBlocks(files, workspaceId: workspaceId)

        let systemBudget = Int(Double(effectiveMaxTokens) * budget.systemPercent)
        let messagesBudget = Int(Double(effectiveMaxTokens) * budget.messagesPercent)
        let memoryBudget = Int(Double(effectiveMaxTokens) * budget.memoryPercent)
        let filesBudget = Int(Double(effectiveMaxTokens) * budget.filesPercent)

        if systemTokens > systemBudget {
            systemPrompt = trimToTokens(systemPrompt, maxTokens: systemBudget)
            systemTokens = ContextBlock.estimateTokens(systemPrompt)
        }

        messageBlocks = trimContextBlocks(messageBlocks, to: messagesBudget)
        memoryBlocks = deduplicateAndTrim(memoryBlocks, to: memoryBudget, maxItems: 5)
        fileBlocks = deduplicateAndTrim(fileBlocks, to: filesBudget, maxItems: 3)

        let totalTokens = systemTokens
            + messageBlocks.reduce(0) { $0 + $1.tokens }
            + memoryBlocks.reduce(0) { $0 + $1.tokens }
            + fileBlocks.reduce(0) { $0 + $1.tokens }

        let utilization = Double(totalTokens) / Double(maxTokens)

        return AssembledContext(
            system: systemPrompt,
            recentMessages: extractMessages(from: messageBlocks, original: recentMessages),
            memoryBlocks: memoryBlocks,
            fileBlocks: fileBlocks,
            totalTokens: totalTokens,
            tokenBudget: budget,
            utilization: utilization
        )
    }

    private func buildMessageBlocks(_ messages: [Message]) -> [ContextBlock] {
        return messages.map { message in
            let content = message.parts.compactMap { part -> String? in
                if case .text(let text) = part {
                    return text.isEmpty ? nil : text
                }
                return nil
            }.joined(separator: "\n")

            let source = "message:\(message.id.uuidString.prefix(8))"
            return ContextBlock(source: source, content: content)
        }
    }

    private func buildMemoryBlocks(_ memories: [Memory], workspaceId: UUID) -> [ContextBlock] {
        return memories
            .filter { $0.workspaceId == workspaceId || $0.scope == .global }
            .prefix(5)
            .map { memory in
                ContextBlock(
                    source: "memory:\(memory.id.uuidString.prefix(8))",
                    content: memory.content
                )
            }
    }

    private func buildFileBlocks(_ files: [FileContext], workspaceId: UUID) -> [ContextBlock] {
        return files
            .filter { $0.workspaceId == workspaceId }
            .prefix(3)
            .flatMap { file -> [ContextBlock] in
                return chunkFileContent(file)
            }
    }

    private func chunkFileContent(_ file: FileContext) -> [ContextBlock] {
        let maxChunkTokens = 2000
        let content = file.content
        let tokens = ContextBlock.estimateTokens(content)

        if tokens <= maxChunkTokens {
            return [ContextBlock(source: "file:\(file.path)", content: content)]
        }

        var chunks: [ContextBlock] = []
        let charsPerChunk = maxChunkTokens * 4
        var offset = 0

        while offset < content.count {
            let startIndex = content.index(content.startIndex, offsetBy: offset)
            let endOffset = min(offset + charsPerChunk, content.count)
            let endIndex = content.index(content.startIndex, offsetBy: endOffset)
            let chunkContent = String(content[startIndex..<endIndex])

            let chunkNum = chunks.count + 1
            let source = "file:\(file.path) [chunk \(chunkNum)]"
            chunks.append(ContextBlock(source: source, content: chunkContent))

            offset = endOffset
        }

        return chunks
    }

    private func trimToTokens(_ text: String, maxTokens: Int) -> String {
        guard ContextBlock.estimateTokens(text) > maxTokens else { return text }

        var low = 0
        var high = text.count
        var result = text

        while low < high {
            let mid = (low + high + 1) / 2
            let endIndex = text.index(text.startIndex, offsetBy: mid)
            let trimmed = String(text[..<endIndex])

            if ContextBlock.estimateTokens(trimmed) <= maxTokens {
                result = trimmed
                low = mid
            } else {
                high = mid - 1
            }
        }

        return result
    }

    private func trimContextBlocks(_ blocks: [ContextBlock], to maxTokens: Int) -> [ContextBlock] {
        var result: [ContextBlock] = []
        var currentTokens = 0

        for block in blocks {
            if currentTokens + block.tokens <= maxTokens {
                result.append(block)
                currentTokens += block.tokens
            }
        }

        return result
    }

    private func deduplicateAndTrim(_ blocks: [ContextBlock], to maxTokens: Int, maxItems: Int) -> [ContextBlock] {
        var result: [ContextBlock] = []
        var currentTokens = 0
        var itemCount = 0

        for block in blocks {
            if itemCount >= maxItems { break }

            let isDuplicate = result.contains { existing in
                similarity(block.content, existing.content) > 0.92
            }

            if !isDuplicate && currentTokens + block.tokens <= maxTokens {
                result.append(block)
                currentTokens += block.tokens
                itemCount += 1
            }
        }

        return result
    }

    private func similarity(_ text1: String, _ text2: String) -> Double {
        let words1 = Set(text1.lowercased().split(separator: " ").map(String.init))
        let words2 = Set(text2.lowercased().split(separator: " ").map(String.init))

        guard !words1.isEmpty && !words2.isEmpty else { return 0 }

        let intersection = words1.intersection(words2).count
        let union = words1.union(words2).count

        return Double(intersection) / Double(union)
    }

    private func extractMessages(from blocks: [ContextBlock], original: [Message]) -> [Message] {
        return Array(original.prefix(blocks.count))
    }
}

struct AssembledContext {
    let system: String
    let recentMessages: [Message]
    let memoryBlocks: [ContextBlock]
    let fileBlocks: [ContextBlock]
    let totalTokens: Int
    let tokenBudget: ContextAssembler.TokenBudget
    let utilization: Double

    var fullPrompt: String {
        var parts: [String] = []

        if !system.isEmpty {
            parts.append("=== SYSTEM ===\n\(system)")
        }

        for block in memoryBlocks {
            parts.append("=== MEMORY [\(block.source)] ===\n\(block.content)")
        }

        for block in fileBlocks {
            parts.append("=== FILE [\(block.source)] ===\n\(block.content)")
        }

        for message in recentMessages {
            let role = message.role.rawValue
            let content = message.parts.compactMap { part -> String? in
                if case .text(let text) = part { return text.isEmpty ? nil : text }
                return nil
            }.joined(separator: "\n")

            if !content.isEmpty {
                parts.append("=== \(role.uppercased()) ===\n\(content)")
            }
        }

        return parts.joined(separator: "\n\n")
    }
}
