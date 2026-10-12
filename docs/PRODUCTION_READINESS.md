# Production readiness

Audit date: 2026-10-12. Rubric: ten dimensions, scored 0-10. A 10 requires that
every item in the dimension is complete and has been verified, not just written.

## Baseline (before this work, on `main` at c85b851)

| # | Dimension | Score | Evidence |
|---|-----------|-------|----------|
| 1 | Build and run from a clean clone | 6 | `swift build` passes; `scripts/build.sh` packages. No single verify entry point, no toolchain requirements stated beyond README, build script always quits the running app. |
| 2 | Tests | 3 | 3 Python unit tests; 5 XCTest cases that cannot run without Xcode. Nothing covers sidecar auth, validation or routing. |
| 3 | Static quality | 2 | No lint/format config. `ruff` reports 2 unused imports. `shellcheck` and `swift build` warnings not gated. |
| 4 | Security | 6 | Per-launch bearer token + spawn nonce, loopback bind, Keychain for keys, action risk tiers. Gaps: non-constant-time token compare, unbounded request body, unguarded `Content-Length` parse, Gemini key in URL query, unvalidated Hermes parameters, no SECURITY.md. |
| 5 | Reliability | 5 | Health loop restarts the sidecar; stream errors surface in UI. App-state JSON load silently discards corrupt files; sidecar stderr is sent to `/dev/null`. |
| 6 | Config, packaging, release | 4 | `build.sh` exists. No `.env.example`, no CHANGELOG, no release doc, app version 1.0 vs sidecar 0.2.1 with no single source. |
| 7 | CI | 0 | No `.github/workflows`. |
| 8 | Docs | 5 | README, AGENTS.md, ADRs and protocol contract exist. No ARCHITECTURE, CONTRIBUTING, SECURITY or PRIVACY doc; README has a placeholder path. |
| 9 | UX, accessibility, performance | 5 | About 60 accessibility annotations in SwiftUI sources. Never verified with VoiceOver, contrast or a perf budget in this audit. |
| 10 | Operability | 4 | Authenticated `/health` with nonce and version. No persisted sidecar log, no diagnostics doc, no runbook. |

Other state at baseline: PR #3 (hygiene refactors) open and conflicting with
`main`; Finder-style duplicate files (`* 2.*`) untracked in the main clone;
no `.superpowers/` state tracked (already git-ignored).
