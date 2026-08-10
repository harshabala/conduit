# Conduit

Native macOS work companion: a menu bar app with a quiet floating side-rail for
objectives, streamed chat, safe allowlisted actions, and optional advanced
engines.

The current alpha includes the M1 conversational shell, M2 objective-based Work
Mode, M3 risk-gated actions, and optional Hermes/Dayflow/Computer Use bridges.
The M4 continuity slice adds visible agent presence, opt-in local Work Journal,
and explicit sanitized Markdown snapshots. QMD indexing, silent background
capture, and unbounded autonomous computer use remain out of scope.

## Requirements

- macOS 14+
- Swift 5.9+ (Xcode or Command Line Tools)
- Python 3 (stdlib only for sidecar)

## Build & run (no full Xcode required)

```bash
cd /path/to/Conduit
./scripts/build.sh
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
6. Review the permission doctor. Accessibility is for focus/approved UI actions;
   Screen Recording is optional for local Work Journal screenshots; computer use
   still requires separate per-run approval.
7. In Work, enable local capture only for the session you want logged. Pause or
   end it at any time; secure fields and excluded apps appear as gaps.
8. Save to memory only with the explicit **Save current session** action after
   selecting a vault in Settings.
9. Quit and reopen — keys (Keychain), objectives, sessions, vault authorization,
   and onboarding completion persist.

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
| M4 Agent presence & safety | **In progress** — mark dock, Work Journal, permission doctor, and CUA lifecycle are integrated; manual TCC validation remains |
| M4 Explicit memory | **Alpha slice** — sanitized Markdown snapshots; QMD indexing remains separate |

## Alpha verification

Run the repeatable local gate in
[`docs/product/alpha-release-checklist.md`](docs/product/alpha-release-checklist.md).

## Legacy

Pre-M1 incomplete sources: `archive/legacy-pre-m1/`.
