# Conduit

Persistent macOS work companion (M1: conversational shell).

**Product:** objectives over chats (M2+). **This release (M1):** menu bar + rail, streamed chat via local sidecar, two identities (OpenAI-compatible + Gemini), Keychain secrets.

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

## First-run journey (M1 acceptance)

1. Launch Conduit — menu bar bolt + rail open.
2. Complete **onboarding** (Welcome → Connect a model → Ready).
3. Paste at least one API key:
   - **Work Fast** — OpenAI (or OpenRouter/Grok with matching base URL)
   - **Deep Work** — Gemini
4. Start chatting — streamed reply in the rail.
5. Quit and reopen — keys (Keychain) and onboarding completion persist.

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
| M4 Durable continuity | Later (Obsidian/QMD) |

## Legacy

Pre-M1 incomplete sources: `archive/legacy-pre-m1/`.
