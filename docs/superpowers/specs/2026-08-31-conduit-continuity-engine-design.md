# Conduit Continuity Engine — Product Design Specification

**Status:** approved design, pending implementation plan  
**Date:** 2026-08-31  
**North star:** The Quiet Side-rail  
**Product position:** A local-first continuity engine for work across macOS apps

## 1. Decision summary

Conduit is not another chat client and does not compete with Codex, Hermes, or model providers as an execution engine. It owns the durable layer around those engines: the active objective, bounded context, resumable next step, approvals, action evidence, and continuity across apps and sessions.

The approved direction is **Continuity Spine**:

- One active objective anchors Work, Chat, Actions, and engine runs.
- Conduit is quietly proactive: it may prepare one next step after a meaningful context change, but it does not steal focus.
- Consequential execution remains approval-gated.
- Memory is local-first and bounded by default.
- The supplied Conduit ribbon-and-orb mark is canonical.
- **Material Reveal** is the signature motion language and runs only for meaningful continuity moments.
- Codex, Hermes, OpenAI-compatible providers, Gemini, and future engines share one execution contract.

This specification supersedes older product directions that describe Conduit primarily as a Gemini workspace or a generic AI chat application.

## 2. Product promise

At any moment, Conduit should answer four questions without making the user reconstruct their work:

1. What am I trying to accomplish?
2. What changed since I last looked?
3. What context is Conduit using?
4. What is the safest useful next step?

The product succeeds when a user can leave an objective, work across several apps, return later, and continue with the right context and action boundary intact.

## 3. Product boundaries

### In scope

- Persistent objectives and plans.
- A chronological continuity record per objective.
- Bounded app and window context.
- User-approved snippets and summaries.
- Conversations linked to the active objective.
- Engine runs with typed progress and truthful cancellation.
- Approval requests, decisions, action results, and evidence.
- Quiet menu-bar state plus a narrow floating side-rail.
- Local export, retention, and deletion controls.
- Production packaging, CI, accessibility, observability, and recovery.

### Not automatic in production v1

- Full document indexing.
- Continuous screenshots or screen recording.
- Secure-field capture.
- Unattended consequential actions.
- Cloud sync of continuity records.
- Broad autonomous browsing or computer use without a run-specific approval.

Deeper content capture can be introduced later as an explicit source-level opt-in. It must not be implied by the default interface or privacy copy.

## 4. Product architecture

The active objective is the product spine. All surfaces read from and write to the same continuity state.

```text
Observe bounded context
        ↓
Update local continuity record
        ↓
Prepare one next step
        ↓
User continues, asks, or approves
        ↓
Selected execution engine runs
        ↓
Result and action evidence are stored
        └───────────────────────────↺
```

### Surface responsibilities

#### Persistent objective header

Visible across the rail and derived from the active continuity snapshot:

- Objective title and status.
- Attached apps or context count.
- Last meaningful change.
- Current execution state.
- One primary Continue action.
- Compact Conduit mark reflecting the run state.

#### Work

- Create, choose, plan, complete, or abandon objectives.
- Show the resumable next step and recent continuity events.
- Manage attached apps and user-approved context.
- Start or stop Work Mode without duplicating action evidence.

#### Chat

- Reason within the active objective.
- Show the effective engine and bounded context pack before dispatch.
- Stream typed progress and content.
- Preserve interrupted prompts for retry.
- Route consequential proposals to Actions instead of executing invisibly.

#### Actions

- Own approvals, denials, retries, results, and audit evidence.
- Show the exact target, effective context summary, risk, and consequence.
- Never use color as the only risk or status signal.

#### Advanced

- Engine health, installation, diagnostics, and optional integrations.
- Remains visually and navigationally secondary.
- Does not compete with Work, Chat, or Actions as a daily destination.

#### Menu bar

- Open or hide the rail.
- Show a concise current state.
- Provide a small set of high-value commands: Continue, Pause/Resume Work Mode, Settings, Quit.
- Use truthful toggled labels such as Show Rail and Hide Rail.

## 5. Continuity data model

### Core records

```text
Objective
  id, title, status, plan, createdAt, updatedAt

ContinuityEvent
  id, objectiveID, kind, timestamp, source, summary, metadata

ContextSnapshot
  id, objectiveID, appIdentity, windowTitle, approvedSnippet,
  sensitivity, capturedAt, expiresAt

EngineRun
  id, objectiveID, engineID, state, contextDigest,
  startedAt, endedAt, failure, cancellationResult

ApprovalRecord
  id, objectiveID, runID, actionKind, target, risk,
  effectiveContextDigest, decision, decidedAt

ActionEvidence
  id, objectiveID, approvalID, outcome, redactedSummary,
  artifactReference, createdAt

SessionSummary
  id, objectiveID, summary, nextStep, createdAt
```

### Storage

- Use a versioned SQLite database under Application Support.
- Enable migrations, atomic transactions, and integrity checks.
- Keep credentials in Keychain only.
- Do not store raw API keys, authorization headers, full clipboard contents, or secure-field values in the continuity database.
- Apply retention limits by record type.
- Provide export and deletion by objective plus Delete All Local History.
- Persistence failure must remain visible and recoverable; it must never be converted into an empty-success state.

### Context policy

- App identity and window title are bounded local metadata.
- Titles are delimited and treated as untrusted input when sent to an engine.
- Secure fields and excluded apps clear captured context immediately.
- Document text, selected text, files, and screenshots require explicit source-level approval.
- Computer-use approval binds to a digest of the complete effective prompt and context.
- Context packs have explicit size limits and source labels.

## 6. Execution architecture

Every model or agent implements one engine contract rather than introducing provider-specific UI behavior.

```text
ExecutionEngine
  readiness() -> EngineReadiness
  start(EngineRequest) -> AsyncStream<EngineEvent>
  cancel(runID) -> CancellationResult
```

### Engine request

- Objective ID.
- Run ID.
- Conversation turns.
- Bounded context pack.
- Requested capabilities.
- Approval digest when computer use is enabled.
- Provider configuration reference without embedding secrets in persisted data.

### Typed engine events

- preparing
- thinking
- contentDelta
- contentCompleted
- approvalRequired
- actionProgress
- completed
- failed
- cancelling
- cancelled

Transport EOF, malformed SSE, and provider failure are not successful completion. A run completes only after an explicit terminal event.

### Run state machine

```text
idle
  → preparing
  → thinking
  → responding
  → awaitingApproval
  → completed

Any active state may move to failed or cancelling.
Cancelling moves to cancelled only after confirmed engine/process termination.
```

The UI, menu-bar mark, log, and persistence all derive from this authoritative state machine.

## 7. Hermes and sidecar safety requirements

Hermes can perform computer-use work, so Stop is a safety contract.

- Reserve every run ID before process launch.
- Persist pending cancellation intent when cancellation arrives before process registration.
- Register-or-terminate atomically under one run registry lock.
- Remove a process from the registry only after confirmed exit.
- Retain failed termination state so cancellation can be retried.
- Return a typed result distinguishing confirmed stopped, already exited, pending, and termination failed.
- Keep the UI in cancelling state until the result is known.
- Surface authentication, timeout, and termination failures.
- Make the client timeout longer than the full sidecar TERM/KILL grace period.
- Add adversarial tests for cancel-before-registration, TERM/KILL timeout, retry, and overlap prevention.

The runtime must also serialize sidecar startup and termination, ignore stale lifecycle generations, authenticate loopback traffic, require a matching process nonce, and wait for sidecar exit before app termination.

## 8. Visual system

### Canonical identity

The supplied Conduit mark is canonical:

- Open ribbon forming a C-like conduit.
- Cool ice-to-blue upper material.
- Warm ivory-to-peach lower material.
- Gold center orb representing the person or objective.
- Near-black navy ground.

The mark is the primary expressive color object. The interface remains near-black, white, and restrained. Blue and cream gradients stay inside the mark; warm gold is limited to attention and approval. The main Continue action remains a white pill.

### Rail hierarchy

1. Compact objective header.
2. One continuity card with the current next step.
3. Active Work, Chat, or Actions content.
4. Quiet navigation and engine status.

The rail remains narrow, calm, and secondary to the user's real work window. It is not a full-screen dashboard or a chat website.

## 9. Motion system

### Material Reveal

Material Reveal is the approved signature transition:

1. The mark begins as a near-black silhouette.
2. The cool upper ribbon draws clockwise.
3. The warm lower ribbon completes the conduit.
4. The center orb ignites with one restrained halo.
5. The mark settles into a crisp static state.

Target timing for the full reveal is approximately 700 ms. A restored-continuity variant uses approximately 400 ms.

### Operational states

- **Default:** completed static mark.
- **Active:** static ribbon with a softly illuminated center.
- **Thinking:** center becomes three measured gold points.
- **Responding:** two restrained waves leave the center and fade.
- **Approval needed:** one warm halo, then static.
- **Offline:** immediate monochrome mark plus text status.

Material Reveal runs only for meaningful continuity moments:

- First launch.
- Objective created or restored.
- Work context reconnected after a meaningful gap.
- Approval becomes ready.
- A previously unavailable engine becomes usable.

Frequent controls use 120–180 ms physical feedback. The rail does not replay entrance motion on every open, message, or app focus change. Motion never blocks interaction.

### Reduced motion

When Reduce Motion is enabled:

- Use immediate state changes or a brief opacity change.
- Disable path drawing, pulsing, waves, scaling, depth, and blur animation.
- Preserve the same text and accessibility announcements.

This follows Apple's guidance to make motion purposeful, optional, brief, and replaceable: <https://developer.apple.com/design/human-interface-guidelines/motion> and <https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion>.

## 10. Core user flows

### First run

1. Show one skippable Material Reveal.
2. Explain local continuity and bounded context in plain language.
3. Let the user choose optional deeper sources separately.
4. Connect one execution engine.
5. Create or resume the first objective from the current work context.
6. Land on a populated continuity card with one Continue action.

### Daily continuation

1. Detect a meaningful context change without stealing focus.
2. Update the local continuity record.
3. Perform the short menu-bar reveal once.
4. Prepare one suggested next step.
5. On rail open, show what changed, what remains active, and the Continue action.
6. Show the effective engine and bounded context before execution.
7. Route consequential work through Actions.
8. Store the result, evidence, and next resumable step.

### Offline and recovery

- Objectives, history, summaries, and action evidence remain available.
- Engine-dependent controls are disabled with a reason and recovery action.
- Interrupted prompts retain their draft and context.
- Runtime restart, permission loss, persistence failure, and cancellation failure each have specific recovery paths.
- The product never claims Ready, Saved, Completed, or Stopped without confirmation.

## 11. Accessibility requirements

- Full keyboard navigation and visible focus.
- VoiceOver labels, values, selected state, and announcements for meaningful status changes.
- Text and symbol accompany every color status.
- Body and interactive contrast meet WCAG AA.
- Controls meet or exceed comfortable macOS hit-target guidance.
- Dynamic Type/scaled text where practical in the fixed rail.
- Reduce Motion behavior is verified for every custom animation.
- No fast blinking, repetitive peripheral motion, or inaccessible animation-only meaning.
- Destructive actions use explicit naming and confirmation.

Apple's current accessibility guidance is the platform baseline: <https://developer.apple.com/design/human-interface-guidelines/accessibility>.

## 12. Error handling and observability

- Use typed errors for persistence, engine, transport, approval, execution, permissions, and cancellation.
- Preserve retryable user input and context.
- Redact secrets and sensitive context in logs.
- Keep user-facing copy short and actionable.
- Provide diagnostics export without credentials or raw private content.
- Distinguish runtime health from engine readiness.
- Distinguish interrupted from failed from cancelled.
- Record state transitions for debugging without storing full prompts by default.

## 13. Testing strategy

### Unit and state-machine tests

- Objective lifecycle and active-objective invariants.
- Continuity event ordering, compaction, retention, and deletion.
- Context exclusion, bounds, and digest stability.
- Engine readiness and run-state transitions.
- Malformed SSE, explicit terminal events, interrupted streams, and retries.
- Approval binding and action-risk transitions.
- Motion-state derivation and Reduce Motion behavior.

### Integration tests

- Sidecar authentication, nonce ownership, startup, restart, and shutdown.
- Hermes register/cancel races and confirmed process exit.
- Keychain plus continuity-store separation.
- Work Mode launch, resize, focus, restore, and clipboard preservation.
- App termination waits for process cleanup.

### UI and accessibility verification

- First-run, daily continuation, approval, offline, and recovery flows.
- Keyboard-only and VoiceOver passes.
- Contrast, focus, labels, announcements, and hit targets.
- Golden/snapshot coverage for logo states and key rail states.
- Reduced Motion visual verification.

### Release verification

- Swift build and tests.
- Python tests.
- Strict protocol smoke test.
- Static secret and hard-coded-path checks.
- Bundle resources and version verification.
- Codesign and notarization verification when credentials are available.
- Freshly packaged `dist/Conduit.app` is launched after the final build.

## 14. Production acceptance

Conduit is production-ready only when:

- All Critical and Important branch-review findings are resolved.
- Hermes Stop is race-safe and confirms exit.
- Local continuity data survives relaunch and migrations.
- All shipped capabilities are represented truthfully in UI and documentation.
- Accessibility and Reduce Motion checks pass.
- Tests and strict smoke checks pass in CI and locally where supported.
- The release bundle contains only verified resources and executables.
- Signing and notarization status is explicit.
- The release checklist contains current evidence and known environment limitations.

## 15. Implementation decomposition

The implementation plan must be split into sequential, reviewable slices:

1. Close current runtime and Hermes cancellation blockers.
2. Introduce the continuity domain and versioned store.
3. Unify surface state around the active continuity snapshot.
4. Implement the canonical logo assets and Material Reveal state system.
5. Rebuild first-run and daily continuation flows.
6. Harden context, approvals, and action evidence.
7. Complete accessibility, recovery, and copy.
8. Harden protocol, CI, packaging, signing checks, and release documentation.
9. Run whole-product review and integrated production verification.

Each slice must add tests first where practical, receive spec-compliance review and code-quality review, and leave no Critical or Important finding unresolved before the next slice.

