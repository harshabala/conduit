import Foundation

actor ContextOrchestrator {
    private let geminiClient: GeminiClient
    private let toolRegistry: ToolRegistry
    private let memoryStore: MemoryStore
    private let intentClassifier: IntentClassifier
    private let promptLibrary: PromptLibrary
    private let safetyLayer: SafetyLayer
    private let cacheService: CacheService
    private let fileParser: FileParser
    private let contextAssembler: ContextAssembler
    private let backgroundQueue: BackgroundJobQueue
    private let googleFactory: GoogleServiceFactory
    let rateLimitService: RateLimitService
    let offlineService: OfflineService

    init(apiKey: String) {
        let rateLimitService = RateLimitService()
        let offlineService = OfflineService()
        self.rateLimitService = rateLimitService
        self.offlineService = offlineService
        self.geminiClient = GeminiClient(apiKey: apiKey, rateLimitService: rateLimitService)
        self.toolRegistry = ToolRegistry()
        self.memoryStore = MemoryStore()
        self.intentClassifier = IntentClassifier()
        self.promptLibrary = PromptLibrary()
        self.safetyLayer = SafetyLayer()
        self.cacheService = CacheService()
        self.fileParser = FileParser()
        self.contextAssembler = ContextAssembler()
        self.backgroundQueue = BackgroundJobQueue.shared
        self.googleFactory = GoogleServiceFactory()

        Task { [offlineService] in
            await offlineService.startMonitoring()
        }

        setupTools()
    }

    /// Test-only init allowing callers to inject mock rate-limit / offline
    /// services. Network monitoring is NOT started automatically so tests
    /// can control state precisely.
    init(apiKey: String, rateLimitService: RateLimitService, offlineService: OfflineService) {
        self.rateLimitService = rateLimitService
        self.offlineService = offlineService
        self.geminiClient = GeminiClient(apiKey: apiKey, rateLimitService: rateLimitService)
        self.toolRegistry = ToolRegistry()
        self.memoryStore = MemoryStore()
        self.intentClassifier = IntentClassifier()
        self.promptLibrary = PromptLibrary()
        self.safetyLayer = SafetyLayer()
        self.cacheService = CacheService()
        self.fileParser = FileParser()
        self.contextAssembler = ContextAssembler()
        self.backgroundQueue = BackgroundJobQueue.shared
        self.googleFactory = GoogleServiceFactory()

        setupTools()
    }

    private func setupTools() {
        Task {
            let fileTool = FileTool()
            await toolRegistry.register(fileTool)

            await googleFactory.registerTools(with: toolRegistry)
        }
    }

    func handle(input: UserInput) -> AsyncStream<StreamEvent> {
        return AsyncStream { continuation in
            Task {
                let connectionState = await offlineService.connectionState
                switch connectionState {
                case .offline:
                    Logger.context.warning("Refusing Gemini call: device is offline")
                    continuation.yield(.error(.network(.connectionFailed)))
                    continuation.yield(.thinking("You're offline — connect to the network to continue."))
                    continuation.finish()
                    return
                case .degraded(let reason):
                    Logger.context.warning("Proceeding with degraded connection: \(reason)")
                case .online:
                    break
                }

                let intent = await intentClassifier.classify(input)
                let context = await gatherContext(for: intent, input: input)
                let model = selectModel(intent: intent, context: context)
                let plan = ExecutionPlan(model: model, workspaceId: input.workspaceId)

                for await event in await executeAgentLoop(plan: plan, context: context, input: input) {
                    continuation.yield(event)
                }
                continuation.finish()
            }
        }
    }

    private func gatherContext(for intent: Intent, input: UserInput) async -> Context {
        let workspaceId = input.workspaceId ?? UUID()

        let memories = await memoryStore.search(
            query: input.text,
            workspaceId: workspaceId,
            limit: 5
        )

        var fileContexts: [FileContext] = []
        for attachment in input.attachments {
            do {
                let parsed = try await fileParser.parse(url: attachment.url)
                let fileContext = FileContext(
                    id: UUID(),
                    path: attachment.name,
                    content: parsed.content,
                    workspaceId: workspaceId
                )
                fileContexts.append(fileContext)
            } catch {
                Logger.context.warning("Failed to parse file: \(error.localizedDescription)")
            }
        }

        let assembled = contextAssembler.assemble(
            systemPrompt: promptLibrary.systemPrompt,
            recentMessages: [],
            memories: memories,
            files: fileContexts,
            workspaceId: workspaceId
        )

        var blocks: [ContextBlock] = []

        for block in assembled.memoryBlocks {
            blocks.append(block)
        }

        for block in assembled.fileBlocks {
            blocks.append(block)
        }

        let context = Context(blocks: blocks)

        let userId = "default"
        if let cachedData = await cacheService.getSearchResults(userId: userId, query: input.text) {
            Logger.context.debug("Using cached search results")
        }

        return context
    }

    private func selectModel(intent: Intent, context: Context) -> ModelType {
        if intent == .workflow || context.tokenCount > 600_000 {
            return .pro
        }
        return .flash
    }

    private func executeAgentLoop(plan: ExecutionPlan, context: Context, input: UserInput) async -> AsyncStream<StreamEvent> {
        return AsyncStream { continuation in
            Task {
                var currentContext = context
                var iteration = 0
                var accumulatedResponse = ""
                var pendingToolCalls: [ToolCall] = []

                while iteration < plan.maxIterations {
                    iteration += 1

                    continuation.yield(.thinking("Thinking... Step \(iteration)"))

                    let prompt = await promptLibrary.buildPrompt(
                        userInput: input.text,
                        context: currentContext,
                        tools: await toolRegistry.getToolDefinitions()
                    )

                    if let stream = try? await geminiClient.call(prompt: prompt, model: plan.model) {
                        for await event in stream {
                            switch event {
                            case .token(let text):
                                accumulatedResponse += text
                                continuation.yield(.token(text))
                            case .toolCall(let toolCall):
                                pendingToolCalls.append(toolCall)
                            case .toolResult(let id, let output):
                                currentContext.append(toolResult: output)
                                continuation.yield(.toolResult(id, output))
                            case .error(let error):
                                continuation.yield(.error(error))
                                continuation.finish()
                                return
                            case .done:
                                break
                            default:
                                break
                            }
                        }
                    }

                    for toolCall in pendingToolCalls {
                        let safetyResult = await safetyLayer.validate(toolCall: toolCall)

                        switch safetyResult {
                        case .approved:
                            continuation.yield(.toolCall(toolCall))

                            do {
                                let input = ToolInput(
                                    toolName: toolCall.toolName,
                                    arguments: toolCall.arguments,
                                    workspaceId: plan.workspaceId
                                )
                                if let tool = await toolRegistry.getTool(name: toolCall.toolName) {
                                    let output = try await tool.execute(input: input, workspaceId: plan.workspaceId)
                                    continuation.yield(.toolResult(toolCall.id, output))

                                    if let memoryContent = extractMemoryContent(from: output) {
                                        let memory = Memory(
                                            id: UUID(),
                                            content: "Tool \(toolCall.toolName) executed: \(memoryContent)",
                                            embedding: nil,
                                            workspaceId: plan.workspaceId,
                                            scope: .workspace
                                        )
                                        await backgroundQueue.enqueue(.generateEmbeddings(taskId: UUID(), texts: [memory.content]))
                                    }
                                }
                            } catch {
                                let errorOutput = ToolOutput.failure(toolName: toolCall.toolName, error: error.localizedDescription)
                                continuation.yield(.toolResult(toolCall.id, errorOutput))
                            }

                        case .requiresConfirmation(let reason):
                            continuation.yield(.confirmationRequired(toolCall, reason: reason.description))
                            let confirmationResult = await safetyLayer.requestConfirmation(for: toolCall)

                            if confirmationResult == .confirmed {
                                continuation.yield(.toolCall(toolCall))

                                do {
                                    let input = ToolInput(
                                        toolName: toolCall.toolName,
                                        arguments: toolCall.arguments,
                                        workspaceId: plan.workspaceId
                                    )
if let tool = await toolRegistry.getTool(name: toolCall.toolName) {
                                        let output = try await tool.execute(input: input, workspaceId: plan.workspaceId)
                                        continuation.yield(.toolResult(toolCall.id, output))
                                    }
                                } catch {
                                    let errorOutput = ToolOutput.failure(toolName: toolCall.toolName, error: error.localizedDescription)
                                    continuation.yield(.toolResult(toolCall.id, errorOutput))
                                }
                            } else {
                                continuation.yield(.thinking("Tool call cancelled by user"))
                            }

                        case .blocked(let reason):
                            continuation.yield(.blocked(toolCall, reason: reason.description))
                            Logger.safety.warning("Tool blocked: \(reason.description)")
                        }
                    }

                    pendingToolCalls.removeAll()

                    if iteration >= plan.maxIterations {
                        break
                    }
                }

                if !accumulatedResponse.isEmpty {
                    let summaryMemory = Memory(
                        id: UUID(),
                        content: "User query: \(input.text)\nResponse: \(accumulatedResponse.prefix(500))",
                        embedding: nil,
                        workspaceId: plan.workspaceId,
                        scope: .workspace
                    )
                    Task {
    await backgroundQueue.enqueue(.generateEmbeddings(taskId: UUID(), texts: [summaryMemory.content]))
}
                }

                continuation.yield(.done)
            }
        }
    }

    private func extractMemoryContent(from output: ToolOutput) -> String? {
        if case .string(let content) = output.result {
            return content
        }
        return nil
    }
}

actor PromptLibrary {
    let systemPrompt = """
    You are Conduit, an AI assistant integrated with the user's Mac and Google ecosystem.

    Goals:
    - Maximize task completion
    - Use tools when required
    - Minimize cost (prefer Gemini Flash)
    - Maintain memory of important context

    Capabilities:
    - Local files (read, write, organize)
    - Google Drive
    - Gmail
    - Calendar
    - Web search

    Rules:
    - Be precise and actionable
    - Avoid hallucination - use tools when uncertain
    - Prefer action over explanation
    - Escalate to Gemini Pro only when necessary
    """

    func buildPrompt(userInput: String, context: Context, tools: [ToolDefinition]) async -> Prompt {
        return Prompt(
            system: systemPrompt,
            user: userInput,
            contextBlocks: context.blocks,
            tools: tools,
            fewShotExamples: []
        )
    }

    func buildPrompt(userInput: String, assembledContext: AssembledContext, tools: [ToolDefinition]) async -> Prompt {
        var allBlocks: [ContextBlock] = []

        for block in assembledContext.memoryBlocks {
            allBlocks.append(block)
        }

        for block in assembledContext.fileBlocks {
            allBlocks.append(block)
        }

        return Prompt(
            system: assembledContext.system,
            user: userInput,
            contextBlocks: allBlocks,
            tools: tools,
            fewShotExamples: []
        )
    }
}
