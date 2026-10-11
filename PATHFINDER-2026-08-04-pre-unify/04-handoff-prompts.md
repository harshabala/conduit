# Pathfinder Handoff Prompts — Conduit

**Date:** 2026-08-04  
**Usage:** Copy each fenced block into `/make-plan` (then `/do` when ready).  
**Evidence:** `PATHFINDER-2026-08-04/02-duplication-report.md`, `03-unified-proposal.md`, flowcharts in `01-flowcharts/`.  
**Do not implement from this file alone** — plan first.

---

## U1 — Unify Sidecar HTTP client

```
/make-plan Unify Conduit loopback HTTP into one SidecarHTTPClient

## Goal
Merge RuntimeClient + SuperClient base into a single actor that owns port, token, URLSession, and applyAuth (Bearer + X-Conduit-Token). Keep SSE streamMessage and Super REST as methods on that client. SuperView must stop private reconfigure-every-call and stop manual /health JSON parse.

## Target component
- Single entry: Sources/Conduit/Bridges/SidecarHTTPClient.swift (or rename RuntimeClient and delete SuperClient)
- Lifecycle owner: RuntimeManager mints token once and sets client auth/port (today RuntimeManager.swift:32-36)

## Call sites to rewrite
- RuntimeClient.swift:22-105 (actor, health, streamMessage, applyAuth)
- SuperClient.swift:83-161 (duplicate actor, applyAuth, superStatus, dayflow, cua install, hermesChat)
- SuperView.swift:17-100 (private SuperClient; configure on every refresh/loadDayflow/installCUA/runHermes)
- SuperView.swift:31-47 (manual dataPublic("/health") parse → use typed superStatus only)
- RuntimeManager.swift:18-24 attach + any client type references
- Any tests that reference RuntimeClient only

## Flowcharts
- PATHFINDER-2026-08-04/01-flowcharts/F5-chat-runtime.md
- PATHFINDER-2026-08-04/01-flowcharts/F7-super-advanced.md

## Acceptance
- One applyAuth implementation
- SuperView uses typed superStatus(); SuperClient.swift deleted or reduced to typealiases
- Chat SSE path unchanged behaviorally
- Super dayflow / CUA install / hermesChat still work

## Anti-patterns (reject)
- Protocol with two conforming clients “for flexibility”
- Feature-flagging both clients
- Registry/factory of HTTP transports
```

---

## U2 — Shared Hermes preflight

```
/make-plan Single Hermes computer-use preflight for Chat and Super

## Goal
One preflight used by RuntimeManager.sendCurrentDraft and SuperView.runHermes: if Hermes+CU and !computerUseApprovedForNextRun → proposeComputerUseApproval and abort; on send/run consume one-shot flag exactly once.

## Target component
- AppModel.requireComputerUseApprovalIfNeeded() -> Bool  (or HermesPreflight helper)
- Callers: RuntimeManager.swift:109-131 and SuperView.swift:87-94

## Call sites to rewrite
- RuntimeManager.swift:109-131 (inline gate + consume at 127-131)
- SuperView.swift:87-94 (duplicate gate)
- Ensure consume only on successful dispatch (match current Chat behavior)

## Flowcharts
- F5-chat-runtime.md
- F7-super-advanced.md
- F6-actions-executor.md (consent propose)

## Acceptance
- No duplicated if wantCU && !approved blocks
- Both paths still use same AppModel flag and proposeComputerUseApproval

## Anti-patterns
- Third gate in ActionExecutor
- Different approval semantics for Super vs Chat
```

---

## U3 — Typed computer-use consent + origin tab

```
/make-plan Typed computer-use consent action (delete title string match)

## Goal
Stop identifying CU consent via title.contains("computer use"). Use ActionKind.computerUseConsent or isComputerUseConsent flag set at propose. On approve, set computerUseApprovedForNextRun and restore origin tab (.chat or .superApp) instead of always .chat.

## Target component
- ActionDomain + AppModel.proposeComputerUseApproval / approveAction / rejectAction

## Call sites to rewrite
- AppModel.swift:335-354 proposeComputerUseApproval (set typed kind/flag + origin tab in payload or side field)
- AppModel.swift:595-605 approveAction title match → typed; tab routing
- AppModel.swift:632-638 rejectAction title match
- RuntimeManager.swift:109-115 and SuperView.swift:87-91 (pass origin when proposing)

## Flowcharts
- F6-actions-executor.md
- F7-super-advanced.md (risk: approve jumps to Chat)

## Acceptance
- No string match on "computer use"
- Approving from Super returns to Super (or leaves user ready to re-run Super)
- R3 awaiting still required; still one-shot flag

## Anti-patterns
- Soft matching localized title strings
- Auto-execute CU without approval
```

---

## U4 — Hermes settings commit policy (+ optional shared controls)

```
/make-plan One commit policy for Hermes toggles in Settings and Super

## Goal
Same prefs useHermesEngine and hermesComputerUse must not auto-save in Super and manual-save in Settings. Prefer: boolean prefs auto-persist via AppModel setters; explicit Save remains for API keys/models/base URL.

## Target component
- AppModel.setUseHermesEngine / setHermesComputerUse (or saveSettings split)
- SettingsView.swift:14-18 and SuperView.swift:212-223

## Call sites to rewrite
- SettingsView.swift:14-18 (wire setters that persist)
- SuperView.swift:216-223 onChange saveSettings (route through same setters; remove redundant save if setter saves)
- SettingsView.swift:71-72 Save settings (keys/models; may still call full saveSettings)
- OnboardingView save paths can stay (keys)

## Flowcharts
- F8-settings-credentials.md
- F7-super-advanced.md

## Acceptance
- Toggling Hermes in either surface persists immediately and reloads after restart
- No double-save thrash; no Settings toggle that vanishes until Save

## Anti-patterns
- Keeping two UX policies “just in case”
- Auto-saving API key keystrokes without Save (keys stay explicit)
```

---

## U5 — Shared App Support JSON + honest persist

```
/make-plan Shared Application Support JSON helper and split persistWorkGraph

## Goal
Deduplicate ObjectiveStore and ActionStore encoder/AS-root/silent-I/O. Rename persistWorkGraph so it does not silently mean “also actions”. Batch nested multi-persist on create/resume (helpers take persist: Bool or dirty flag).

## Target component
- Services/AppSupportJSON.swift (or similar)
- AppModel.persistObjectivesAndSessions / persistActionAudit / persistAllLocalState
- ObjectiveStore.swift, ActionStore.swift

## Call sites to rewrite
- ObjectiveStore.swift:4-56
- ActionStore.swift:3-38
- AppModel.swift:265-269 persistWorkGraph
- All call sites of persistWorkGraph (grep): createObjective, resumeObjective, linkSession, plan mutations, actions, AppDelegate terminate, recordFocusEvent soft persist
- create/resume nested persists AppModel.swift:360-385, 459-470

## Flowcharts
- F3-work-graph.md
- F6-actions-executor.md

## Acceptance
- One shared load/save helper
- Terminate still persists work + actions
- createObjective does not write JSON 3× for one click

## Anti-patterns
- Generic “repository framework”
- Merging objectives and actions into one schema
```

---

## U6 — Split status channels

```
/make-plan Separate runtime status from action/settings statusDetail bus

## Goal
AppStatus + runtime detail only written by RuntimeManager lifecycle/stream. Actions and settings must not clobber runtime readiness text. Super engine pills stay local to SuperPanelModel.

## Target component
- AppModel.runtimeDetail (or keep statusDetail for runtime only)
- Optional ephemeral settingsFlash / action feedback field
- Rail header StatusDot binds to runtime only (RailRootView.swift:162-166)

## Call sites to rewrite
- All statusDetail assignments in AppModel actions (552-685), saveSettings (294-296), SuperView (253)
- RuntimeManager.swift statusDetail writes (keep as runtime)
- MenuBarController.swift:60-66 (show runtime; approval count already separate)

## Flowcharts
- F1-app-shell.md
- F5-chat-runtime.md
- F6-actions-executor.md

## Acceptance
- After action success, header still reflects runtime Ready/Error correctly
- Settings saved does not look like runtime failure

## Anti-patterns
- Status provider registry
- Logging every detail to one infinite scroll
```

---

## U7 — Deepen AppModel into services

```
/make-plan Extract WorkGraphService, ActionPipeline, CredentialsStore behind thin AppModel

## Goal
Move domain method bodies off AppModel into deep modules while AppModel remains the SwiftUI ObservableObject façade. Do after U3/U5 so action/persist shapes are stable.

## Target component
- WorkGraphService — from AppModel work APIs 360-470 + ObjectiveStore
- ActionPipeline — from AppModel 335-715 + ActionExecutor + ActionStore
- CredentialsStore — from loadPersisted/saveSettings/identityConfigured + KeychainStore

## Call sites to rewrite
- AppModel.swift methods listed above become forwarders
- Shell views can keep binding to AppModel (no mass UI rewrite required in v1)
- Within-feature: plan mutate helper, seed first inProgress, ActionPolicy wire-or-delete, Keychain persist loop

## Flowcharts
- F3, F6, F8, 00-features.md cross-cutting AppModel hub

## Acceptance
- Behavior unchanged for create objective, propose/approve action, save keys
- AppModel.swift shrinks; services unit-testable without full shell

## Anti-patterns
- Introducing DI container / protocol for every service on day one
- Rewriting all SwiftUI to bypass AppModel in the same PR
- Keeping dual implementations of each method during migration (delete old body)
```

---

## Optional small cleanups (batch into nearest plan)

```
/make-plan Small Pathfinder within-feature cleanups for Conduit

Bundle with related PRs:
1. MenuBarController: rebuild menu on only one of menuNeedsUpdate or menuWillOpen (MenuBarController.swift:47-52)
2. RailPanelController panel color from ConduitTheme canvas constant (RailPanelController.swift:87, ConduitTheme.swift:11)
3. OnboardingView: single leaveConnectStep for skip + advance (OnboardingView.swift:366-389)
4. FocusSensor + WorkModeController: shared AX focused window helper
5. server.py: shared stream_upstream_sse for stream_openai and stream_gemini (server.py:86-221)
6. RuntimeManager.finishStream helper for cancel/success/error (RuntimeManager.swift:77-206)
7. SuperView.append agent result via AppModel helper not raw messages.append (SuperView.swift:103-105)

Cite PATHFINDER-2026-08-04/02-duplication-report.md section B.
Anti-patterns: drive-by refactors outside these sites; new abstraction for single-use helpers.
```

---

## Suggested order

1. U1 → U3 → U2 → U4 → U5 → U6 → U7  
2. Optional cleanups anytime after their parent system is stable  

Pathfinder ends here. Implementation starts only when you run `/make-plan` (and later `/do`) on a prompt above.
