# Conduit agent presence, work journal, and computer-use safety Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Goal:** Build a truthful bottom-left agent presence, opt-in local Work Journal, auditable computer-use flow, and explicit Obsidian snapshot export without coupling permissions or engines.

**Architecture:** ConduitCore owns pure activity, journal, memory, and computer-use contracts. Native Conduit services own AppKit permissions, local storage, and SwiftUI integration. The sidecar remains the provider/Hermes boundary and emits only redacted lifecycle events; all user-facing surfaces consume one native activity projection.

**Tech Stack:** Swift 5.9, macOS 14+, SwiftUI, AppKit, ScreenCaptureKit, Foundation, XCTest when full Xcode is available, and Python stdlib sidecar tests.

**Design references:**

- docs/superpowers/specs/2026-08-10-conduit-agent-presence-journal-safety-design.md
- docs/superpowers/specs/2026-08-07-conduit-m4-memory-export.md
- docs/product/alpha-release-checklist.md

---

## File ownership and dependency order

Pure contracts and tests live in ConduitCore, so they remain testable without SwiftUI/AppKit. Native permission and UI code stays in Sources/Conduit. The existing ObjectiveStore, ActionStore, RuntimeManager, and sidecar protocol remain source-of-truth boundaries; new code projects from them instead of duplicating state.

~~~text
Task 1: shared activity contract
  ↓
Tasks 2, 3, 4, 5: disjoint presence, memory, journal, and safety slices
  ↓
Task 6: AppModel/rail/menu-bar integration
  ↓
Task 7: permission doctor and documentation
  ↓
Task 8: automated/manual verification and final review
~~~

Do not add a package dependency. Package.swift already includes all files under the existing target paths.

### Task 1: Define the shared activity contract and reducer

**Files:**

- Create: Sources/ConduitCore/AgentActivity.swift
- Create: Tests/ConduitTests/AgentActivityTests.swift

- [x] **Step 1: Write the failing tests**

Add tests for waiting-chat → thinking, running-chat → responding, approval → active, failed runtime → offline, and redacted bounded persistence:

~~~swift
func testWaitingChatMapsToThinking() {
    let event = AgentActivityEvent(
        source: .runtime,
        kind: .chat,
        phase: .waiting,
        sessionID: "ses_test",
        objectiveID: nil,
        summary: "Waiting"
    )
    XCTAssertEqual(AgentPresenceReducer.reduce(.defaultSnapshot, event: event).state, .thinking)
}

func testRunningChatMapsToResponding() {
    let event = AgentActivityEvent(
        source: .runtime,
        kind: .chat,
        phase: .running,
        sessionID: "ses_test",
        objectiveID: nil,
        summary: "Streaming"
    )
    XCTAssertEqual(AgentPresenceReducer.reduce(.thinkingSnapshot, event: event).state, .responding)
}

func testPersistedSummaryIsRedactedAndBounded() {
    let event = AgentActivityEvent(
        source: .runtime,
        kind: .chat,
        phase: .completed,
        sessionID: "ses_test",
        objectiveID: nil,
        summary: String(repeating: "api_key=sk-1234567890 ", count: 40)
    )
    XCTAssertFalse(event.persistedSummary.contains("sk-1234567890"))
    XCTAssertLessThanOrEqual(event.persistedSummary.count, 500)
}
~~~

- [x] **Step 2: Run the focused test and verify the expected failure**

~~~bash
swift test --filter AgentActivityTests
~~~

Expected: failure because the activity types do not exist. If XCTest cannot resolve, record that limitation and use swift build for compile verification.

- [x] **Step 3: Implement the contract**

Create these public types in AgentActivity.swift:

~~~swift
public enum AgentPresenceState: String, Codable, Equatable, Sendable {
    case `default`, active, thinking, responding, offline
}

public enum AgentActivitySource: String, Codable, Equatable, Sendable {
    case runtime, computerUse, approval, capture, journal, system
}

public enum AgentActivityKind: String, Codable, Equatable, Sendable {
    case chat, computerUse, approval, capture, journal, system
}

public enum AgentActivityPhase: String, Codable, Equatable, Sendable {
    case requested, waiting, running, paused, blocked, completed, cancelled, failed
}

public struct AgentActivityEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let at: Date
    public let source: AgentActivitySource
    public let kind: AgentActivityKind
    public let phase: AgentActivityPhase
    public let sessionID: String
    public let objectiveID: String?
    public let summary: String
    public let targetApp: String?
    public var persistedSummary: String {
        String(ConduitLog.redact(summary).prefix(500))
    }
}

public struct AgentPresenceSnapshot: Equatable, Sendable {
    public var state: AgentPresenceState
    public var activity: AgentActivityKind?
    public var phase: AgentActivityPhase?
    public var targetApp: String?
    public var summary: String
    public static let defaultSnapshot = AgentPresenceSnapshot(
        state: .default,
        activity: nil,
        phase: nil,
        targetApp: nil,
        summary: "Ready"
    )
    public static let thinkingSnapshot = AgentPresenceSnapshot(
        state: .thinking,
        activity: .chat,
        phase: .waiting,
        targetApp: nil,
        summary: "Thinking"
    )
}

public enum AgentPresenceReducer {
    public static func reduce(
        _ current: AgentPresenceSnapshot,
        event: AgentActivityEvent
    ) -> AgentPresenceSnapshot {
        let nextState: AgentPresenceState
        switch (event.kind, event.phase) {
        case (.system, .failed):
            nextState = .offline
        case (.approval, .requested), (.approval, .waiting):
            nextState = .active
        case (.chat, .waiting):
            nextState = .thinking
        case (.chat, .running), (.computerUse, .running):
            nextState = .responding
        case (_, .completed), (_, .cancelled), (_, .failed):
            nextState = .default
        default:
            nextState = current.state
        }
        return AgentPresenceSnapshot(
            state: nextState,
            activity: event.kind,
            phase: event.phase,
            targetApp: event.targetApp,
            summary: event.persistedSummary
        )
    }
}
~~~

The implementation must preserve this mapping and retain only safe target and summary fields.

- [x] **Step 4: Run tests and commit**

~~~bash
swift test --filter AgentActivityTests
git add Sources/ConduitCore/AgentActivity.swift Tests/ConduitTests/AgentActivityTests.swift
git commit -m "feat(core): add agent activity state contract"
~~~

### Task 2: Build the procedural mark renderer and presence dock

**Files:**

- Create: Sources/ConduitCore/ConduitMarkGeometry.swift
- Create: Sources/Conduit/Platform/ConduitMarkRenderer.swift
- Create: Sources/Conduit/Shell/AgentPresenceDock.swift
- Create: Tests/ConduitTests/ConduitMarkGeometryTests.swift

- [x] **Step 1: Add geometry tests**

Test that a 44-point mark has in-bounds arc/dot geometry, the dot is centered, and offline uses the muted palette. Test reduced-motion configuration through a pure ConduitMarkMotionPolicy value rather than reading AppKit in the test.

- [x] **Step 2: Implement deterministic geometry and image rendering**

Put the pure geometry in ConduitCore so the existing ConduitCore-only test target can exercise it. Expose this API:

~~~swift
public struct ConduitMarkGeometry: Equatable, Sendable {
    let arcBounds: CGRect
    let dotFrame: CGRect
    let startAngle: CGFloat
    let endAngle: CGFloat
}

public enum ConduitMarkMotionPolicy {
    public static func animates(state: AgentPresenceState, reduceMotion: Bool) -> Bool
}
~~~

The AppKit renderer then exposes:

~~~swift

enum ConduitMarkRenderer {
    static func geometry(size: CGFloat, inset: CGFloat) -> ConduitMarkGeometry
    static func image(
        state: AgentPresenceState,
        phase: CGFloat,
        size: CGFloat,
        scale: CGFloat,
        appearance: NSAppearance?,
        template: Bool
    ) -> NSImage
}
~~~

Draw the rounded-cap open C arc and center dot procedurally. Use the existing blue/cream gradient in the rail, an appearance-aware color image in the menu bar, and a template monochrome fallback. Phase may drive only breathing, dot, ring, and cursor effects.

- [x] **Step 3: Implement the dock**

AgentPresenceDock receives AgentPresenceSnapshot, capture state, computer-use state, and closures for Stop, capture toggle, and details. Use TimelineView(.animation) only for animated states and switch to static geometry/cross-fade under ConduitTheme.reduceMotion(). Keep the dock fixed at the rail bottom-left with a 44-point hit target and a stable accessibility label.

- [x] **Step 4: Build, test, and commit**

~~~bash
swift build -c debug
swift test --filter ConduitMarkGeometryTests
git add Sources/ConduitCore/ConduitMarkGeometry.swift Sources/Conduit/Platform/ConduitMarkRenderer.swift Sources/Conduit/Shell/AgentPresenceDock.swift Tests/ConduitTests/ConduitMarkGeometryTests.swift
git commit -m "feat(ui): add procedural agent presence mark"
~~~

### Task 3: Implement explicit M4.1 memory export

**Files:**

- Create: Sources/ConduitCore/MemorySnapshotModels.swift
- Create: Sources/ConduitCore/MemorySnapshotRenderer.swift
- Create: Sources/ConduitCore/MemoryBridge.swift
- Create: Tests/ConduitTests/MemorySnapshotRendererTests.swift
- Create: Tests/ConduitTests/MemoryBridgeTests.swift
- Create: Sources/Conduit/Services/MemoryVaultAccess.swift

- [x] **Step 1: Add failing pure tests**

Cover deterministic frontmatter/section order, YAML/Markdown escaping, empty markers, sorted app de-duplication, forbidden-field omission, append-only repeated saves, and temporary-file cleanup after atomic move failure.

- [x] **Step 2: Implement the narrow export projection**

The DTO contains only IDs/dates, objective title/outcome/status, plan descriptions/statuses, structured session outcome, and app names. Render Sources/Conduit/sessions/YYYY-MM-DD/<session-id>-<save-id>.md with source conduit, type session-summary, and schema 1. Never include transcript, window title, secure-field, raw AX, bundle ID, credential, or prompt data.

- [x] **Step 3: Implement the injectable atomic bridge**

Define protocols for vault access, filesystem operations, save-ID generation, clock, and renderer. Render before directory creation; create the directory only during an explicit save; write a sibling temporary file; atomically move; remove temporary files on every failure; never replace existing files.

- [x] **Step 4: Implement the native bookmark adapter**

Use NSOpenPanel for directories only, store bookmark data under a dedicated UserDefaults key, resolve stale bookmarks, call startAccessingSecurityScopedResource() immediately before access, and stop access with defer. Keep this separate from CredentialsStore.

- [x] **Step 5: Run focused tests and commit**

~~~bash
swift test --filter MemorySnapshotRendererTests
swift test --filter MemoryBridgeTests
swift build -c debug
git add Sources/ConduitCore/MemorySnapshotModels.swift Sources/ConduitCore/MemorySnapshotRenderer.swift Sources/ConduitCore/MemoryBridge.swift Tests/ConduitTests/MemorySnapshotRendererTests.swift Tests/ConduitTests/MemoryBridgeTests.swift Sources/Conduit/Services/MemoryVaultAccess.swift
git commit -m "feat(memory): add explicit markdown snapshot bridge"
~~~

### Task 4: Implement the opt-in Work Journal

**Files:**

- Create: Sources/ConduitCore/WorkJournalModels.swift
- Create: Sources/ConduitCore/WorkJournalPolicy.swift
- Create: Sources/Conduit/Services/WorkJournalStore.swift
- Create: Sources/Conduit/Services/DayflowJournalSource.swift
- Create: Sources/Conduit/Services/WorkJournalCaptureController.swift
- Create: Tests/ConduitTests/WorkJournalPolicyTests.swift
- Create: Tests/ConduitTests/WorkJournalStoreTests.swift
- Create: Tests/ConduitTests/DayflowJournalSourceTests.swift

- [x] **Step 1: Add policy/store tests**

Test off → armed → capturing → paused → capturing → ended, invalid transitions, secure/excluded gaps, bounded retention, and Dayflow present/absent/malformed responses.

- [x] **Step 2: Implement pure journal models and policy**

Define JournalCaptureState, JournalSource, JournalEvent, and JournalGapReason. Capture is off by default, scoped to the current Work session, and refuses frame capture for secure fields, excluded apps, TCC dialogs, or paused periods.

- [x] **Step 3: Implement local storage**

Use an actor-owned JSONL store under Application Support/Conduit/journal/YYYY-MM-DD.jsonl and optional frames under journal-frames/YYYY-MM-DD/. Rotate daily, enforce an event/byte cap, delete old frames before metadata, and persist only redacted summaries plus relative local frame paths.

- [x] **Step 4: Implement source adapters**

Map the existing /v1/super/dayflow response into read-only journal events. Implement WorkJournalCaptureController with explicit enable/pause/resume/end methods using ScreenCaptureKit; request Screen Recording only from enable, write frames through the store, and publish unavailable on interruption.

- [x] **Step 5: Build, test, and commit**

~~~bash
swift build -c debug
swift test --filter WorkJournalPolicyTests
swift test --filter WorkJournalStoreTests
swift test --filter DayflowJournalSourceTests
git add Sources/ConduitCore/WorkJournalModels.swift Sources/ConduitCore/WorkJournalPolicy.swift Sources/Conduit/Services/WorkJournalStore.swift Sources/Conduit/Services/DayflowJournalSource.swift Sources/Conduit/Services/WorkJournalCaptureController.swift Tests/ConduitTests/WorkJournalPolicyTests.swift Tests/ConduitTests/WorkJournalStoreTests.swift Tests/ConduitTests/DayflowJournalSourceTests.swift
git commit -m "feat(journal): add opt-in local activity store"
~~~

### Task 5: Add computer-use lifecycle and audit events

**Files:**

- Create: Sources/ConduitCore/ComputerUseActivity.swift
- Create: Tests/ConduitTests/ComputerUseActivityTests.swift
- Modify: Sources/Conduit/Services/ActionPipeline.swift
- Modify: Sources/Conduit/Bridges/RuntimeManager.swift
- Modify: Sources/ConduitCore/RuntimeProtocol.swift
- Modify: Sidecar/conduit_runtime/server.py
- Modify: Sidecar/tests/test_server.py

- [x] **Step 1: Add failing lifecycle tests**

Cover requested/previewed/approved/started/completed, rejection, cancellation, target change, secure-field block, hard-blocked R4, bounded prompt preview, and Stop producing a cancelled event.

- [x] **Step 2: Implement pure computer-use events**

Add ComputerUseRunPhase, ComputerUseRunEvent, and typed revocation reasons. Project every event to a redacted AgentActivityEvent without raw prompt or screenshot data.

- [x] **Step 3: Emit native lifecycle events**

Keep the existing one-shot prompt hash and target binding. Emit events from ActionPipeline on proposal/approval/rejection and from RuntimeManager on dispatch/cancel/complete/failure. Do not broaden R4 policy.

- [x] **Step 4: Extend SSE compatibly**

Add optional run_id to MessageRequestDTO, parse agent.event into RuntimeSSEEvent, and make unknown event types remain unknown. Add sidecar tests proving existing delta/completed/done behavior and redaction remain unchanged.

- [x] **Step 5: Test and commit**

~~~bash
swift build -c debug
swift test --filter ComputerUseActivityTests
python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v
git add Sources/ConduitCore/ComputerUseActivity.swift Tests/ConduitTests/ComputerUseActivityTests.swift Sources/Conduit/Services/ActionPipeline.swift Sources/Conduit/Bridges/RuntimeManager.swift Sources/ConduitCore/RuntimeProtocol.swift Sidecar/conduit_runtime/server.py Sidecar/tests/test_server.py
git commit -m "feat(safety): add computer use lifecycle events"
~~~

### Task 6: Integrate AppModel, rail, menu bar, Work, Settings, and Actions

**Files:**

- Modify: Sources/Conduit/Core/AppModel.swift
- Modify: Sources/Conduit/Shell/RailRootView.swift
- Modify: Sources/Conduit/Shell/MenuBarController.swift
- Modify: Sources/Conduit/Shell/WorkView.swift
- Modify: Sources/Conduit/Shell/SettingsView.swift
- Modify: Sources/Conduit/Shell/ActionsView.swift
- Modify: Sources/Conduit/App/AppDelegate.swift

- [x] **Step 1: Add AppModel projections**

Add one activity store, journal store, and vault access service. Publish presence snapshot, capture state, safe timeline events, vault summary, and operation feedback. loadPersisted, session end, quit, view appearance, and timers must not save a vault snapshot or enable capture.

- [x] **Step 2: Wire runtime/action/focus events**

Map ready+idle to default, rail/menu interaction to active, waiting to thinking, streamed deltas/approved work to responding, and runtime failure/paused to offline. Forward focus events only through existing sensing/exclusion gates.

- [x] **Step 3: Mount presence and menu-bar parity**

Place AgentPresenceDock below scrollable tab content. Update MenuBarController from presence changes, stop animation on termination, and retain existing menu rebuild behavior.

- [x] **Step 4: Add Work controls**

Add explicit capture enable/pause/resume/end, a compact safe timeline, and Save to memory. Explain missing objective/session or missing vault without exposing raw data.

- [x] **Step 5: Add Settings and Actions controls**

Settings gets vault selection/test/clear and separate permission status. Actions shows active computer-use target/phase, safe summary, Stop, recovery, and existing approval cards.

- [x] **Step 6: Build and commit**

~~~bash
swift build -c release
bash -n scripts/build.sh scripts/run.sh scripts/smoke_protocol.sh
git diff --check
git add Sources/Conduit/Core/AppModel.swift Sources/Conduit/Shell/RailRootView.swift Sources/Conduit/Shell/MenuBarController.swift Sources/Conduit/Shell/WorkView.swift Sources/Conduit/Shell/SettingsView.swift Sources/Conduit/Shell/ActionsView.swift Sources/Conduit/App/AppDelegate.swift
git commit -m "feat(shell): integrate agent presence and work controls"
~~~

### Task 7: Add permission doctor, documentation, and acceptance checklist

**Files:**

- Modify: Sources/Conduit/Shell/OnboardingView.swift
- Modify: README.md
- Modify: docs/product/alpha-release-checklist.md
- Create: docs/product/m4-memory-journal-safety-acceptance.md
- Modify: docs/contracts/runtime-protocol-v1.md

- [x] **Step 1: Add separate capability checks**

Expose Accessibility, Screen Recording, CUA driver, runtime health, and vault authorization independently. Copy must never imply that one permission grants another.

- [x] **Step 2: Document the manual journey**

Document capture enable/pause/secure gaps, CUA approval/target invalidation/Stop/audit, Dayflow present/absent, explicit Markdown save, relaunch reuse, missing vendor trees, and the full-Xcode/TCC limitation.

- [x] **Step 3: Update protocol docs**

Document optional run_id, agent.event, existing auth headers, and unknown-event compatibility.

- [x] **Step 4: Check and commit**

~~~bash
git diff --check
rg -n "M4|computer use|Screen Recording|Accessibility|agent.event|run_id" README.md docs/product docs/contracts
git add Sources/Conduit/Shell/OnboardingView.swift README.md docs/product/alpha-release-checklist.md docs/product/m4-memory-journal-safety-acceptance.md docs/contracts/runtime-protocol-v1.md
git commit -m "docs(product): document journal and computer use acceptance"
~~~

### Task 8: Run complete verification and final review

**Files:**

- Review all changed files; no new source files.

- [ ] **Step 1: Run automated checks**

~~~bash
swift build -c release
python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v
bash -n scripts/build.sh scripts/run.sh scripts/smoke_protocol.sh
git diff --check
git status --short --branch
~~~

Expected: release build, sidecar tests, shell syntax, and whitespace checks pass; the worktree is clean after commits.

- [ ] **Step 2: Run protocol smoke**

~~~bash
./scripts/smoke_protocol.sh
~~~

Expected: unauthenticated health returns 401, authenticated health returns 200, secure runtime version is reported, and the message stream terminates with an error/completion event.

- [ ] **Step 3: Run manual macOS acceptance**

Under full Xcode, verify light/dark menu bars, all five states, reduced motion, capture consent/pause/secure gaps, Dayflow absent/present, CUA approval/target invalidation/Stop/audit, and Obsidian save/relaunch. Record unavailable checks instead of claiming them passed.

- [ ] **Step 4: Perform final whole-branch review**

Review both design specs against the complete diff for permission coupling, raw-data leakage, timer/task leaks, unsafe CUA paths, stale docs, and unverified vendor claims. Apply review fixes as separate commits and rerun the automated gate.
