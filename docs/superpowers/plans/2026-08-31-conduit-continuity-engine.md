# Conduit Continuity Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn Conduit into a production-grade, local-first continuity engine with durable objective context, truthful engine execution and cancellation, a unified side-rail, the canonical Conduit mark, and the approved Material Reveal motion system.

**Architecture:** Keep one authoritative continuity domain in a versioned SQLite store under Application Support. Route every provider through a typed `ExecutionEngine` contract and state machine. Derive Work, Chat, Actions, menu-bar state, and motion from one `ContinuitySnapshot`, while keeping credentials in Keychain and consequential actions approval-gated.

**Tech Stack:** Swift 5.9, SwiftUI, AppKit, Combine, CryptoKit, SQLite3 through a SwiftPM system-library target, Python 3 standard library sidecar, XCTest, `unittest`, GitHub Actions, shell release verification.

---

## Working rules

- Work only in `/Users/harshabalakrishnan/.config/superpowers/worktrees/Conduit/fix-all-review-issues` on `codex/fix-all-review-issues`.
- Preserve unrelated user changes. Before every task run `git -c core.fsmonitor=false --no-optional-locks status --short`.
- For each task: add the failing test first, confirm the intended failure, implement the smallest complete behavior, rerun focused checks, then run the task gate.
- Every task receives two independent reviews before the next task: specification compliance, then code quality. Resolve every Critical and Important finding.
- Never persist credentials, authorization headers, raw clipboard contents, secure-field values, or full prompts by default.
- Never claim an engine run is stopped until process exit is confirmed.
- Treat provider text, window titles, snippets, and attachment names as untrusted delimited input.
- Motion must never block interaction and must have a Reduce Motion branch.
- After any package build, quit the running Conduit process and launch the new `dist/Conduit.app` as required by `AGENTS.md`.
- Swift tests require a full Xcode toolchain. If this host still reports `no such module 'XCTest'`, record that environment limitation, run `swift build`, and rely on the CI test job for the XCTest gate; do not report those tests as locally passing.

## Target file map

| Responsibility | Files |
|---|---|
| Protocol and engine state | `Sources/ConduitCore/RuntimeProtocol.swift`, `Sources/ConduitCore/ExecutionEngine.swift` |
| Runtime adapters and lifecycle | `Sources/Conduit/Bridges/RuntimeManager.swift`, `Sources/Conduit/Bridges/SidecarHTTPClient.swift`, `Sources/Conduit/Bridges/SidecarExecutionEngine.swift` |
| Hermes process ownership | `Sidecar/conduit_runtime/super_engines.py`, `Sidecar/conduit_runtime/server.py` |
| Continuity records | `Sources/Conduit/Models/ContinuityDomain.swift`, existing `WorkDomain.swift` and `ActionDomain.swift` |
| Durable storage | `Sources/CSQLite/module.modulemap`, `Sources/CSQLite/shim.h`, `Sources/Conduit/Services/ContinuityStore.swift`, `Sources/Conduit/Services/SQLiteContinuityStore.swift`, `Sources/Conduit/Services/LegacyContinuityMigrator.swift` |
| Product orchestration | `Sources/Conduit/Services/ContinuityService.swift`, `Sources/Conduit/Core/AppModel.swift` |
| Bounded context and approvals | `Sources/Conduit/Services/ContextPackBuilder.swift`, `Sources/Conduit/Services/ApprovalDigest.swift`, `Sources/Conduit/Services/ActionPipeline.swift`, `Sources/Conduit/Platform/FocusSensor.swift` |
| Identity and motion | `Sources/Conduit/Shell/ConduitMark.swift`, `Sources/Conduit/Shell/ConduitMotion.swift`, `Sources/Conduit/Platform/ConduitMarkRenderer.swift`, `Sources/Conduit/Platform/BrandAssets.swift`, `Sources/Conduit/Shell/MenuBarController.swift` |
| Unified product surfaces | `RailRootView.swift`, `ContinuityHeaderView.swift`, `ContinuityCardView.swift`, `WorkView.swift`, `ChatView.swift`, `ActionsView.swift`, `OnboardingView.swift`, `SettingsView.swift`, `SuperView.swift` |
| Release and evidence | `Package.swift`, `scripts/build.sh`, `scripts/smoke_protocol.sh`, `scripts/verify_release.sh`, `.github/workflows/ci.yml`, `Sources/Conduit/Resources/Info.plist`, `docs/RELEASE_CHECKLIST.md` |

## Task 1: Make Hermes cancellation race-safe and SSE framing strict

**Files:**

- Modify: `Sidecar/conduit_runtime/super_engines.py`
- Modify: `Sidecar/conduit_runtime/server.py`
- Modify: `Sidecar/tests/test_server.py`
- Modify: `Sources/Conduit/Bridges/SidecarHTTPClient.swift`
- Modify: `Sources/Conduit/Bridges/RuntimeManager.swift`
- Modify: `Sources/ConduitCore/RuntimeProtocol.swift`
- Modify: `Tests/ConduitTests/RuntimeSSEParserTests.swift`
- Modify: `Tests/ConduitTests/RuntimeTerminationTests.swift`

- [ ] Add adversarial Python tests for cancellation before registration, a TERM survivor that exits after KILL, a process that survives both waits, retry after termination failure, and duplicate run IDs.

```python
def test_cancel_before_registration_is_not_lost(self):
    registry = HermesRunRegistry(term_grace_seconds=0.01, kill_grace_seconds=0.01)
    self.assertEqual(registry.cancel("run-race")["status"], "pending")
    process = mock.Mock()
    process.poll.side_effect = [None, 0, 0]
    process.wait.return_value = 0

    result = registry.register("run-race", process)

    self.assertEqual(result["status"], "confirmed_stopped")
    process.terminate.assert_called_once_with()

def test_survivor_is_retained_for_retry(self):
    registry = HermesRunRegistry(term_grace_seconds=0.01, kill_grace_seconds=0.01)
    process = mock.Mock()
    process.poll.return_value = None
    process.wait.side_effect = subprocess.TimeoutExpired("hermes", 0.01)
    registry.reserve("run-stuck")
    registry.register("run-stuck", process)

    result = registry.cancel("run-stuck")

    self.assertEqual(result["status"], "termination_failed")
    self.assertTrue(registry.contains("run-stuck"))
```

- [ ] Run `python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v`; expect the new registry tests to fail because the current dictionary pops before confirmed exit and has no pending-cancel state.

- [ ] Replace `_ACTIVE_HERMES_PROCESSES` with one lock-owned registry that reserves IDs before `Popen`, persists cancellation intent, and removes a process only after confirmed exit.

```python
@dataclass
class HermesRunSlot:
    process: Optional[subprocess.Popen] = None
    cancel_requested: bool = False
    terminal_status: Optional[str] = None
    detail: str = ""

class HermesRunRegistry:
    def __init__(self, term_grace_seconds: float = 2.0, kill_grace_seconds: float = 2.0):
        self._slots: Dict[str, HermesRunSlot] = {}
        self._condition = threading.Condition()
        self._term_grace_seconds = term_grace_seconds
        self._kill_grace_seconds = kill_grace_seconds

    def reserve(self, run_id: str) -> Dict[str, Any]:
        with self._condition:
            slot = self._slots.setdefault(run_id, HermesRunSlot())
            if slot.process is not None and slot.process.poll() is None:
                return {"status": "duplicate", "run_id": run_id}
            return {"status": "reserved", "run_id": run_id,
                    "cancel_requested": slot.cancel_requested}
```

`register` must read `cancel_requested` while holding the same condition lock, notify waiters, and immediately terminate a newly registered process when cancellation was already requested. `_terminate_process` must return `confirmed_stopped`, `already_exited`, or `termination_failed`; it must never synthesize success from a mocked or live survivor.

- [ ] Make `hermes_chat` reserve the `run_id` before process launch, reject overlap, register atomically, and call `finish` in `finally` only after `poll()` confirms exit.

- [ ] Return a typed cancellation payload from `/v1/super/hermes/cancel`.

```json
{"run_id":"run-1","status":"confirmed_stopped","confirmed":true,"retryable":false,"message":"Hermes stopped."}
```

Allowed statuses are `confirmed_stopped`, `already_exited`, `pending`, `termination_failed`, and `not_found`.

- [ ] Add a Swift `HermesCancellationResultDTO` and make the client timeout exceed the sidecar's full TERM and KILL window.

```swift
struct HermesCancellationResultDTO: Decodable, Equatable, Sendable {
    let runID: String?
    let status: String
    let confirmed: Bool
    let retryable: Bool
    let message: String

    enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case status, confirmed, retryable, message
    }
}

func cancelHermesRun(runID: String) async throws -> HermesCancellationResultDTO {
    let data = try await post(
        path: "/v1/super/hermes/cancel",
        body: ["run_id": runID],
        timeoutInterval: 7
    )
    return try JSONDecoder().decode(HermesCancellationResultDTO.self, from: data)
}
```

- [ ] Keep Chat and Advanced in `cancelling` until `confirmed == true`; on `pending` retry with bounded backoff, and on `termination_failed` preserve the run ID plus an explicit retry action.

- [ ] Add a parser test rejecting bare JSON and remove the permissive branch.

```swift
func testRejectsBareJSONWithoutSSEDataField() {
    let result = RuntimeSSEParser.parse(
        line: #"{"type":"assistant.delta","payload":{"text":"unsafe"}}"#
    )
    guard case .event(.malformed("Unexpected SSE field")) = result else {
        return XCTFail("Bare JSON must not be accepted as SSE")
    }
}
```

- [ ] Run `python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v`; expect all tests to pass.
- [ ] Run `swift test --filter RuntimeSSEParserTests` and `swift test --filter RuntimeTerminationTests`; expect zero failures on a full Xcode toolchain.
- [ ] Run `swift build`; expect `Build complete!`.
- [ ] Commit with `git add Sidecar Sources Tests && git commit -m "fix: make engine cancellation truthful"`.

## Task 2: Add the typed engine contract and authoritative run state machine

**Files:**

- Create: `Sources/ConduitCore/ExecutionEngine.swift`
- Create: `Sources/Conduit/Bridges/SidecarExecutionEngine.swift`
- Modify: `Sources/Conduit/Bridges/RuntimeManager.swift`
- Modify: `Sources/Conduit/Bridges/SidecarHTTPClient.swift`
- Modify: `Sources/Conduit/Core/AppModel.swift`
- Create: `Tests/ConduitTests/ExecutionEngineTests.swift`

- [ ] Add tests proving allowed transitions, rejecting illegal transitions, requiring an explicit terminal event, and keeping cancellation nonterminal until confirmation.

```swift
func testCancellingRequiresConfirmedCancellation() throws {
    var machine = EngineRunStateMachine(initial: .responding)
    try machine.consume(.cancelling)
    XCTAssertEqual(machine.state, .cancelling)
    XCTAssertThrowsError(try machine.consume(.completed))
    try machine.consume(.cancelled(.confirmedStopped))
    XCTAssertEqual(machine.state, .cancelled)
}

func testEOFWithoutTerminalEventIsFailure() {
    var tracker = EngineEventTracker()
    tracker.consume(.contentDelta("partial"))
    XCTAssertEqual(tracker.endOfStream(), .failed(.interrupted))
}
```

- [ ] Run `swift test --filter ExecutionEngineTests`; expect compilation failure because the engine contract does not exist.

- [ ] Add the shared protocol and value types in `ConduitCore`.

```swift
public protocol ExecutionEngine: Sendable {
    var id: String { get }
    func readiness() async -> EngineReadiness
    func start(_ request: EngineRequest) -> AsyncStream<EngineEvent>
    func cancel(runID: UUID) async -> CancellationResult
}

public enum EngineRunState: String, Codable, Sendable {
    case idle, preparing, thinking, responding, awaitingApproval
    case cancelling, cancelled, completed, failed
}

public enum EngineEvent: Sendable, Equatable {
    case preparing
    case thinking
    case contentDelta(String)
    case contentCompleted(String)
    case approvalRequired(ApprovalRequirement)
    case actionProgress(ActionProgress)
    case completed
    case failed(EngineFailure)
    case cancelling
    case cancelled(CancellationResult)
}

public struct ApprovalRequirement: Sendable, Equatable {
    public let digest: String
    public let actionKind: String
    public let targetSummary: String
    public let riskSummary: String
}

public struct ActionProgress: Sendable, Equatable {
    public let completedUnits: Int
    public let totalUnits: Int?
    public let summary: String
}
```

`EngineRunStateMachine.consume` must implement the exact transitions from the approved design and return a typed `invalidTransition(from:event:)` error for all others.

- [ ] Implement `SidecarExecutionEngine` as the sole adapter from SSE and Hermes cancellation DTOs to typed engine events. It must emit `.failed(.interrupted)` on EOF without `done`, and `.cancelled` only for confirmed stop or already-exited results.
- [ ] Refactor `RuntimeManager` so UI state, stored run state, and menu-bar state consume the same `EngineEvent` sequence instead of provider-specific booleans.
- [ ] Preserve interrupted prompt text and its bounded context digest for retry; do not append a duplicate user message.
- [ ] Run `swift test --filter ExecutionEngineTests`, `swift test --filter RuntimeSSEParserTests`, and `swift build`; expect all available checks to pass.
- [ ] Commit with `git add Sources Tests && git commit -m "refactor: unify execution engine state"`.

## Task 3: Introduce the versioned SQLite continuity store

**Files:**

- Modify: `Package.swift`
- Create: `Sources/CSQLite/module.modulemap`
- Create: `Sources/CSQLite/shim.h`
- Create: `Sources/Conduit/Models/ContinuityDomain.swift`
- Create: `Sources/Conduit/Services/ContinuityStore.swift`
- Create: `Sources/Conduit/Services/SQLiteContinuityStore.swift`
- Create: `Tests/ConduitTests/ContinuityStoreTests.swift`

- [ ] Add the SQLite system-library target and executable dependency.

```swift
.systemLibrary(
    name: "CSQLite",
    pkgConfig: "sqlite3",
    providers: [.brew(["sqlite3"])]
),
.executableTarget(
    name: "Conduit",
    dependencies: ["ConduitCore", "CSQLite"],
    path: "Sources/Conduit",
    exclude: ["Resources"]
)
```

`Sources/CSQLite/shim.h` contains `#include <sqlite3.h>`. The module map exports the shim and links `sqlite3` without an SDK-specific absolute header path.

- [ ] Add Codable, Sendable domain records for `ContinuityEvent`, `ContextSnapshot`, `EngineRun`, `ApprovalRecord`, `ActionEvidence`, and `SessionSummary`. Reuse `Objective` after adding `updatedAt` with backward-compatible decoding.

```swift
struct ContinuityEvent: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let objectiveID: String
    let kind: ContinuityEventKind
    let timestamp: Date
    let source: ContinuitySource
    let summary: String
    let metadata: [String: String]
}

enum ContextSensitivity: String, Codable, Sendable {
    case metadataOnly, userApprovedSnippet
}
```

- [ ] Add store tests using a temporary database for schema creation, transaction rollback, chronological event ordering, persistence across reopen, integrity check, objective deletion, Delete All Local History, and retention compaction.

```swift
func testTransactionRollsBackEveryRecordWhenOneWriteFails() async throws {
    let store = try SQLiteContinuityStore(url: temporaryDatabaseURL())
    let objective = Objective.create(title: "Ship Conduit")
    do {
        try await store.transaction { transaction in
            try transaction.upsert(objective)
            try transaction.insert(invalidEventWithMissingObjective())
        }
        XCTFail("The invalid event should roll back the transaction")
    } catch {
        XCTAssertFalse(String(describing: error).isEmpty)
    }
    XCTAssertTrue(try await store.objectives().isEmpty)
}
```

- [ ] Run `swift test --filter ContinuityStoreTests`; expect failures before the store is implemented.

- [ ] Implement `SQLiteContinuityStore` as an actor. Open with `SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX`, enable `PRAGMA foreign_keys = ON`, `journal_mode = WAL`, and `synchronous = FULL`, and use prepared statements for every value.

- [ ] Create schema version 1 in one migration transaction with explicit tables and indexes:

```sql
CREATE TABLE schema_meta(version INTEGER NOT NULL);
CREATE TABLE continuity_records(
  kind TEXT NOT NULL,
  id TEXT NOT NULL,
  objective_id TEXT,
  created_at REAL NOT NULL,
  payload_json BLOB NOT NULL,
  PRIMARY KEY(kind, id)
);
CREATE INDEX continuity_records_objective_time
ON continuity_records(objective_id, created_at, kind);
```

Validate foreign ownership in the transaction layer before insertion and encode payloads with one configured `JSONEncoder` using ISO-8601 dates and sorted keys.

- [ ] Implement typed store errors for open, migration, prepare, bind, step, decode, integrity, and transaction failures. A read/decode failure must surface; it must not return an empty array.
- [ ] Implement retention defaults: metadata context 30 days, approved snippets 7 days unless pinned, engine transition records 30 days, action evidence and objective summaries retained with the objective. Compaction must run in one transaction.
- [ ] Run `swift test --filter ContinuityStoreTests` and `swift build`; expect all available checks to pass.
- [ ] Commit with `git add Package.swift Sources/CSQLite Sources/Conduit/Models Sources/Conduit/Services Tests && git commit -m "feat: add durable continuity store"`.

## Task 4: Migrate legacy objective, session, and action data idempotently

**Files:**

- Create: `Sources/Conduit/Services/LegacyContinuityMigrator.swift`
- Modify: `Sources/Conduit/Services/ObjectiveStore.swift`
- Modify: `Sources/Conduit/Services/ActionStore.swift`
- Modify: `Sources/Conduit/Services/WorkGraphService.swift`
- Modify: `Sources/Conduit/Core/AppModel.swift`
- Modify: `Sources/Conduit/App/AppDelegate.swift`
- Create: `Tests/ConduitTests/LegacyContinuityMigratorTests.swift`

- [ ] Add fixtures and tests for a successful import, repeated launch, malformed legacy JSON, partial data, and rollback on a failed continuity write.

```swift
func testMigrationIsIdempotentAndLeavesLegacyFilesUntouched() async throws {
    let migrator = makeMigratorWithOneLegacyObjective()
    try await migrator.runIfNeeded()
    try await migrator.runIfNeeded()

    XCTAssertEqual(try await store.objectives().count, 1)
    XCTAssertTrue(fileManager.fileExists(atPath: legacyObjectivesURL.path))
    XCTAssertEqual(try await store.metadataValue(for: "legacy_import_v1"), "complete")
}
```

- [ ] Run `swift test --filter LegacyContinuityMigratorTests`; expect failure because no migrator exists.
- [ ] Implement one atomic migration that imports objectives, sessions as `SessionSummary` plus continuity events, and action rows as approval/evidence records. Set `legacy_import_v1=complete` only in the same successful transaction.
- [ ] Leave legacy JSON files intact as recovery evidence. Stop reading them after the migration marker is committed.
- [ ] Change app startup to an explicit async bootstrap state: `loading`, `ready`, or `failed(ContinuityStoreError)`. A bootstrap failure shows recovery UI and blocks destructive persistence.
- [ ] Keep `WorkGraphService` temporarily as a compatibility facade over `ContinuityService`; remove direct JSON writes from runtime paths.
- [ ] Run the migration tests, `ObjectivePersistenceTests`, and `swift build`; expect all available checks to pass.
- [ ] Commit with `git add Sources Tests && git commit -m "feat: migrate local work history"`.

## Task 5: Build the continuity service and one authoritative snapshot

**Files:**

- Create: `Sources/Conduit/Services/ContinuityService.swift`
- Modify: `Sources/Conduit/Core/AppModel.swift`
- Create: `Sources/Conduit/Shell/ContinuityHeaderView.swift`
- Create: `Sources/Conduit/Shell/ContinuityCardView.swift`
- Modify: `Sources/Conduit/Shell/RailRootView.swift`
- Modify: `Sources/Conduit/Shell/WorkView.swift`
- Modify: `Sources/Conduit/Shell/ChatView.swift`
- Modify: `Sources/Conduit/Shell/ActionsView.swift`
- Modify: `Sources/Conduit/Shell/SuperView.swift`
- Create: `Tests/ConduitTests/ContinuityServiceTests.swift`

- [ ] Add service tests for active-objective invariants, event ordering, next-step derivation, run-state projection, and persistence errors.

```swift
struct ContinuitySnapshot: Equatable, Sendable {
    let objective: Objective?
    let recentEvents: [ContinuityEvent]
    let contextCount: Int
    let lastMeaningfulChange: Date?
    let nextStep: String?
    let activeRun: EngineRun?
    let pendingApprovalCount: Int
    let persistenceState: PersistenceState
}
```

```swift
func testSnapshotUsesOneActiveObjectiveAcrossEverySurface() async throws {
    let service = makeService()
    let objective = try await service.createObjective(title: "Finish release")
    try await service.record(.nextStep("Run the release check"), for: objective.id)

    let snapshot = try await service.snapshot()

    XCTAssertEqual(snapshot.objective?.id, objective.id)
    XCTAssertEqual(snapshot.nextStep, "Run the release check")
}
```

- [ ] Run `swift test --filter ContinuityServiceTests`; expect failure before the service exists.
- [ ] Implement `ContinuityService` as the only writer for active-objective state and continuity records. Every mutation must update the database first and publish a new snapshot only after commit.
- [ ] Reduce `AppModel` to presentation, user input, navigation, and service projections. Remove duplicate arrays and booleans that can be derived from `ContinuitySnapshot` or `EngineRunState`.
- [ ] Add `ContinuityHeaderView` across every primary tab with objective title/status, context count, last change, current run text, stateful mark, and one Continue button.
- [ ] Add `ContinuityCardView` with exactly three visible sections: `What changed`, `Next step`, and `Context in use`. Keep engine setup and diagnostics out of this card.
- [ ] Make Work, Chat, and Actions read the same snapshot. Keep Advanced secondary and rename user-facing `Super` labels to `Advanced` or `Engines`.
- [ ] Run `swift test --filter ContinuityServiceTests`, `swift test --filter ObjectivePersistenceTests`, and `swift build`; expect all available checks to pass.
- [ ] Commit with `git add Sources Tests && git commit -m "feat: unify continuity product state"`.

## Task 6: Implement the canonical Conduit mark and Material Reveal

**Files:**

- Create: `Sources/Conduit/Shell/ConduitMark.swift`
- Create: `Sources/Conduit/Shell/ConduitMotion.swift`
- Create: `Sources/Conduit/Platform/ConduitMarkRenderer.swift`
- Add references: `Design/References/Conduit-logo.png`, `Design/References/Conduit-icon-modes.png`, `Design/References/Conduit-menu-bar-icon.png`
- Modify: `Sources/Conduit/Platform/BrandAssets.swift`
- Modify: `Sources/Conduit/Shell/ConduitTheme.swift`
- Modify: `Sources/Conduit/Shell/MenuBarController.swift`
- Modify: `Sources/Conduit/Shell/ContinuityHeaderView.swift`
- Modify: `Sources/Conduit/Shell/OnboardingView.swift`
- Replace generated icon resources under `Sources/Conduit/Resources/Icons/`
- Create: `scripts/generate_brand_assets.swift`
- Create: `Tests/ConduitTests/ConduitMotionTests.swift`

- [ ] Add state and timing tests before drawing code.

```swift
enum ConduitMarkState: Equatable, Sendable {
    case hidden, revealing(progress: Double), idle, active
    case thinking(step: Int), responding(progress: Double)
    case approvalNeeded, offline
}

func testReducedMotionSkipsPathPulseAndWavePhases() {
    let phases = ConduitMotion.timeline(for: .objectiveRestored, reduceMotion: true)
    XCTAssertEqual(phases, [.opacity(duration: 0.12), .settled])
}

func testFullRevealFitsApprovedTiming() {
    XCTAssertEqual(
        ConduitMotion.timeline(for: .firstLaunch, reduceMotion: false).duration,
        0.70,
        accuracy: 0.01
    )
}
```

- [ ] Run `swift test --filter ConduitMotionTests`; expect failure because the motion model does not exist.
- [ ] Copy the three user-supplied masters from `/Users/harshabalakrishnan/Downloads/Conduit logo.png`, `/Users/harshabalakrishnan/Downloads/Conduit icon modes.png`, and `/Users/harshabalakrishnan/Downloads/Conduit menu bar icon.png` into the repo-relative `Design/References/` paths above. These are visual QA references only; shipped app code must not read from Downloads or contain a machine home path.
- [ ] Implement the mark as code-native SwiftUI geometry: two clockwise trimmed ribbon layers, a center orb, and state overlays. Keep the cool gradient on the upper material, warm gradient on the lower material, and gold only in the orb/attention halo.

```swift
Circle()
    .trim(from: 0.08, to: 0.91 * ribbonProgress)
    .stroke(
        AngularGradient(
            colors: [ConduitTheme.ice, ConduitTheme.blue, ConduitTheme.peach, ConduitTheme.ivory],
            center: .center,
            startAngle: .degrees(-90),
            endAngle: .degrees(270)
        ),
        style: StrokeStyle(lineWidth: size * 0.18, lineCap: .round)
    )
    .rotationEffect(.degrees(-36))
```

Use masking and a tapered overlap layer to reproduce the supplied ribbon fold; do not ship the square reference PNG as an in-rail image.

- [ ] Implement the 700 ms full reveal and 400 ms restored-continuity reveal. Operational states are static idle, softly lit active, three measured thinking points, two restrained responding waves, one approval halo, and immediate monochrome offline.
- [ ] Make Reduce Motion disable trim drawing, pulse, waves, scale, depth, and blur. Keep an opacity change no longer than 120 ms and preserve text state.
- [ ] Generate app icon and menu-bar raster assets from the same geometry with `scripts/generate_brand_assets.swift`, producing deterministic 1x/2x/3x sizes and `AppIcon.icns`. Include an asset manifest with dimensions and SHA-256 values.
- [ ] Update `MenuBarController` through a Combine subscription so the icon and tooltip derive from authoritative run state. Animate only the approved meaningful triggers; never replay on ordinary rail open or every focus change.
- [ ] Keep menu commands and accessibility text truthful: `Continue <objective>`, `Show Rail`/`Hide Rail`, `Pause Work Mode`/`Resume Work Mode`, `Settings…`, `Quit Conduit`.
- [ ] Run motion tests and `swift build`; expect all available checks to pass.
- [ ] Package once with `bash scripts/build.sh`; expect `dist/Conduit.app` to be rebuilt, the stale app to quit, and the fresh app to launch.
- [ ] Visually compare first launch, restored objective, thinking, responding, approval, offline, and Reduce Motion against the approved references.
- [ ] Commit with `git add Sources scripts Tests && git commit -m "feat: add Conduit material reveal"`.

## Task 7: Rebuild first run, daily continuation, and offline recovery

**Files:**

- Modify: `Sources/Conduit/Core/AppModel.swift`
- Modify: `Sources/Conduit/Models/WorkDomain.swift`
- Create: `Sources/Conduit/Services/ContextChangeEvaluator.swift`
- Modify: `Sources/Conduit/Platform/FocusSensor.swift`
- Modify: `Sources/Conduit/Shell/OnboardingView.swift`
- Modify: `Sources/Conduit/Shell/RailRootView.swift`
- Modify: `Sources/Conduit/Shell/ContinuityCardView.swift`
- Modify: `Sources/Conduit/Shell/SettingsView.swift`
- Create: `Tests/ConduitTests/ContextChangeEvaluatorTests.swift`
- Create: `Tests/ConduitTests/OnboardingStateTests.swift`

- [ ] Add deterministic tests for meaningful versus noisy context change, one suggestion per change, first-objective creation, restored objective, skipped optional context, engine-unavailable continuation, and persistence recovery.

```swift
func testWindowTitleNoiseDoesNotCreateRepeatedSuggestions() {
    let evaluator = ContextChangeEvaluator(minimumGap: 60, dedupeWindow: 600)
    XCTAssertTrue(evaluator.isMeaningful(previous: nil, current: mailContext("Inbox"), at: date))
    XCTAssertFalse(evaluator.isMeaningful(
        previous: mailContext("Inbox"),
        current: mailContext("Inbox (1)"),
        at: date.addingTimeInterval(5)
    ))
}
```

- [ ] Run the focused tests; expect failures before the evaluator and onboarding state exist.
- [ ] Replace onboarding with five plain-language stages: local continuity, optional context sources, engine connection, first objective, ready. Material Reveal runs only on the opening and completed objective stages.
- [ ] Make deeper content sources individually opt-in. App identity and window title remain metadata-only defaults. Provide a secondary `Continue without an engine` path that lands in an honest offline state.
- [ ] Implement `ContextChangeEvaluator` with app-identity change, normalized title change, minimum elapsed gap, excluded/secure-field clearing, and deduplication. It may prepare one next step but must never activate Conduit or open the rail.
- [ ] On rail open, show the last meaningful change, prepared next step, effective engine, bounded context summary, and Continue action. Do not replay the full reveal on an ordinary open.
- [ ] Add explicit recovery actions for runtime unavailable, engine unconfigured, Accessibility permission lost, persistence failed, and interrupted run.
- [ ] Run focused tests, `FocusSensorTests`, and `swift build`; expect all available checks to pass.
- [ ] Commit with `git add Sources Tests && git commit -m "feat: complete continuity flows"`.

## Task 8: Bind context, approvals, and action evidence cryptographically

**Files:**

- Create: `Sources/Conduit/Services/ContextPackBuilder.swift`
- Create: `Sources/Conduit/Services/ApprovalDigest.swift`
- Modify: `Sources/Conduit/Models/ActionDomain.swift`
- Modify: `Sources/Conduit/Services/ActionPipeline.swift`
- Modify: `Sources/Conduit/Platform/ActionExecutor.swift`
- Modify: `Sources/Conduit/Platform/FocusSensor.swift`
- Modify: `Sources/Conduit/Core/AppModel.swift`
- Modify: `Sources/Conduit/Shell/ActionsView.swift`
- Create: `Tests/ConduitTests/ContextPackTests.swift`
- Create: `Tests/ConduitTests/ApprovalBindingTests.swift`

- [ ] Add tests for stable canonical digests, title delimiting, source labels, 8 KiB total bounds, 2 KiB snippet bounds, excluded and secure context removal, target changes after approval, denial, action failure, and evidence persistence.

```swift
func testApprovalBecomesInvalidWhenEffectiveContextChanges() throws {
    let first = try ApprovalDigest.make(action: action, context: contextA)
    let second = try ApprovalDigest.make(action: action, context: contextB)
    XCTAssertNotEqual(first, second)
    XCTAssertFalse(ApprovalBinding(digest: first).authorizes(action, context: contextB))
}
```

- [ ] Run focused tests; expect failure because context packs and approval digests do not exist.
- [ ] Implement canonical `ContextPack` encoding with sorted keys, explicit source labels, UTF-8 byte limits, and delimiters around untrusted values.

```swift
struct ContextPack: Codable, Equatable, Sendable {
    static let maximumBytes = 8 * 1024
    static let maximumSnippetBytes = 2 * 1024
    let objectiveID: String
    let items: [ContextItem]
    let createdAt: Date
}
```

- [ ] Compute `SHA256` over canonical action kind, target identity, redacted payload summary, complete effective context pack, requested capability, objective ID, run ID, and expiration. Never hash or persist API keys.
- [ ] Require a valid, unexpired digest immediately before every consequential action. If target identity, context, payload, capability, or objective changes, return the action to pending approval.
- [ ] Persist approval decision and action evidence in the same continuity transaction as the action state transition. Evidence includes outcome, redacted summary, target, timestamp, and artifact reference; it excludes raw private content.
- [ ] Update Actions UI to show exact target, context summary, risk text, consequence, approval age, and result evidence. Color remains supplementary.
- [ ] Run focused tests, `ActionExecutorTests`, and `swift build`; expect all available checks to pass.
- [ ] Commit with `git add Sources Tests && git commit -m "feat: bind approvals to effective context"`.

## Task 9: Complete accessibility, scrolling, recovery copy, and diagnostics

**Files:**

- Create: `Sources/Conduit/Platform/AccessibilityAnnouncer.swift`
- Modify: `Sources/Conduit/Shell/ConduitTheme.swift`
- Modify: `Sources/Conduit/Shell/RailRootView.swift`
- Modify: `Sources/Conduit/Shell/ContinuityHeaderView.swift`
- Modify: `Sources/Conduit/Shell/ContinuityCardView.swift`
- Modify: `Sources/Conduit/Shell/WorkView.swift`
- Modify: `Sources/Conduit/Shell/ChatView.swift`
- Modify: `Sources/Conduit/Shell/ActionsView.swift`
- Modify: `Sources/Conduit/Shell/SettingsView.swift`
- Modify: `Sources/Conduit/Shell/SuperView.swift`
- Create: `Sources/Conduit/Services/DiagnosticsExporter.swift`
- Create: `Tests/ConduitTests/DiagnosticsExporterTests.swift`
- Create: `Tests/ConduitTests/PresentationPolicyTests.swift`

- [ ] Add tests for redacted diagnostics, status text paired with every color state, 44-point primary hit targets, Reduce Motion projection, and chat autoscroll policy.

```swift
func testStreamingDoesNotStealScrollWhenReaderMovedAwayFromBottom() {
    XCTAssertFalse(ChatScrollPolicy.shouldFollowStream(
        distanceFromBottom: 240,
        threshold: 48,
        userIsComposing: false
    ))
}
```

- [ ] Run focused tests; expect failures before the policies and exporter exist.
- [ ] Add visible keyboard focus styles and semantic accessibility labels, values, selected traits, and help for tabs, engine picker, Continue, Stop, approvals, destructive deletion, and menu-bar status.
- [ ] Announce only meaningful changes: approval ready, confirmed stop, failure requiring action, and completed objective. Do not announce every content delta or app focus change.
- [ ] Replace unconditional streaming autoscroll with a near-bottom policy and a `Jump to latest` control. Preserve interrupted draft text.
- [ ] Audit every custom animation under Reduce Motion and every status under grayscale. Add text or symbols where needed.
- [ ] Implement diagnostics export as a JSON bundle containing versions, redacted state transitions, integrity result, permission/readiness summaries, and recent typed errors. Exclude credentials, authorization headers, prompts, snippets, clipboard content, and window titles.
- [ ] Use short recovery copy: `Can't reach the local runtime`, `Stopping is still in progress`, `History could not be saved`, `Accessibility permission is off`, each paired with one direct action.
- [ ] Run focused tests and `swift build`; expect all available checks to pass.
- [ ] Perform keyboard-only, VoiceOver, increased contrast, grayscale, and Reduce Motion passes on the packaged app; record results in the release checklist.
- [ ] Commit with `git add Sources Tests docs && git commit -m "fix: finish accessible recovery states"`.

## Task 10: Harden protocol smoke, CI, packaging, signing, and version evidence

**Files:**

- Modify: `scripts/smoke_protocol.sh`
- Modify: `scripts/build.sh`
- Create: `scripts/verify_release.sh`
- Create: `.github/workflows/ci.yml`
- Modify: `Sources/Conduit/Resources/Info.plist`
- Create: `docs/RELEASE_CHECKLIST.md`
- Modify: `README.md`

- [ ] Extend protocol smoke to assert authenticated health and nonce, strict `data:` framing, explicit `assistant.completed`, explicit `done`, unauthorized cancellation rejection, and typed Hermes cancellation status.

```bash
stream_body="$(curl -sN --max-time 5 -X POST "http://127.0.0.1:${PORT}/v1/message" \
  "${AUTH[@]}" -H 'Content-Type: application/json' \
  -d '{"protocol_version":"1.0","session_id":"smoke","identity_id":"work_fast","messages":[{"role":"user","content":"hi"}],"credentials":{}}')"
printf '%s\n' "$stream_body" | awk 'NF && $0 !~ /^data: / { exit 1 }'
printf '%s\n' "$stream_body" | grep -q '"type": "done"'
```

- [ ] Run the smoke script before changes and confirm the new assertions expose missing behavior where applicable.
- [ ] Add `scripts/verify_release.sh` checks for bundle identifier, semantic version, build number, minimum macOS, required icons, sidecar files, executable permissions, accidental secret patterns, hard-coded `/Users/` paths, SQLite integrity on a fixture, codesign status, and notarization ticket status.
- [ ] Update `build.sh` to stage into a temporary app directory and atomically replace `dist/Conduit.app` only after verification. Preserve the required final quit-and-launch behavior.
- [ ] Set the production candidate version in `Info.plist` to `1.0.0` and a monotonically increasing build number. Read both values back from the packaged bundle in verification.
- [ ] Add CI jobs on macOS for `swift test`, `swift build -c release`, Python unit tests, strict protocol smoke, brand-asset determinism, secret/path scan, package creation with `CONDUIT_NO_LAUNCH=1`, and unsigned bundle verification.
- [ ] Make signed release verification conditional on `CONDUIT_SIGNING_IDENTITY`; when present, codesign with hardened runtime and verify with `codesign --verify --deep --strict --verbose=2`. Report notarization as `verified`, `not configured`, or `failed`; never label an unsigned build production-signed.
- [ ] Update README product language to `continuity engine`, document local data boundaries, engine requirements, approval behavior, cancellation semantics, accessibility support, and exact build/run steps.
- [ ] Run:

```bash
python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v
bash scripts/smoke_protocol.sh 18742
swift build -c release
CONDUIT_NO_LAUNCH=1 bash scripts/build.sh
bash scripts/verify_release.sh dist/Conduit.app
```

Expect all checks to exit 0; signing/notarization may report `not configured` only when credentials are absent.

- [ ] Run `bash scripts/build.sh` once without `CONDUIT_NO_LAUNCH`; verify the old process quits and the new `dist/Conduit.app` launches.
- [ ] Commit with `git add .github README.md Sources scripts docs && git commit -m "chore: add production release gates"`.

## Task 11: Whole-product review and production acceptance

**Files:**

- Modify only files required by verified findings.
- Update: `docs/RELEASE_CHECKLIST.md`
- Create: `docs/reviews/2026-08-31-production-review.md`

- [ ] Run independent review lanes in parallel: product/user flow, architecture/domain boundaries, runtime/concurrency, persistence/data safety, security/privacy, accessibility, visual design/brand, animation/reduced motion, copy, test quality, packaging/release, and documentation truthfulness.
- [ ] For each finding, record severity, evidence, affected flow, exact file/line, and recommended resolution. Deduplicate overlaps into one owner issue.
- [ ] Fix every Critical and Important finding using a failing regression test first. Re-run the focused gate after each fix.
- [ ] Re-run the full available verification matrix:

```bash
git -c core.fsmonitor=false --no-optional-locks diff --check
python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v
bash scripts/smoke_protocol.sh 18742
swift test
swift build -c release
CONDUIT_NO_LAUNCH=1 bash scripts/build.sh
bash scripts/verify_release.sh dist/Conduit.app
```

Expected result: no diff errors, all Python and smoke checks pass, all XCTest checks pass on the full Xcode toolchain, release build succeeds, and bundle verification exits 0.

- [ ] Exercise the packaged app through first run, objective creation, context change, Continue, provider chat, Hermes run, Stop during launch, Stop during execution, approval, denial, action success, action failure, offline launch, runtime restart, permission loss, history deletion, diagnostics export, relaunch restore, and Reduce Motion.
- [ ] Confirm no raw credentials, prompts, snippets, secure-field text, clipboard contents, or authorization headers appear in the continuity database, logs, or diagnostics export.
- [ ] Update the release checklist with timestamped commands, results, signing/notarization status, accessibility evidence, and any environment limitation. Do not convert a limitation into a pass.
- [ ] Package and launch the final build with `bash scripts/build.sh`.
- [ ] Commit final fixes and evidence with `git add Sources Sidecar Tests scripts docs README.md .github Package.swift && git commit -m "release: complete Conduit continuity engine"`.
- [ ] Request one final independent code review of the complete branch against its merge base. Production acceptance requires zero unresolved Critical or Important findings.

## Final acceptance checklist

- [ ] One active objective anchors Work, Chat, Actions, engine runs, and the menu bar.
- [ ] Continuity survives relaunch, schema migration, compaction, export, objective deletion, and Delete All Local History.
- [ ] Hermes cancellation is race-safe, retryable, and confirmed before the UI says stopped.
- [ ] SSE accepts only framed typed events and requires an explicit terminal event.
- [ ] Effective context is bounded, labeled, redacted, and bound to approvals.
- [ ] The supplied Conduit identity is faithfully represented by code-native geometry and deterministic assets.
- [ ] Material Reveal runs only on approved meaningful triggers and has complete Reduce Motion behavior.
- [ ] First run, daily continuation, approval, offline, interrupted, and recovery flows are coherent.
- [ ] Keyboard, VoiceOver, contrast, grayscale, hit targets, and announcements are verified.
- [ ] CI, protocol smoke, bundle checks, versioning, signing status, and release documentation are truthful.
- [ ] The final packaged `dist/Conduit.app` is the build currently running.
