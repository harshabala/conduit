# Conduit

Conduit is a native macOS work companion: a menu bar app with a floating side rail that keeps an objective and its context beside the apps you are already working in. It is not a standalone chat website.

## Features

- **Work** tab: objectives, plan steps, Work Mode tiling and focus sensing.
- **Chat** tab: streamed chat through a local sidecar; "Work Fast" (OpenAI-compatible) and "Deep Work" (Gemini) identities, with an optional Hermes agent engine.
- **Actions** tab: propose, approve and execute allowlisted native actions, with an audit trail. Higher-risk actions require explicit approval.
- **Settings**: API keys (stored in the macOS Keychain), models, sidecar port, runtime restart.
- **Advanced (Super)**: Hermes one-shot chat, computer-use (CUA) install and one-shot consent, Dayflow journal. The Hermes/CUA/Dayflow forks are vendored under `vendor/` (git-ignored; see `docs/product/SUPER-FORKS.md`).

## Requirements

- macOS 14+ (`Package.swift`: `.macOS(.v14)`)
- Swift 5.9+ (swift-tools-version 5.9; Xcode or Command Line Tools)
- Python 3 (stdlib only, for the sidecar)

## Build & run (no full Xcode required)

```bash
cd Conduit   # your clone
./scripts/build.sh
open dist/Conduit.app
```

Or:

```bash
./scripts/run.sh
```

## First-run journey

1. Launch Conduit — menu bar bolt + rail open.
2. Complete **onboarding** (Welcome → Connect a model → Ready).
3. Paste at least one API key:
   - **Work Fast** — OpenAI (or OpenRouter/Grok with matching base URL)
   - **Deep Work** — Gemini
4. Start chatting — streamed reply in the rail.
5. Work tab — create an objective, choose a work app, and continue the session.
6. Quit and reopen — keys (Keychain), objectives, sessions, and onboarding completion persist.

To replay onboarding: **Settings → Show onboarding again**.

Design: `PRODUCT.md`, `DESIGN.md`, `brand.md`. Agent conventions: `AGENTS.md`.

## Tests

```bash
./scripts/swift_test.sh   # swift test, plus the Testing plugin path when only Command Line Tools are installed
```

`./scripts/verify.sh` runs everything that can run locally (version check, shellcheck, ruff, sidecar tests, build, tests, protocol smoke) and lists what it skipped. Sidecar tests alone: `python3 -m unittest discover -s Sidecar/tests`.

Swift tests use Swift Testing (Swift 6 toolchain: Xcode 16+ or matching Command Line Tools); they `@testable import Conduit`, so app-target logic such as the action policy is covered. If your newest SDK cannot build SwiftUI macros, point `SDKROOT` at an older installed SDK. `./scripts/smoke_protocol.sh` is a protocol smoke script.

## Structure

```
Sources/Conduit/       App target: App, Bridges, Core, Models, Platform, Services, Shell
Sources/ConduitCore/   Shared runtime protocol and log redaction
Sidecar/conduit_runtime/  Local Python sidecar (server.py, super_engines.py)
Tests/ConduitTests/    Unit tests
scripts/               build.sh, run.sh, smoke_protocol.sh
docs/                  ADRs, contracts, audit, product and vision notes
```

## Runtime protocol

See [`docs/contracts/runtime-protocol-v1.md`](docs/contracts/runtime-protocol-v1.md).

Sidecar: `Sidecar/conduit_runtime/server.py` on `127.0.0.1:8742`.

## Docs

See also `ARCHITECTURE.md`, `SECURITY.md`, `PRIVACY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `docs/RUNBOOK.md`, `docs/RELEASING.md`, `docs/PRODUCTION_READINESS.md`.

| Doc | Path |
|-----|------|
| Product spec (external) | Your Downloads v1.0 plan |
| Repo audit | `docs/audit/repository-audit.md` |
| ADRs | `docs/adr/` |
| Vision research | `docs/vision/` |

## Milestone map

| Milestone | Status |
|-----------|--------|
| M1 Conversational shell | **Done** |
| M2 Objective Work Mode | **Done** — Work tab, plans, tiling, focus sensing |
| M3 Safe execution | **Done** — Actions tab, approvals, audit |
| **Super forks** | **Done** — Hermes + Dayflow + CUA in vendor/ + Super tab |
| M4 Durable continuity | **Not shipped** — Obsidian/QMD design and integration remain separate work |

## Alpha verification

Run the repeatable local gate in
[`docs/product/alpha-release-checklist.md`](docs/product/alpha-release-checklist.md).

## License

No license file is included in this repository; all rights reserved by the owner unless one is added.

## Legacy

Pre-M1 incomplete sources: `archive/legacy-pre-m1/`.
