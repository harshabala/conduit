# M1 Status — Conversational shell

**Date:** 2026-08-03  
**Spec:** Conduit Product Specification v1.0 § Milestone M1 + Epics E0 / partial E1

> Historical M1 snapshot. The current release boundary includes the delivered
> M2 and M3 surfaces; see `alpha-release-checklist.md` for the active gate.

## Delivered

| Exit criterion | Status |
|----------------|--------|
| Clean/reproducible build without missing sources | **Yes** — SPM + `scripts/build.sh` |
| App launches | **Yes** — `open dist/Conduit.app` |
| Menu bar item | **Yes** |
| Rail UI | **Yes** — floating panel chat + settings |
| Streamed conversation via sidecar | **Yes** — protocol v1 SSE |
| Two identities | **Yes** — Work Fast (OpenAI-compatible), Deep Work (Gemini) |
| Secrets in Keychain | **Yes** — `ai.conduit.app` |
| Sidecar restart / health attach | **Yes** — health loop + attach to existing port |
| Runtime protocol documented | **Yes** — `docs/contracts/runtime-protocol-v1.md` |
| ADRs | **Yes** — ADR-001…005 |
| Repo audit | **Yes** — `docs/audit/repository-audit.md` |

## Not in M1 (by design)

- Objectives UI / Work Mode tiling (M2)
- Accessibility / computer use (M3)
- Obsidian / QMD (M4)
- XCTest suite on CLT-only machines (needs full Xcode for XCTest framework)

## How to run

```bash
cd ~/Documents/Projects/Conduit
./scripts/build.sh
open dist/Conduit.app
# Settings → paste API key → Save → Chat
```

## Known limitations

1. Full **Xcode.app** not installed — cannot use `xcodebuild` / XCTest.
2. Sidecar is **stdlib Python**, not Hermes — Hermes remains a later adapter behind the same protocol.
3. Absolute path fallback for sidecar discovery includes developer machine path (dev convenience).
4. Menu bar uses SF Symbol; no custom branded asset yet.

## M1 acceptance journey

1. Launch → menu bar + rail  
2. Configure identity in Settings → Save  
3. Chat → streamed tokens  
4. Quit/reopen → keys + identity retained  
