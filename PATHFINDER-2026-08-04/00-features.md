# Pathfinder Feature Inventory — Conduit (post-unify re-run)

**Date:** 2026-08-04  
**HEAD:** `6ca695f` on `main`  
**Scope:** Live SPM app (`Sources/Conduit`, `Sources/ConduitCore`, `Sidecar/`) — not `archive/`, `vendor/`, `dist/`  
**Note:** Prior pack archived as `PATHFINDER-2026-08-04-pre-unify/`. This re-run reflects SidecarHTTPClient, domain services, CU bind, sidecar nonce.

**Source:** Feature Discovery subagent + orchestrator boundary merge

## Feature boundaries (approved for flowchart fan-out)

| ID | Feature | Entry points | Core files | Purpose |
|----|---------|--------------|------------|---------|
| F1 | **app-shell** | `main.swift:3`, `AppDelegate.swift:12`, `MenuBarController.swift:15`, `RailPanelController.swift:41`, `RailRootView.swift:13` | App/*, Shell/MenuBar*, Rail*, ConduitTheme, BrandAssets | Launch, menu bar, floating rail, tabs, tokens |
| F2 | **onboarding** | `RailRootView.swift:15`, `OnboardingView.swift:3`, `AppModel.completeOnboarding` | OnboardingView, AppModel onboarding | Welcome→Connect→Ready; land Chat when ready |
| F3 | **work-graph** | `WorkView.swift:12`, `WorkGraphService.swift` | WorkView, WorkDomain, WorkGraphService, ObjectiveStore | Objectives, plan steps, sessions |
| F4 | **focus-workmode** | `FocusSensor.swift:12`, `WorkModeController.swift:15`, `WorkView` Work Mode | FocusSensor, WorkModeController | AX focus poll, Work Mode tiling + hint chip |
| F5 | **chat-runtime** | `ChatView.swift:3`, `RuntimeManager.swift:110`, `SidecarHTTPClient`, `server.py` | ChatView, RuntimeManager, SidecarHTTPClient, RuntimeProtocol, server.py | Spawn+nonce, SSE chat, providers, CU preflight |
| F6 | **actions-pipeline** | `ActionsView.swift:3`, `ActionPipeline.swift`, `ActionExecutor.swift:32` | ActionPipeline, ActionDomain, ActionStore, ActionExecutor, Rail banner | Propose/approve/execute + CU consent bind |
| F7 | **super-advanced** | `SuperView.swift:118`, Super REST on SidecarHTTPClient, `super_engines.py` | SuperView, SidecarHTTPClient Super APIs, super_engines.py | Hermes once, CUA install, Dayflow RO |
| F8 | **settings-credentials** | `SettingsView.swift`, `CredentialsStore.swift`, `HermesEngineControls.swift` | SettingsView, CredentialsStore, KeychainStore, HermesEngineControls | Keys, prefs, shared Hermes toggles, restart |

## Cross-cutting (not separate flowcharts)

- **AppModel façade** — thin forwarders to WorkGraphService / ActionPipeline / CredentialsStore
- **Log redaction** — LogRedactor + server SECRET_PATTERNS + CU audit truncate
- **Auth + nonce** — RuntimeManager mints; SidecarHTTPClient attaches; Super must not clear token with empty string

## Explicit non-features

- M4 Obsidian/QMD (docs only)
- `archive/legacy-pre-m1/`
- `vendor/*` forks (runtime deps)

## Notes for Phase 1

- Chat-runtime happy path: mint token+nonce → spawn → health nonce match → POST SSE → deltas → done
- Actions: propose → approve (typed CU or allowlist) → execute (guard re-entry) → evidence
- Super: superStatus → optional CU gate → hermesChat / dayflow
