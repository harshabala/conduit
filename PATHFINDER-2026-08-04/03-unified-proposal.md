# Unified Architecture Proposal — Conduit

**Date:** 2026-08-04  
**Role:** Pathfinder Phase 3 (orchestrator synthesis)  
**Basis:** `02-duplication-report.md` accidental clusters only  
**Principle:** Simplest unification wins — prefer deletion and one path over new abstraction layers.

---

## Target shape (what should exist)

```
┌─────────────────────────────────────────────────────────────┐
│  Shell (AppKit + SwiftUI)                                    │
│  MenuBar · RailPanel · RailRoot · Tab views                  │
└───────────────────────────┬─────────────────────────────────┘
                            │ observes / calls thin façade
┌───────────────────────────▼─────────────────────────────────┐
│  AppModel (composition root — thin)                          │
│  @Published UI state · forwards to services                  │
└───┬─────────────┬──────────────┬─────────────┬──────────────┘
    │             │              │             │
    ▼             ▼              ▼             ▼
 WorkGraph    ActionPipeline  Credentials   FocusBridge
 Service      Service         Service       (sensor + events)
    │             │              │
    ▼             ▼              ▼
 JSON AS      JSON audit      Keychain + UD
    │
    └──────────────┬──────────────────────────┐
                   ▼                          ▼
         SidecarHTTPClient (one)      RuntimeLifecycle
         · applyAuth once             · spawn / health loop
         · health()                   · owns token mint
         · streamMessage (SSE)        · injects client
         · superJSON (REST)
                   │
                   ▼
              python sidecar
         /health · /v1/message · /v1/super/*
```

**Not proposed:** registries, feature flags for dual paths, factories for two clients.

---

## Unified systems

### U1 · `SidecarHTTPClient` (single loopback client)

**Entry point:** `Bridges/SidecarHTTPClient.swift` (new; merge RuntimeClient + SuperClient base)  
**Owned by:** `RuntimeManager` (lifecycle still mints token, attaches once).

| Old call site | Becomes |
|---------------|---------|
| `RuntimeClient.applyAuth` `RuntimeClient.swift:101-105` | Shared private method on one actor |
| `SuperClient.applyAuth` `SuperClient.swift:100-104` | **Deleted** |
| `RuntimeClient.health` / `streamMessage` | Methods on unified client |
| `SuperClient.hermesChat` / dayflow / cua install / data | REST methods on same client |
| `SuperView` private client + per-call configure `SuperView.swift:17-100` | Inject `RuntimeManager.client` or shared actor; configure on port/token change only |
| Manual `/health` parse `SuperView.swift:31-47` | `client.superStatus()` only (`SuperClient.swift:106-116` logic retained, used) |

**Capability loss:** None — SSE and REST remain as methods.  
**Reject:** Keeping both actors “behind a protocol for flexibility.”

---

### U2 · `HermesPreflight` + dual transport (keep transports, unify gate)

**Entry point:** `AppModel.requireComputerUseApprovalIfNeeded() -> Bool`  
(or small free function used by Chat + Super)

| Old call site | Becomes |
|---------------|---------|
| `RuntimeManager.swift:109-131` CU gate | Call shared preflight; if blocked, return |
| `SuperView.swift:87-94` CU gate | Same preflight |
| Chat `POST /v1/message` hermes | **Keep** (stream + history + preamble) |
| Super `POST /v1/super/hermes/chat` | **Keep** (one-shot) OR optionally Super routes through Chat helpers for transcript — prefer keep server route, unify **transcript write** via `AppModel.appendAgentResult(prompt:result:)` |

**Capability loss:** None if both HTTP routes remain. Optional later: Super uses same SSE path (not required for first unification).

---

### U3 · Typed computer-use consent (delete title match)

**Entry point:** `ActionKind.computerUseConsent` (or `ConduitAction.isComputerUseConsent: Bool` set at propose)

| Old call site | Becomes |
|---------------|---------|
| `proposeComputerUseApproval` `AppModel.swift:335-354` | Set typed kind/flag; still R3 awaiting |
| `approveAction` title contains `"computer use"` `AppModel.swift:595` | `if action.isComputerUseConsent` |
| `rejectAction` `AppModel.swift:632` | Same predicate |
| Tab always `.chat` `AppModel.swift:603` | Restore **origin tab** (`.chat` or `.superApp`) stored on action payload |

**Capability loss:** None. Super re-run UX fixed.

---

### U4 · Single settings commit policy for Hermes prefs

**Entry point:** `AppModel.setHermesEngine(_:)` / `setHermesComputerUse(_:)` that always `saveSettings()` (or never auto-save — pick **one**).

**Recommendation:** **Auto-persist boolean prefs** (Hermes toggles, port already explicit); keep **explicit Save** for API keys / base URL / models only.

| Old call site | Becomes |
|---------------|---------|
| `SettingsView.swift:14-18` toggles | Call setters that persist |
| `SuperView.swift:216-223` onChange save | Call same setters (delete duplicate onChange if bindings go through setters) |
| `SettingsView.swift:71-72` Save | Keys + models + base URL only (or full save still OK) |
| Dual toggle UI | Optional: one shared `HermesEngineControls` view used by Settings + Super |

**Capability loss:** None. Consistency wins over “batch form purity” for booleans.

---

### U5 · Shared Application Support JSON + honest persist names

**Entry point:** `Services/AppSupportJSON.swift` with `load/save<T: Codable>(filename:)`  
**Rename:** `persistWorkGraph()` → split:

- `persistObjectivesAndSessions()`
- `persistActionAudit()`
- `persistAllLocalState()` (calls both; used on terminate)

| Old | Becomes |
|-----|---------|
| `ObjectiveStore` encoder/root boilerplate | Use shared helper |
| `ActionStore` twin | Use shared helper |
| `AppModel.persistWorkGraph` writing actions | Call split methods; outer create/resume batch once (`persist: Bool` on helpers — W5) |

**FocusSensor** `excluded_bundles`: load/save via AppModel or small `Preferences` type — no direct UserDefaults in sensor.

---

### U6 · Status channels (stop multiplex bus)

**Entry point:** Keep `AppStatus` for runtime lifecycle only. Split detail:

| Channel | Owner | Writers |
|---------|-------|---------|
| `runtimeStatus` / `runtimeDetail` | RuntimeManager | start/health/stream only |
| `actionBanner` / last action detail | ActionPipeline | propose/execute |
| `settingsFlash` (optional, ephemeral) | Credentials | “Settings saved” |
| Super `engineStatus` pills | SuperPanelModel | already local — keep |

UI binds header StatusDot to **runtime** only. Action urgency stays on approval banner.

| Old | Becomes |
|-----|---------|
| Random `statusDetail =` in actions/settings | Domain-specific field or ephemeral toast |
| Super disconnected `statusText` | May remain for engine install log; surface errors also to Super log |

**Capability loss:** Slightly less “one string everywhere” — **acceptable**; current bus overwrites (e.g. action detail clobbering runtime ready).

---

### U7 · Deepen AppModel (services, not new frameworks)

**Thin façade on AppModel; move bodies to:**

| Service | From | Entry methods |
|---------|------|---------------|
| `WorkGraphService` | `AppModel` 360–470, `ObjectiveStore` | create/resume/updateStep/persist |
| `ActionPipeline` | `AppModel` 335–715, `ActionExecutor`, `ActionStore` | propose/approve/execute |
| `CredentialsStore` | `AppModel` 227–330, `KeychainStore` | load/save/identityConfigured |

AppModel holds references and `@Published` projections. **No** protocol hierarchy unless testing demands it later.

Within-feature cleanups ride along:

- Plan mutate helper (W4), seed first step (W6)
- Wire or delete `ActionPolicy` (W10)
- `finishStream` helper (W9)
- `stream_openai`/`stream_gemini` shared loop (W8) in sidecar
- Menu single rebuild (W1); theme canvas NSColor (W2)
- AX focused-window helper (W7)

---

## Combined proposed flowchart

```mermaid
flowchart TD
  LAUNCH["main + AppDelegate<br/>App/main.swift:3 · AppDelegate.swift:12"]
  LOAD["CredentialsStore.load + WorkGraph.load + ActionAudit.load<br/>AppModel façade"]
  LIFE["RuntimeLifecycle.startIfNeeded<br/>mint token → SidecarHTTPClient"]
  SPAWN["Process python3 server.py<br/>RuntimeManager today:26-60"]
  HEALTH["SidecarHTTPClient.health loop"]
  SHELL["MenuBar + Rail · tabs"]
  WORK["WorkGraphService<br/>create/resume/plan"]
  CHAT["Chat send → HermesPreflight → streamMessage SSE"]
  SUPER["Super REST via same SidecarHTTPClient<br/>superStatus / hermesChat / dayflow"]
  ACT["ActionPipeline propose/approve/execute"]
  CU["Typed computerUseConsent action<br/>origin tab restore"]
  SET["CredentialsStore: keys Save; toggles auto-persist"]
  STAT["runtimeStatus only for header<br/>actionBanner separate"]

  LAUNCH --> LOAD --> LIFE --> SPAWN --> HEALTH --> SHELL
  SHELL --> WORK
  SHELL --> CHAT
  SHELL --> SUPER
  SHELL --> ACT
  CHAT --> CU
  SUPER --> CU
  CU --> ACT
  SHELL --> SET
  LIFE --> STAT
  ACT --> STAT
```

---

## Migration order (for /make-plan)

1. **U1** SidecarHTTPClient + Super uses typed status (unblocks F7 cleanups)
2. **U3** Typed CU consent + origin tab (safety/UX correctness)
3. **U2** Shared Hermes preflight
4. **U4** Settings commit policy (+ optional shared toggle view)
5. **U5** JSON helper + persist rename + batch persist
6. **U6** Status channel split
7. **U7** Extract services (can parallel after U5)

Do **not** implement dual paths behind flags. Each step should leave one live path.

---

## Explicitly rejected

| Anti-pattern | Why |
|--------------|-----|
| Protocol + two client implementations forever | Auth already identical — merge |
| Feature-flag both Hermes HTTP routes “for safety” | Keep both transports only if product needs stream + batch; no flag |
| Registry of “status providers” | Two–three fields suffice |
| Full Redux / TCA rewrite | Out of scope; deepen modules only |
| Unifying multi approval UIs into one surface | Legitimate multi-surface product |
