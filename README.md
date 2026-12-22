# Conduit

> A native macOS menu bar companion that keeps your objective, chat and approved actions in a side rail beside the apps you are working in.

![Platform](https://img.shields.io/badge/macOS_14+-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift_5.9+-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-gray)

<!-- TODO: hero screenshot or GIF of the rail beside a work app (real capture, e.g. docs/screenshots/rail.png). -->

## What it does

- Sits in the menu bar and opens a floating side rail, so the assistant stays next to the work instead of in a separate chat website.
- Streams chat from the AI providers you already pay for, through a local Python sidecar on loopback.
- Proposes native actions (open an app or URL, copy, insert text, prepare an email) and runs them only under a risk-tiered approval policy, with an audit trail.

## Features

| Area | What is there today |
|------|---------------------|
| **Work** tab | Objectives, plan steps, Work Mode tiling and focus sensing. A demo "Find PM roles" goal runs on fixture data. |
| **Chat** tab | Streamed chat through the sidecar. "Work Fast" (OpenAI-compatible: OpenAI, OpenRouter, Grok) and "Deep Work" (Gemini) identities, with an optional Hermes agent engine. |
| **Actions** tab | Propose, approve and execute five allowlisted native actions. R1 runs immediately, R2/R3 need explicit approval, R4 is blocked. Every action is audited. |
| **Goal engine** | Sidecar goals with step states (waiting, running, needs owner, done, failed), declared reads/writes/risk per step, plain-file state that resumes after a restart, and an inbox of things that need you. |
| **Profile** | Local owner profile (base CV, target roles, writing samples) filled by a short questionnaire, stored as private plain files. |
| **Settings** | API keys in the macOS Keychain, models, sidecar port, runtime restart, replay onboarding. |
| **Advanced (Super)** | Hermes one-shot chat, computer-use (Cua) install with one-shot consent, Dayflow journal. These engines are cloned separately into `vendor/` (git-ignored; see `docs/product/SUPER-FORKS.md` and [Credits](#credits)). |

## Quick start

Requirements:

- macOS 14+ (`Package.swift`: `.macOS(.v14)`)
- Swift 5.9+ (Xcode or Command Line Tools); the tests need the Swift 6 toolchain (Xcode 16+)
- Python 3 (stdlib only, for the sidecar)

Build and run (no full Xcode required):

```bash
git clone https://github.com/harshabala/conduit.git
cd conduit
./scripts/build.sh
open dist/Conduit.app
```

Or `./scripts/run.sh`.

### First run

1. Launch Conduit: the menu bar bolt appears and the rail opens.
2. Complete onboarding (Welcome, Connect a model, Ready).
3. Paste at least one API key: **Work Fast** (OpenAI, or OpenRouter/Grok with a matching base URL) or **Deep Work** (Gemini).
4. Start chatting; the reply streams into the rail.
5. On the Work tab, create an objective, choose a work app and continue the session.
6. Quit and reopen: keys (Keychain), objectives, sessions and onboarding completion persist.

To replay onboarding: **Settings, Show onboarding again**.

### Tests

```bash
./scripts/verify.sh       # everything that can run locally; lists what it skipped
./scripts/swift_test.sh   # swift test (also works with only Command Line Tools)
python3 -m unittest discover -s Sidecar/tests   # sidecar tests only
```

`verify.sh` runs the version check, shellcheck, ruff, sidecar tests, `swift build`, Swift tests and the protocol smoke test. Swift tests use Swift Testing and `@testable import Conduit`. If your newest SDK cannot build SwiftUI macros, point `SDKROOT` at an older installed SDK. The GitHub Actions workflow in `.github/workflows/ci.yml` defines the same checks on Ubuntu (sidecar) and macOS 15 (Swift).

## Architecture

```mermaid
flowchart LR
  subgraph App["Conduit.app (Swift, SwiftUI/AppKit)"]
    Shell["Shell: menu bar + side rail"]
    Model["Core: AppModel"]
    Policy["ActionPolicy + audit log"]
    Exec["Platform: AX, tiling, executor"]
    KC[("macOS Keychain")]
    RM["RuntimeManager"]
    HTTP["SidecarHTTPClient"]
  end
  subgraph Sidecar["Sidecar (Python stdlib, 127.0.0.1)"]
    Server["server.py: auth, validation, SSE"]
    Goals["goals.py: goal engine"]
    Super["super_engines.py: Hermes / Cua / Dayflow"]
  end
  Providers["AI providers (OpenAI-compatible, Gemini)"]

  Shell --> Model
  Model --> Policy --> Exec
  Model -- "key at send time" --> KC
  RM -- "spawn with token + nonce" --> Server
  Model --> HTTP -- "Bearer token, HTTP/SSE" --> Server
  Server --> Goals
  Server --> Super
  Server -- HTTPS --> Providers
```

More detail: [`ARCHITECTURE.md`](ARCHITECTURE.md) and the wire protocol in [`docs/contracts/runtime-protocol-v1.md`](docs/contracts/runtime-protocol-v1.md). The sidecar is `Sidecar/conduit_runtime/server.py` on `127.0.0.1:8742`.

```
Sources/Conduit/          App target: App, Bridges, Core, Models, Platform, Services, Shell
Sources/ConduitCore/      Shared runtime protocol, goal DTOs, profile, tab sensor, log redaction
Sidecar/conduit_runtime/  Local Python sidecar (server, goals, providers, super engines)
Tests/ConduitTests/       Swift tests
Sidecar/tests/            Sidecar tests
scripts/                  build, run, verify, smoke tests
docs/                     ADRs, contracts, audit, product, plans and vision notes
archive/legacy-pre-m1/    Pre-M1 incomplete sources, kept for reference
```

## Tech stack

| Layer | Choice |
|-------|--------|
| App | Swift 5.9+, SwiftUI + AppKit, Swift Package Manager (no third-party packages) |
| Sidecar | Python 3 standard library only, loopback HTTP + server-sent events |
| Secrets | macOS Keychain |
| Persistence | JSON and plain files under `~/Library/Application Support/Conduit/` (atomic writes) |
| Tooling | Swift Testing, `unittest`, ruff, shellcheck, GitHub Actions |

## Status and roadmap

Version `0.1.0`, alpha. Conduit is a working shell with a safety model; it does not yet finish real goals on its own. The current plan is [`docs/plans/2026-11-13-north-star.md`](docs/plans/2026-11-13-north-star.md).

| Milestone | Status |
|-----------|--------|
| M1 Conversational shell | Done |
| M2 Objective Work Mode | Done: Work tab, plans, tiling, focus sensing |
| M3 Safe execution | Done: Actions tab, approvals, audit |
| Super forks | Done: Hermes, Dayflow and Cua adapters plus the Advanced tab (engines cloned separately) |
| Owner profile and goal workspace | Built; needs the owner to fill the questionnaire |
| Goal engine (survives restart) | Built and tested (a goal killed mid-run resumes and finishes); only demo step kinds plan real work |
| Browser tab reading | Sensor and chat grounding built and tested with a fake source; the real browser source has not been run |
| Research and listings spreadsheet | Built against a fixture provider only; no real listings provider yet |
| Job search and interview prep, end to end | Not built (CV variants exist; applying and prep packs do not) |
| M4 Durable continuity | Not shipped |

Not yet verified: a recorded on-screen run of onboarding through a streamed answer with real keys. The app is not code-signed or notarized, and the App Sandbox decision is open (see `SECURITY.md` and `docs/RELEASING.md`).

## Docs

`ARCHITECTURE.md`, `SECURITY.md`, `PRIVACY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `docs/RUNBOOK.md`, `docs/RELEASING.md`, `docs/PRODUCTION_READINESS.md`. Design: `PRODUCT.md`, `DESIGN.md`, `brand.md`. Agent conventions: `AGENTS.md`. ADRs: `docs/adr/`. Alpha gate: [`docs/product/alpha-release-checklist.md`](docs/product/alpha-release-checklist.md).

## Credits

The optional Advanced engines are separate upstream projects, cloned into `vendor/` and not included here. Each keeps its own license (see `NOTICE.md`):

- [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent)
- [JerryZLiu/Dayflow](https://github.com/JerryZLiu/Dayflow)
- [trycua/cua](https://github.com/trycua/cua)

## License

[MIT](LICENSE) © 2026 Harsha Balakrishnan
