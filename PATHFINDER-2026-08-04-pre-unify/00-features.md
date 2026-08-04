# Pathfinder Feature Inventory — Conduit

**Date:** 2026-08-04  
**Scope:** Live SPM app (`Sources/Conduit`, `Sources/ConduitCore`, `Sidecar/`) — not `archive/`, `vendor/`, `dist/`  
**Source:** Feature Discovery subagent + orchestrator boundary merge

## Feature boundaries (approved for flowchart fan-out)

| ID | Feature | Entry points | Core files | Purpose |
|----|---------|--------------|------------|---------|
| F1 | **app-shell** | `main.swift:3`, `AppDelegate.swift:12`, `MenuBarController.swift:15`, `RailPanelController.swift:41`, `RailRootView.swift:13` | App/*, Shell/MenuBar*, Rail*, ConduitTheme, BrandAssets | Launch, menu bar, floating rail, tabs, design tokens |
| F2 | **onboarding** | `RailRootView.swift:15`, `OnboardingView.swift:3`, `AppModel.swift:303` | OnboardingView, AppModel onboarding | First-run Welcome→Connect→Ready |
| F3 | **work-graph** | `WorkView.swift:12`, `AppModel.swift:357` | WorkView, WorkDomain, ObjectiveStore, AppModel work APIs | Objectives, plan steps, session link |
| F4 | **focus-workmode** | `FocusSensor.swift:12`, `WorkModeController.swift:15`, `RailRootView.swift:23` | FocusSensor, WorkModeController, AppModel focus/workContext | AX focus poll, Work Mode tiling |
| F5 | **chat-runtime** | `ChatView.swift:3`, `RuntimeManager.swift:89`, `server.py:369` | ChatView, RuntimeManager, RuntimeClient, RuntimeProtocol, server.py | Streamed chat, sidecar spawn, SSE, providers |
| F6 | **actions-executor** | `ActionsView.swift:3`, `AppModel.swift:552`, `ActionExecutor.swift:32` | ActionsView, ActionDomain, ActionStore, ActionExecutor, AppModel | Propose/approve/execute allowlisted actions |
| F7 | **super-advanced** | `SuperView.swift:112`, `SuperClient.swift:106`, `super_engines.py` | SuperView, SuperClient, super_engines.py, server super routes | Hermes/CUA/Dayflow bridges |
| F8 | **settings-credentials** | `SettingsView.swift:4`, `KeychainStore.swift:16`, `AppModel.swift:274` | SettingsView, KeychainStore, AppModel settings | Keys, identities, runtime port, toggles |

## Cross-cutting (not separate flowcharts)

- **AppModel hub** — every feature mutates shared state (god object).
- **Log redaction** — `LogRedactor.swift` + `server.py` SECRET_PATTERNS.
- **Auth token** — RuntimeManager mints; RuntimeClient/SuperClient attach; server enforces.

## Explicit non-features (live)

- M4 Obsidian/QMD (docs only)
- `archive/legacy-pre-m1/`
- `vendor/*` forks (runtime deps, not app features)

## Notes for Phase 1

- Primary happy path for chat-runtime must include spawn → health → POST SSE → deltas → done.
- Actions path: propose → await approval (if R2/R3) → execute → evidence.
- Super path: status → optional CU approval → hermes chat / dayflow RO.
