# Conduit — Handoff / Context Document

**Written:** 2026-08-07  
**Owner / primary workspace:** `/Users/harshabalakrishnan/Documents/Projects/Conduit`  
**GitHub:** https://github.com/harshabala/Conduit  
**Purpose of this file:** Give a new chat, agent, or collaborator full context without replaying the full session history.

---

## 1. What Conduit is

**Conduit is a native macOS continuous work assistant** (menu bar + floating side rail), not a web ChatGPT clone.

| Layer | Role |
|--------|------|
| **Shell** | SwiftUI + AppKit, LSUIElement-style accessory app |
| **Runtime** | Local Python sidecar (`127.0.0.1:8742`) for LLM streaming + Super engines |
| **Trust model** | Keys in Keychain; high-risk actions need approval; computer use is one-shot R3 consent |

**Primary user:** Knowledge worker mid-task on macOS — wants continuity and control beside mail/browser/docs, not another full-screen AI app.

**North star (design):** “The Quiet Side-rail” — calm x.ai monochrome (near-black canvas, white pills). Design: `DESIGN.md`, `brand.md`, `PRODUCT.md`.

### Core product surfaces

| Tab | Purpose |
|-----|---------|
| **Work** | Objectives, plan steps, Work Mode tiling, focus context |
| **Chat** | Multi-provider streamed chat (Work Fast / Deep Work / Hermes agent) |
| **Actions** | Propose / approve / execute allowlisted native actions + audit |
| **Settings** | API keys, models, port, Hermes toggles, restart runtime |
| **Advanced (Super)** | Secondary: Hermes one-shot, CUA install, Dayflow journal (RO) |

### CV-safe one-liner

> macOS side-rail cowork assistant for outcome-linked AI chat, risk-gated actions, and one-shot computer-use approval—native shell + secure local runtime for human-in-the-loop collaboration *(in progress)*.

Avoid overselling “full persistent memory” as shipped: local work-context (objectives, sessions, focus trail, action audit) is real; richer Obsidian/QMD memory is still **M4 / docs-level**, not full product.

---

## 2. Repo layout (live code only)

```
Conduit/
├── Sources/Conduit/           # App target
│   ├── App/                   # main.swift, AppDelegate
│   ├── Bridges/               # RuntimeManager, SidecarHTTPClient
│   ├── Core/                  # AppModel (thin ObservableObject façade)
│   ├── Models/                # WorkDomain, ActionDomain
│   ├── Platform/              # FocusSensor, WorkMode, ActionExecutor, BrandAssets, AXHelpers
│   ├── Services/              # WorkGraph, ActionPipeline, Credentials, stores, AppSupportJSON
│   └── Shell/                 # Rail, tabs, theme, HermesEngineControls
├── Sources/ConduitCore/       # RuntimeProtocol, LogRedactor
├── Sidecar/conduit_runtime/   # server.py, super_engines.py
├── scripts/build.sh, run.sh
├── docs/                      # ADRs, contracts, product critiques, plans
├── PATHFINDER-2026-08-04/     # Current architecture map (post-unify)
├── PATHFINDER-2026-08-04-pre-unify/  # Historical pre-unify Pathfinder
├── dist/Conduit.app           # Built app (gitignored-ish / local)
└── vendor/                    # Hermes / CUA / Dayflow forks (deps, not app features)
```

**Ignore for app logic:** `archive/`, most of `vendor/`, `dist/`, build artifacts.

---

## 3. Architecture (post-unify, as of 2026-08-04 work)

```
Shell (MenuBar · Rail · Tabs)
        │
        ▼
AppModel (ObservableObject façade — thin forwarders)
   ├── WorkGraphService → ObjectiveStore → AppSupportJSON
   ├── ActionPipeline → ActionStore / ActionExecutor
   ├── CredentialsStore → Keychain + UserDefaults
   └── messages / draft / tabs / CU one-shot bind fields
        │
RuntimeManager (mint token + sidecar NONCE · spawn · health)
        │
SidecarHTTPClient (SSE chat + Super REST · one applyAuth · RuntimeClientError)
        │
python3 server.py (providers + super routes + redaction)
```

### Critical security / safety behaviors

| Mechanism | Where |
|-----------|--------|
| Sidecar auth | Bearer + `X-Conduit-Token`; env `CONDUIT_SIDECAR_TOKEN` |
| Anti–port hijack | `CONDUIT_SIDECAR_NONCE`; health must echo matching nonce |
| Credentials | Keychain service `ai.conduit.app`; request-scoped to sidecar (not stored by sidecar) |
| Actions | R0–R4 via `ActionPolicy`; allowlisted `ActionExecutor` only |
| Computer use | `ActionKind.computerUseConsent` R3; one-shot flag + **action id + prompt hash** bind; never runs in ActionExecutor |
| Execute re-entry | App-wide `isExecutingAction` + only `.approved` → `.executing` |
| Super token | Must not call `setAuthToken("")` (empty stomp fixed) |
| Secret redaction | `ConduitLog.redact` + server `SECRET_PATTERNS` (+ `api_key=` parity) |
| CU audit | Truncated preview (`truncatedCUPreview`), not full long secrets |

### Hermes / computer use

- **Chat:** `useHermesEngine` / identity → SSE `/v1/message` with `engine=hermes` + optional `computer_use`.
- **Super:** one-shot `POST /v1/super/hermes/chat` (batch); shared CU preflight with Chat.
- **CUA:** optional install via Super; computer use requires Accessibility (+ Screen Recording in practice for real CU).

---

## 4. Build & run

**Requirements:** macOS 14+, Swift 5.9+, Python 3 (stdlib sidecar).

```bash
cd /Users/harshabalakrishnan/Documents/Projects/Conduit
./scripts/build.sh          # release + package dist/Conduit.app + icons + optional cua/hermes bins
open dist/Conduit.app
# or
./scripts/run.sh
```

Also: `swift build -c release`

**Agent rule (`AGENTS.md`):** After packaging, quit the running app and launch the new `dist/Conduit.app` so the user never sits on a stale build.

**Default sidecar port:** `8742` (Settings can change; Restart runtime after).

**Smoke protocol (auth):** `scripts/smoke_protocol.sh` if present.

**Tests:** `swift test` may fail under Command Line Tools only (missing XCTest). Prefer full Xcode for tests; release **app** build still works under CLT.

---

## 5. Git / PR status (as of last session)

| Item | State |
|------|--------|
| **Repo path** | `/Users/harshabalakrishnan/Documents/Projects/Conduit` |
| **Default branch** | `main` |
| **Merged PR #1** | Pathfinder unify U1–U7 + brand icons + review fixes → **merged** to `main` (`6ca695f` tip of that line) |
| **Open PR #2** | `pathfinder/residual-u5-u8` — residual cleanup U5–U8 + Pathfinder docs refresh |
| **Last residual tip** | Includes Super client-only, stream helper, redaction, transcript helpers, superStatus, mintSessionID, mutateActive, AXHelpers, legacy CU drop, shell polish |

When continuing work: `git fetch && git checkout pathfinder/residual-u5-u8` (or merge PR #2 into main first).

---

## 6. What was done in the long agent session (2026-08-03 → 2026-08-04)

Rough chronology (high level):

1. Multi-skill product/design/security hardening; onboarding skip; Grok/API skip paths; CUA prebuild; icons.
2. Design taste + Impeccable / getdesign **x.ai** monochrome applied end-to-end.
3. **Pathfinder #1** → feature flowcharts, duplication, unify proposal.
4. **`/make-plan` + `/do`** → major unify:
   - Single `SidecarHTTPClient`
   - Typed CU consent + origin tab
   - Shared Hermes preflight
   - Hermes toggle auto-persist
   - AppSupportJSON + split persist
   - Status channels (`actionFeedback` / `settingsFlash`)
   - `WorkGraphService` / `ActionPipeline` / `CredentialsStore`
5. Multi-skill **reviews** (standards, spec, find-bugs, security, CSO, check-work, product).
6. **SDD fix pass** for review issues (double execute, nonce, Super token, CU bind, Hermes controls, product wins).
7. **Merged PR #1 to main** and pushed GitHub.
8. **Pathfinder #2** (post-unify residual map).
9. **Residual plan + `/do`** on branch `pathfinder/residual-u5-u8` (PR #2 open).

### Key plans on disk

| Plan | Path |
|------|------|
| Full unify (done on main) | `docs/superpowers/plans/2026-08-04-pathfinder-unify.md` *(may be gitignored under plans/)* |
| Review-fixes SDD | `docs/superpowers/plans/2026-08-04-review-fixes.md` |
| Residual U5–U8 | `docs/superpowers/plans/2026-08-04-pathfinder-residual.md` |
| Pathfinder artifacts | `PATHFINDER-2026-08-04/` |
| Pre-unify archive | `PATHFINDER-2026-08-04-pre-unify/` |
| SDD ledgers | `.superpowers/sdd/` (local scratch; often gitignored) |

### Obsidian

Pathfinder rollup was also copied under vault:

`Startup/My projects/Vibecoded/Conduit Pathfinder 2026-08-04.md`  
Vault root: iCloud Obsidian Documents.

---

## 7. Domain vocabulary (quick)

| Term | Meaning |
|------|---------|
| **Objective / plan step** | Work graph unit; seed plan of 5 steps on create |
| **R0–R4** | Observe → prepare → reversible → external/approval → hard block |
| **effectiveIdentity** | Hermes if `useHermesEngine`, else selected Work Fast / Deep Work |
| **computerUseApprovedForNextRun** | One-shot; bound to action id + prompt hash |
| **Work Mode** | Tile rail left + chosen app right (AX resize) |
| **Focus** | AX frontmost app/title; never read secure fields |
| **Super / Advanced** | Secondary engines UI, not primary nav |

---

## 8. Important files for day-to-day work

| Task | Start here |
|------|------------|
| UI / rail | `Shell/RailRootView.swift`, tab views, `ConduitTheme.swift` |
| Chat send / spawn | `Bridges/RuntimeManager.swift` |
| HTTP to sidecar | `Bridges/SidecarHTTPClient.swift` |
| Actions / CU | `Services/ActionPipeline.swift`, `Platform/ActionExecutor.swift` |
| Work graph | `Services/WorkGraphService.swift` |
| Keys / prefs | `Services/CredentialsStore.swift`, `KeychainStore.swift` |
| Sidecar | `Sidecar/conduit_runtime/server.py`, `super_engines.py` |
| Protocol DTOs / SSE | `Sources/ConduitCore/RuntimeProtocol.swift` |
| Product / design | `PRODUCT.md`, `DESIGN.md` |
| Contract | `docs/contracts/runtime-protocol-v1.md` |

---

## 9. Known gaps / honest backlog

| Area | Notes |
|------|--------|
| **M4 memory** | Obsidian/QMD still mostly ADR/docs; not full product feature |
| **Hermes stream** | Chat hermes path often fake-chunks CLI result, not true token stream |
| **swift test** | May fail under CLT-only (XCTest); use Xcode for tests |
| **PR #2** | Residual branch may still need merge to main |
| **Interactive smoke** | Prefer re-smoke Chat, Super, CU approve, Settings after pull |
| **AppModel** | Still the SwiftUI observation hub (services extracted but root remains) |
| **Vendor** | Hermes/CUA/Dayflow under `vendor/` — large; treat as deps |

---

## 10. How to continue in a new agent session

1. Open repo: `cd /Users/harshabalakrishnan/Documents/Projects/Conduit`
2. Read this handoff + `PRODUCT.md` + `AGENTS.md` + current `PATHFINDER-2026-08-04/00-features.md`
3. Check git: `git status`, `git log -5 --oneline`, open PRs via `gh pr list`
4. Prefer **pathfinder residual PR #2** if still open; else work from `main`
5. Build: `./scripts/build.sh` then launch **new** `dist/Conduit.app`
6. For architecture refactors: start from residual handoffs in `PATHFINDER-2026-08-04/04-handoff-prompts.md` (many already implemented on residual branch)
7. For product UI: follow x.ai monochrome + `ConduitTheme`; no pure black, no teal brand wash, Advanced demoted

---

## 11. Skills / workflow that were used heavily

| Skill / flow | Use |
|--------------|-----|
| `/pathfinder` | Feature map, duplication, unify proposal, handoff prompts |
| `/make-plan` | Phased implementation plans under `docs/superpowers/plans/` |
| `/do` | Subagent-orchestrated execution of plans |
| `/subagent-driven-development` | Per-task implement + review + fix loops |
| Multi-skill reviews | code-review, find-bugs, security-review, CSO, check-work, product-review |

---

## 12. Contact / ownership notes

- Local developer machine: Harsha’s Mac; GitHub user `harshabala`
- Remote: `https://github.com/harshabala/Conduit.git`
- Do **not** hard-code machine home paths into app source (`AGENTS.md`); use Bundle / env / Application Support

---

*End of handoff. Prefer updating this file when you merge PR #2 or ship a release.*
