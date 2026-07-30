# Conduit — Design Specification

> **Product:** Native macOS AI workspace powered by Gemini  
> **Goal:** Match and exceed ChatGPT, Claude, and Perplexity with deep Google ecosystem integration  
> **Phase:** v1.0

---

## 1. Architecture Overview

```
┌─────────────────────────────────────────────────────────┐
│                     SwiftUI UI                          │
│  ┌──────────┐  ┌──────────┐  ┌──────────────────────┐  │
│  │ Sidebar  │  │   Chat   │  │    Context Panel      │  │
│  └──────────┘  └──────────┘  └──────────────────────┘  │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│                   ViewModels                           │
│         (Presentation logic only)                       │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│              AppState (Actor)                           │
│    Single source of truth for global state             │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│         ContextOrchestrator (Actor)                    │
│    Intent → Context → Plan → Execute → Memory          │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│          Prompt Engineering Layer                      │
│    System prompts, few-shot, tool schema, versioning   │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│          Safety & Validation Layer                     │
│    Confirmation flows, PII filtering, destructive guard│
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│              Caching Layer                             │
│    Gmail/Drive metadata, search results, file chunks   │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│         Background Job Queue (Actor)                   │
│    Embeddings, file indexing, sync, cleanup            │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│              Tool Abstraction Layer                    │
│  ┌─────────┐ ┌─────────┐ ┌─────────┐ ┌─────────────┐  │
│  │FileTool │ │DriveTool│ │GmailTool│ │CalendarTool │  │
│  └─────────┘ └─────────┘ └─────────┘ └─────────────┘  │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│              File Parser Layer                         │
│    PDF, DOCX, chunking, embedding prep                 │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│              Integration Layer                          │
│  ┌──────────────┐  ┌──────────────────────────────────┐ │
│  │ Gemini API   │  │ Google APIs (Drive/Gmail/Cal)    │ │
│  │ Flash/Pro    │  │ OAuth + Service Account          │ │
│  └──────────────┘  └──────────────────────────────────┘ │
└─────────────────────┬───────────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────────┐
│              Storage Layer                             │
│  ┌──────────────────┐  ┌────────────────────────────┐  │
│  │ SQLite + sqlite-vec │ │ UserDefaults (prefs)        │  │
│  │ Vector embeddings │  │ Security-scoped bookmarks   │  │
│  └──────────────────┘  └────────────────────────────┘  │
└─────────────────────────────────────────────────────────┘
```

---

## 2. App Shell

### 2.1 Menu Bar Component
- `NSStatusItem` with custom icon
- Dropdown menu: New Chat, Workspaces, Settings, Quit
- Badge for unread notifications

### 2.2 Floating Window
- `NSPanel` subclass with SwiftUI content
- Behavior: non-activating, floating above other windows
- Size: 600×500 default, resizable (min 400×300)
- Supports full workspace mode (expands to fill screen)

### 2.3 Global Hotkey
- Default: ⌘+Shift+Space (configurable)
- Library: HotKey (Carbon-based)
- Triggers window show/hide toggle

### 2.4 Window Persistence
- Remember last position, size, expanded state
- Restore on app relaunch

---

## 3. Core Data Models

### 3.1 Workspace
```swift
struct Workspace: Identifiable, Codable {
    let id: UUID
    var name: String
    var localFolderBookmark: Data?  // Security-scoped bookmark
    var driveFolderId: String?
    var createdAt: Date
    var lastAccessedAt: Date
}
```

### 3.2 Message (Multimodal)
```swift
struct Message: Identifiable {
    let id: UUID
    let role: MessageRole
    var parts: [MessagePart]
    let timestamp: Date
    var toolCalls: [ToolCall]
    var citations: [Citation]
}

enum MessagePart {
    case text(String)
    case image(Data, String)
    case file(Attachment)
}

enum MessageRole: String, Codable {
    case user
    case assistant
    case system
}
```

### 3.3 ToolCall
```swift
struct ToolCall: Identifiable {
    let id: UUID
    let toolName: String
    let arguments: [String: JSONValue]
    let result: ToolResult?
    let status: ToolStatus
}

enum ToolStatus {
    case pending
    case running
    case completed
    case failed
}
```

### 3.4 Memory
```swift
struct Memory: Identifiable, Codable {
    let id: UUID
    var content: String
    var embedding: [Float]
    var workspaceId: UUID?
    var scope: MemoryScope
    var accessCount: Int
    var lastAccessedAt: Date
    var createdAt: Date
}

enum MemoryScope: String, Codable {
    case session
    case workspace
    case global
}
```

### 3.5 ExecutionPlan & Prompt
```swift
struct ExecutionPlan {
    let model: ModelType
    let steps: [ExecutionStep]
    let maxIterations: Int                  // default 5 for v1
    let terminationConditions: [TerminationCondition]
    let workspaceId: UUID?                  // enforces isolation
}

enum ExecutionStep {
    case llm(prompt: Prompt)
    case tool(toolName: String, input: ToolInput)
    case condition(Condition)
    case replan(reason: String)             // adaptive execution
    case terminate
}

enum TerminationCondition {
    case noToolCall
    case confidenceReached(threshold: Float)
    case maxIterations
    case userRequested
}

struct Prompt {
    let system: String
    let user: String
    let contextBlocks: [ContextBlock]
    let tools: [ToolDefinition]
    let fewShotExamples: [FewShotExample]
}

struct ContextBlock {
    let source: String
    let content: String
    let tokens: Int
}

struct ToolDefinition {
    let name: String
    let description: String
    let parameters: JSONSchema
}

struct FewShotExample {
    let user: String
    let assistant: String
}

enum ModelType {
    case flash
    case pro
}
```

### 3.6 ToolOutput (with confidence)
```swift
struct ToolOutput: Codable {
    let toolName: String
    let result: JSONValue
    let success: Bool
    let error: String?
    let confidence: Float?          // 0.0–1.0, used for replan / escalation
    let tokenCount: Int             // for summarization guard
}
```

---

## 4. AppState Actor
```swift
actor AppState {
    var currentWorkspace: Workspace?
    var workspaces: [Workspace]
    var chatState: ChatState
    var memoryState: MemoryState
    var toolState: ToolExecutionState
    var authState: AuthState
    var settings: AppSettings
    
    func switchWorkspace(_ workspace: Workspace)
    func addMessage(_ message: Message)
    func updateToolStatus(_ toolCallId: UUID, status: ToolStatus)
    func persist()
}
```

---

## 5. Context Orchestrator (Core Pipeline)
```swift
actor ContextOrchestrator {
    private let geminiClient: GeminiClient
    private let tools: [any Tool]
    private let memoryStore: MemoryStore
    private let intentClassifier: IntentClassifier
    private let cache: CacheService
    private let backgroundQueue: BackgroundJobQueue
    private let fileParser: FileParser
    private let safetyLayer: SafetyLayer
    
    func handle(input: UserInput) async -> AsyncStream<StreamEvent> {
        let intent = await intentClassifier.classify(input)
        let context = await gatherContext(for: intent, input: input)
        let model = selectModel(intent: intent, context: context)
        let plan = planExecution(intent: intent, context: context, model: model)
        return await executeAgentLoop(plan: plan, context: context)
    }
}
```

### 5.1 Intent Types
| Intent          | Action                              |
|-----------------|-------------------------------------|
| `question`      | Answer from context/memory          |
| `file_task`     | FileTool operations                 |
| `drive_task`    | DriveTool operations                |
| `gmail_task`    | GmailTool operations                |
| `calendar_task` | CalendarTool operations             |
| `research`      | Search + synthesis                  |
| `workflow`      | Multi-tool agent loop               |
| `general`       | Direct Gemini response              |

### 5.2 Context Priority
1. Workspace memory
2. Recent chat history (last 10 messages)
3. Attached files (local + Drive)
4. Global memory (top k by relevance)
5. Web search (on-demand)

### 5.3 Context Assembly (Deterministic)
**Token Budget Split:**
- System prompt: 10%
- Recent messages: 30%
- Memory (top-k): 20%
- Files (chunked): 30%
- Reserve: 10%

**Rules:**
- Top-K: 5 memories, 3 files max
- Max file chunk: 2 000 tokens
- Deduplication: cosine similarity > 0.92 → drop duplicate
- Every query is workspace-scoped

### 5.4 Prompt Engineering
- Prompts built from `Prompt` struct
- Tool schemas injected as Gemini function-calling JSON schema
- System prompts and few-shot examples loaded from `PromptLibrary` (versioned)

### 5.5 Agent Execution Loop (Fully Adaptive)
```swift
private func executeAgentLoop(plan: ExecutionPlan, context: Context) async -> AsyncStream<StreamEvent> {
    var currentContext = context
    var iteration = 0
    
    while iteration < plan.maxIterations {
        iteration += 1
        
        // 1. Trim context to prevent drift (rolling window)
        currentContext = currentContext.trimToBudget(maxTokens: plan.model.maxTokens * 0.8)
        
        // 2. Build prompt
        let prompt = buildPrompt(from: currentContext, plan: plan)
        
        // 3. Call LLM
        let response = await geminiClient.call(prompt, model: plan.model)
        yield .thinking("Step \(iteration)")
        
        // 4. Handle tool calls or replan
        if let toolCall = response.toolCall {
            guard await safetyLayer.validate(toolCall) else { continue }
            
            let result = await tools.executeWithTimeout(toolCall, timeout: 30.seconds)
            
            // 5. Summarize large tool results
            let summarized = result.summarizeIfNeeded(maxTokens: 2000)
            
            currentContext.append(toolResult: summarized)
            yield .toolResult(...)
            
            // Adaptive replan on low confidence or failure
            if summarized.confidence ?? 1.0 < 0.6 || !summarized.success {
                currentContext.addStep(.replan(reason: "low confidence or tool failure"))
                continue
            }
        } else {
            // Check termination conditions
            if plan.shouldTerminate(after: response, currentContext: currentContext) {
                break
            }
        }
    }
    
    backgroundQueue.enqueue { await memoryStore.storeNewPatterns(...) }
    yield .done
}
```

### 5.6 Model Routing Logic
```swift
private func selectModel(intent: Intent, context: Context) -> ModelType {
    if intent == .workflow || context.tokenCount > 600_000 || context.requiresHighPrecision {
        return .pro
    }
    return .flash
}
```

---

## 6. Tool Abstraction Layer
```swift
protocol Tool {
    var name: String { get }
    var description: String { get }
    var parameters: [ToolParameter] { get }
    var requiresConfirmation: Bool { get }   // default: false
    func execute(input: ToolInput) async throws -> ToolOutput
    func requestUserConfirmation(_ input: ToolInput) async -> Bool
}

struct ToolInput: Codable {
    let toolName: String
    let arguments: [String: JSONValue]
}

struct ToolOutput: Codable {
    let toolName: String
    let result: JSONValue
    let success: Bool
    let error: String?
    let confidence: Float?          // 0.0–1.0
    let tokenCount: Int
}
```
- Destructive tools must return `requiresConfirmation = true`
- Every `ToolInput` includes `workspaceId` for isolation
- All tools implement `executeWithTimeout`

---

## 7. Streaming System
```swift
enum StreamEvent {
    case token(String)
    case toolCall(ToolCall)
    case toolResult(ToolCallId, ToolOutput)
    case thinking(String)
    case done
    case error(Error)
}
```

---

## 8. Memory System
### 8.1 Storage Architecture
- Vector DB: sqlite-vec via GRDB.swift
- Embeddings: Gemini Embedding 2 with `output_dimensionality: 768`

### 8.2 Memory Operations
```swift
actor MemoryStore {
    func store(_ memory: Memory) async throws
    func search(query: String, workspaceId: UUID?, limit: Int) async throws -> [Memory]
    func delete(id: UUID) async throws
    func cleanup(olderThan: Date) async throws
}
```

### 8.3 Write Rules
Store only repeated patterns, explicit saves, or stated preferences.  
Never store sensitive data, temporary calculations, or one-off queries.

### 8.4 Indexing Strategy
- Batch every 10 messages or 60 seconds
- Background queue
- Lazy loading on startup
- Workspace ID enforced on all queries

---

## 9. Authentication
### 9.1 OAuth Flow
- GoogleSignIn SDK
- Scopes: Drive, Gmail, Calendar
- Tokens stored in Keychain

### 9.2 Service Account Flow
- JSON key import
- Domain-wide delegation

### 9.3 Auth State
```swift
enum AuthType { ... }
actor AuthState { ... }
```

---

## 10. UI Components
### 10.1 Sidebar
- Workspace list, add/delete, current indicator

### 10.2 Chat View
- Message list with lazy loading
- Multi-line input (⌘+Enter to send)
- Attachment support
- Streaming display with Markdown + LaTeX + syntax highlighting
- Step-level progress ("Using DriveTool → 3/5 steps")

### 10.3 Context Panel
- Active sources, memory snippets, tool status

### 10.4 Settings View
- Account management, hotkey, model selection, privacy, Plan Debug Mode

---

## 11. Error Handling
```swift
enum AppError: Error { ... }
```
Recovery strategies include retries, re-auth, fallback to reasoning, and user notifications.

---

## 12. File Structure
```
Conduit/
├── App/
├── Core/
│   ├── AppState.swift
│   ├── ContextOrchestrator.swift
│   ├── PromptLibrary.swift
│   └── StreamEvent.swift
├── Models/
├── Tools/
├── Services/
├── Infrastructure/
│   ├── CacheService.swift
│   ├── BackgroundJobQueue.swift
│   └── FileParser.swift
├── Views/
├── Window/
├── Prompts/
│   ├── SystemPrompts.swift
│   └── FewShotExamples.swift
├── Extensions/
└── Resources/
```

---

## 13. Implementation Phases

### Phase 1: Foundation
- App shell, basic chat UI, Gemini streaming, AppState, logging

### Phase 2: Core Pipeline
- ContextOrchestrator, intent classifier, FileTool

### Phase 3: Persistence
- SQLite + sqlite-vec, MemoryStore, embeddings

### Phase 4: Google Integration
- OAuth, DriveTool, GmailTool, CalendarTool

### Phase 4.5: Integration & Safety
- Caching, background jobs, file parser, full agent loop, safety testing

### Phase 5: Polish
- Streaming UI, context panel, settings, debug mode, Sparkle updates

---

## 14. Dependencies (Swift Package Manager)
| Package              | Purpose                              |
|----------------------|--------------------------------------|
| GRDB.swift           | SQLite + sqlite-vec                  |
| google-signin-swift  | OAuth                                |
| HotKey               | Global hotkey                        |
| Sparkle              | Auto-updates                         |
| MarkdownUI           | Rich rendering                       |
| Highlightr           | Syntax highlighting                  |

---

## 15. Non-Negotiables
1. No direct API calls from UI — all via ContextOrchestrator  
2. Flash-first — escalate to Pro only on complexity  
3. Selective memory — only patterns, preferences, long-term facts  
4. User data control — explicit permissions and revocation  
5. Sandbox-first — user-selected folders only  
6. Safety-first — destructive actions require explicit confirmation  
7. Deterministic + Adaptive intelligence — every execution uses a concrete `ExecutionPlan` with agent loop, prompt construction, workspace scoping, runtime replanning, and termination conditions.

---

## 16. Security & Privacy
- Tokens in Keychain  
- Security-scoped bookmarks mandatory  
- PII filtering before memory storage  
- Per-workspace permissions  
- One-click revocation  
- Opt-in audit log only

---

## 17. Performance & Observability
- Structured logging + Telemetry actor  
- Background embedding queue  
- Rate-limit backoff  
- Offline graceful degradation

---

## 18. Testing Strategy
- Unit tests for actors/tools  
- Integration tests for full pipeline  
- UI tests for window/hotkey  
- Privacy regression suite  
- Destructive tool confirmation matrix

---

## 19. Caching Layer
```swift
actor CacheService {
    func getGmailThreads(...) async -> CachedResult?
    func getDriveMetadata(...) async -> CachedResult?
    func cacheSearchResults(...)
}
```
TTL: 5 minutes, with automatic invalidation.

---

## 20. Background Job System
```swift
actor BackgroundJobQueue {
    func enqueue(_ job: BackgroundJob)
}

enum BackgroundJob {
    case generateEmbeddings([String])
    case indexFiles([URL])
    case syncGoogleChanges
    case cleanupOldMemories
}
```

---

## 21. File Processing Pipeline
- PDFKit + DOCX parser  
- Chunking: 1 500–2 000 tokens with 200-token overlap  
- Background indexing on folder changes

---

## 22. Rate Limiting & Cost Guardrails
- Per-session token cap (configurable)  
- Hard fallback to Flash when nearing quota  
- Live cost estimation in Context Panel
