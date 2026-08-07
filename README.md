# Conduit

Native macOS work companion: a menu bar app with a quiet floating side-rail for
objectives, streamed chat, safe allowlisted actions, and optional advanced
engines.

The current alpha includes the M1 conversational shell, M2 objective-based Work
Mode, M3 risk-gated actions, and optional Hermes/Dayflow/Computer Use bridges.
Durable Obsidian/QMD memory is planned for M4 and is not represented as shipped.

## Requirements

- macOS 14+
- Swift 5.9+ (Xcode or Command Line Tools)
- Python 3 (stdlib only for sidecar)

## Build & run (no full Xcode required)

```bash
cd /path/to/Conduit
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

Design tokens: `brand.md` · audit: `docs/product/M1-design-findings.md`.

## Runtime protocol

See [`docs/contracts/runtime-protocol-v1.md`](docs/contracts/runtime-protocol-v1.md).

Sidecar: `Sidecar/conduit_runtime/server.py` on `127.0.0.1:8742`.

## Docs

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

## Legacy

Pre-M1 incomplete sources: `archive/legacy-pre-m1/`.
