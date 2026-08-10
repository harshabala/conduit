# Conduit — Agent presence, work journal, and computer-use safety

**Status:** Approved design; implementation pending  
**Date:** 2026-08-10

## Summary

Conduit should feel like a calm, present agent rather than a chat window. The
native rail owns the visible relationship with the user: a persistent animated
agent mark, a live work context, clear computer-use consent, and a local
activity history. The sidecar remains the execution and provider boundary.

This design connects four product planes through one sanitized activity model:

1. Agent presence and motion.
2. Opt-in Work Journal capture.
3. Computer-use safety and auditability.
4. Explicit durable memory export.

The current repository has native bridges for Hermes, CUA, and Dayflow, but the
vendor trees are not present in this checkout. The implementation must therefore
keep those engines capability-detected and optional; it must not claim that a
vendor binary is packaged until packaging is separately verified.

## Product principles

- The user always knows whether Conduit is idle, thinking, responding, acting,
  capturing, paused, or offline.
- Observation and action are separate permissions. Screen Recording does not
  imply computer-use approval, and computer-use approval does not imply
  screenshot export.
- AX is the first context signal. Screenshots are an opt-in fallback, not the
  default source of truth.
- All durable records are local and human-readable where practical.
- Safety states are visible, interruptible, and recoverable.
- The animated mark communicates state; it never becomes a decorative loading
  loop that hides what the system is doing.

## System boundary

```mermaid
flowchart LR
    UI["Bottom-left agent presence + menu bar"] --> BUS["Sanitized agent activity bus"]
    BUS --> CHAT["Chat and runtime"]
    BUS --> CUA["Computer-use controller"]
    BUS --> JOURNAL["Work Journal"]
    POLICY["Privacy and safety gate"] --> BUS
    JOURNAL --> LOCAL["Local event ledger + optional frames"]
    JOURNAL --> MD["Explicit Markdown export"]
    MD -. later .-> QMD["QMD retrieval"]
```

The activity bus is a native, in-process projection of events from the runtime,
action pipeline, focus sensor, journal, and permission doctor. It is not a
second agent runtime and does not carry raw prompts, credentials, window
titles, screenshots, or Accessibility trees.

## Shared activity contract

Add a narrow activity domain rather than coupling the UI directly to every
engine:

```text
AgentPresenceState = default | active | thinking | responding | offline
AgentActivityKind  = chat | computer_use | approval | capture | journal | system
AgentActivityPhase = requested | waiting | running | paused | blocked |
                     completed | cancelled | failed
```

Each activity event contains:

- a generated event ID and timestamp;
- session ID and optional objective ID;
- source and kind;
- public-safe phase and summary;
- optional target app name/bundle ID after policy filtering;
- optional severity;
- no raw prompt, response, frame, AX value, credential, or secret.

The bus has two projections:

- an ephemeral bounded stream for the live rail, menu-bar state, and current
  status;
- a durable redacted event ledger for the Work Journal and Actions history.

State transitions must be centralized so an event cannot leave the icon,
capture indicator, and audit log disagreeing about the current operation.

## Agent presence and animation

### Placement and interaction

Add a persistent `AgentPresenceDock` at the bottom-left of the rail, outside
the scrolling tab content. It remains present across Work, Chat, Actions, and
Settings after onboarding. The menu-bar mark mirrors the same state at a
smaller scale.

Clicking the dock opens a compact “Now” popover containing:

- current objective and agent state;
- current app or computer-use target, if safe to show;
- Work Journal capture state and a pause/resume control;
- recent redacted events;
- an emergency Stop control whenever a run is active.

The dock and menu-bar image share a procedural mark renderer. The renderer
draws the rounded-cap C arc and center dot instead of depending on a raster
animation sprite sheet. The rail may use the blue-to-cream brand gradient. The
menu bar should render an appearance-aware color image where possible, with a
template monochrome fallback for contrast or unsupported appearances.

### State mapping

| State | Meaning | Motion |
|---|---|---|
| `default` | Runtime ready and idle | Nearly still; a slow, low-contrast center-dot breath |
| `active` | Rail/menu interaction is active | Subtle lift/glow and short return; no continuous spin |
| `thinking` | Request accepted; waiting for useful output | Three internal dots pulse in sequence |
| `responding` | Streamed text or approved agent work is progressing | Concentric center rings pulse while the activity is live |
| `offline` | Runtime unavailable, paused, or failed | Gray mark; no animation |

Computer use is a submode, not a sixth top-level state:

- approval pending: `active` plus an amber attention outline and “Approval
  needed” label;
- computer-use execution: `responding` plus a small cursor/target treatment
  and “Controlling <app>” label;
- blocked or cancelled: cross-fade to `active` or `offline` with the reason in
  the popover and event log.

Motion requirements:

- use interruptible state transitions and stop all timers/tasks when the dock
  leaves the hierarchy or the app terminates;
- keep idle breathing around a multi-second cadence and attention feedback
  under 300 ms;
- do not animate keyboard-only navigation or repeatedly re-triggered status
  changes;
- honor `accessibilityDisplayShouldReduceMotion` with static geometry, opacity
  changes, and cross-fades only;
- expose a stable accessibility label such as “Conduit, responding” rather
  than exposing animation frames.

## Work Journal

### Sources

`WorkJournal` consumes multiple sources through adapters:

- `FocusSensorSource`: current AX-trusted app, safe app name, secure-field and
  exclusion state;
- `ConduitActivitySource`: chat, Work Mode, approvals, computer-use, and
  runtime events;
- `DayflowSource`: read-only timeline cards from the optional Dayflow database;
- `ScreenCaptureSource`: optional ScreenCaptureKit fallback when the user has
  enabled capture for the active Work session.

Dayflow remains an external source in the first implementation. Conduit should
  merge its cards with native events in the timeline but should not fork or
  duplicate Dayflow capture until the native journal contract proves useful.

### Consent and capture lifecycle

Capture is off by default and scoped to a Work session:

```text
off → armed → capturing → paused → capturing → ended
                 ↘ blocked / unavailable
```

Rules:

- no Screen Recording request or frame capture before the user enables it;
- the Work surface and presence dock show capture state persistently;
- Pause is immediate and leaves a visible gap in the timeline;
- Accessibility events remain subject to the existing sensing pause and app
  exclusion controls;
- secure fields, password roles, excluded bundle IDs, TCC/security dialogs,
  and explicitly paused periods are hard gaps;
- AX summaries are preferred; screenshots are sampled only when AX is sparse
  or a configured fallback is required;
- raw frames never go to a model automatically;
- raw media stays under Conduit Application Support with a bounded rolling
  retention/size policy; the durable journal stores metadata and derived cards;
- only structured, user-approved summaries are eligible for Obsidian export.

The first journal backend should be an actor-owned append-only event store with
rotating day files and a separate local media directory. The storage interface
must hide this choice so a later SQLite index can replace scanning without
changing the source or UI contracts.

### Journal UI and export

The Work surface gains a compact timeline showing source, time, app, and safe
summary. The UI distinguishes:

- observed context;
- agent activity;
- computer-use action;
- capture paused/blocked;
- user approval or cancellation.

M4.1 remains the first durable export: the user explicitly saves a structured
objective/session Markdown snapshot under `Sources/Conduit/sessions/`. A future
journal export may write daily pages under `Work/Journal/`, but it must remain a
separate explicit action and must not silently export raw screenshots.

## Computer-use safety

### User journey

1. The user asks Conduit to perform a task.
2. Conduit shows the intended target app, high-level action, and whether the
   operation can affect another app or external system.
3. For computer use, Conduit creates a one-shot approval bound to the session,
   prompt hash, origin tab, and target context.
4. The user approves or rejects from the rail banner or Actions tab.
5. On approval, the dock shows the target app and an emergency Stop control.
6. The run emits sanitized lifecycle events until it completes, is cancelled,
   changes target, or is blocked.
7. A changed prompt, target app, secure field, or safety condition revokes the
   one-shot approval and requires a fresh decision.

### Restrictions

- R4 remains hard-blocked.
- Passwords, secure fields, secrets, and credential entry are never automated
  by default.
- TCC/security dialogs, admin prompts, installs, account/security changes,
  purchases, payments, deletion, and message sending require separate explicit
  approval or remain blocked by policy.
- No shell execution is introduced through the computer-use path.
- A target-app change invalidates the run.
- Capture is not permission to act, and computer-use approval is not permission
  to export captured content.
- Emergency Stop cancels the active run, stops the owned process/task where
  possible, and records the cancellation.

### Audit contract

Extend the existing `ActionPipeline`/`action_audit.json` model with redacted
activity lifecycle events rather than storing full transcripts. Record:

- requested, previewed, approved, started, tool/action observed, blocked,
  paused, completed, failed, and cancelled;
- timestamp and session/objective linkage;
- safe target app and action category;
- result or recovery instruction;
- approval/revocation reason.

Prompt previews remain bounded and redacted. Event logs never store raw
screenshots, window titles, credentials, or full model context.

## Durable memory integration

The approved M4.1 design remains unchanged:

- explicit “Save to memory” only;
- native security-scoped vault selection;
- append-only structured Markdown;
- no transcript, raw AX, screenshots, or credentials;
- QMD indexing and retrieval deferred until the write contract is proven.

The journal and computer-use ledgers may contribute structured app names,
outcome summaries, and safe plan evidence to the snapshot projection, but they
must not bypass the explicit save action.

## End-to-end user journey

1. First launch presents provider setup plus a permission doctor. Accessibility
   is required for Work Mode/focus context. Screen Recording and CUA are
   optional capabilities with separate explanations.
2. The user creates or resumes an objective. The presence dock appears in its
   quiet default state.
3. The user enters Work Mode and optionally enables session capture. The dock
   and timeline show exactly when observation is active.
4. The user chats. The mark moves through Thinking and Responding; Stop is
   always available while streaming.
5. The user requests an external action. Conduit previews it and asks for
   approval according to the existing risk policy.
6. If computer use is approved, the dock identifies the target app, the live
   event log updates, and target changes or secure fields stop the run.
7. The user pauses capture, rejects an action, or stops the agent at any time.
   Each action leaves a clear, redacted local record.
8. The user reviews the timeline and explicitly saves the structured session
   summary to Obsidian.
9. Ending or quitting persists local state but does not silently write a vault
   file or start a capture session.

## Implementation decomposition

The implementation plan must keep write scopes disjoint:

### Foundation (serial)

- Define shared activity/event DTOs and the presence reducer in `ConduitCore`.
- Add redaction and bounded event-log behavior.
- Preserve the current M1-M3 runtime and approval contracts.

### Parallel slices

1. **Presence renderer and dock** — procedural C mark, five states, menu-bar
   parity, computer-use submode, reduced motion, accessibility labels.
2. **M4.1 memory bridge** — pure snapshot DTO/renderer, atomic writer, native
   bookmark adapter, Settings and Work controls.
3. **Work Journal** — source adapters, opt-in capture state machine, local event
   store, retention, timeline projection, and Dayflow read-only merge.
4. **Computer-use observability** — run lifecycle events, emergency Stop,
   target invalidation, live event projection, and audit UI.

### Integration and hardening

- Wire the four slices through the activity bus and `AppModel`.
- Add onboarding/permission doctor states.
- Update documentation and alpha acceptance checklist.
- Package only capabilities that are detected and verified.

## Verification

Automated checks should cover:

- presence state reduction and transition cleanup;
- reduced-motion rendering decisions;
- event redaction and bounded retention;
- capture consent and pause/resume transitions;
- secure/excluded app gaps;
- computer-use approval binding, revocation, stop, and hard blocks;
- M4.1 Markdown determinism and append-only writes.

Manual macOS acceptance should cover:

- light/dark menu bars and rail rendering;
- all five icon states plus reduced motion;
- Screen Recording opt-in, pause, secure field, and exclusion behavior;
- CUA permission doctor, approval, active control, target change, stop, and
  audit trail;
- Dayflow present/absent behavior;
- explicit Obsidian snapshot save and relaunch authorization reuse.

The environment limitation remains explicit: native UI/TCC acceptance and
XCTest require a full Xcode installation; `swift build`, sidecar tests, smoke
protocol checks, and static checks remain the available baseline until then.

## Completion criteria

This design is implemented when Conduit has a truthful, visible, interruptible
agent presence; an opt-in local work journal; a bounded and auditable
computer-use path; and an explicit structured memory export, with each plane
independently testable and no capability silently implying another permission.

