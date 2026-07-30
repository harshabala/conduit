import Foundation

struct Prompt: Equatable {
    let system: String
    let user: String
    let contextBlocks: [ContextBlock]
    let tools: [ToolDefinition]
    let fewShotExamples: [FewShotExample]
}

struct ContextBlock: Equatable {
    let source: String
    let content: String
    let tokens: Int

    init(source: String, content: String, tokens: Int = 0) {
        self.source = source
        self.content = content
        self.tokens = tokens > 0 ? tokens : ContextBlock.estimateTokens(content)
    }

    static func estimateTokens(_ text: String) -> Int {
        return (text.count / 4) + 1
    }
}

struct ToolDefinition: Equatable {
    let name: String
    let description: String
    let parameters: [ToolParameter]
}

struct ToolParameter: Equatable {
    let name: String
    let type: String
    let description: String
    let required: Bool
}

struct FewShotExample: Equatable {
    let user: String
    let assistant: String
}

struct Context {
    var blocks: [ContextBlock]
    var tokenCount: Int

    init(blocks: [ContextBlock] = []) {
        self.blocks = blocks
        self.tokenCount = blocks.reduce(0) { $0 + $1.tokens }
    }

    mutating func trimToBudget(maxTokens: Int) -> Context {
        var result = Context()
        var currentTokens = 0
        
        for block in blocks.reversed() {
            if currentTokens + block.tokens <= maxTokens {
                result.blocks.insert(block, at: 0)
                currentTokens += block.tokens
            } else {
                break
            }
        }
        
        result.tokenCount = currentTokens
        return result
    }

    mutating func append(toolResult: ToolOutput) {
        let content = jsonValueToString(toolResult.result)
        let block = ContextBlock(
            source: toolResult.toolName,
            content: content,
            tokens: ContextBlock.estimateTokens(content)
        )
        blocks.append(block)
        tokenCount += block.tokens
    }

    private func jsonValueToString(_ value: JSONValue) -> String {
        switch value {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return String(b)
        case .array(let arr): return arr.map { jsonValueToString($0) }.joined(separator: ", ")
        case .object(let obj): return obj.map { "\($0.key): \(jsonValueToString($0.value))" }.joined(separator: ", ")
        case .null: return "null"
        }
    }
}