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

## After (this branch)

| # | Dimension | Before | After | What changed / what limits it |
|---|-----------|--------|-------|-------------------------------|
| 1 | Build and run | 6 | 8 | `scripts/verify.sh` single entry point; `CONDUIT_NO_LAUNCH=1` builds without quitting the app; README path fixed. Not 10: `swift test` and Xcode build never run here. |
| 2 | Tests | 3 | 6 | Sidecar tests 3 -> 25 (auth, 401s, body cap, JSON/Content-Length validation, Hermes params, loopback, redaction, Gemini key placement); Swift LogRedactor tests added but unrun (no Xcode). Action policy and stores in the app target remain untested. |
| 3 | Static quality | 2 | 8 | `ruff.toml` (lint + format) clean, shellcheck clean, `swift build` clean. No Swift linter available here. |
| 4 | Security and privacy | 6 | 9 | Constant-time token compare, 4 MiB body cap, validated Content-Length and Hermes parameters, loopback-only host guard, Gemini key out of the URL, SECURITY.md, PRIVACY.md. Not 10: sandbox/entitlements question and hardened-runtime signing are unresolved (owner). |
| 5 | Reliability | 5 | 8 | Persisted size-capped redacted sidecar log; corrupt state is quarantined rather than overwritten. Log rotation and quarantine are Swift code verified by build only. |
| 6 | Config, packaging, release | 4 | 8 | `.env.example`, CHANGELOG, `VERSION` + `check_version.sh`, RELEASING checklist. Not 10: no signing/notarization performed, no LICENSE (owner), no lockfile needed (no dependencies). |
| 7 | CI | 0 | 7 | `.github/workflows/ci.yml` (ruff, format, sidecar tests, shellcheck, version; macOS build, test, package, smoke). Not executed on GitHub (Actions failing account-wide); the same commands were run locally except `swift test`. |
| 8 | Docs | 5 | 9 | ARCHITECTURE, CONTRIBUTING, SECURITY, PRIVACY, RUNBOOK, RELEASING, README/AGENTS updates. |
| 9 | UX, accessibility, performance | 5 | 5 | Not changed or verified (needs a running app, VoiceOver and Xcode). |
| 10 | Operability | 4 | 8 | Persisted sidecar log, authenticated health with nonce and version, RUNBOOK. Sidecar logs are plain text, not structured JSON. |

## Verified locally
`swift build` (pass), sidecar unit tests (25 pass), `ruff check` and `ruff format --check` (clean), `shellcheck scripts/*.sh` (clean), `scripts/check_version.sh`, `scripts/smoke_protocol.sh` (pass, 401 without token), workflow YAML parses.
Not verifiable here: `swift test`, any Xcode build, GitHub Actions run, `actionlint` (not installed), UI behavior.

## Other branches and PRs
PR #3 was superseded: its non-overlapping improvements were re-applied here. Unmerged work that must not be deleted: `codex/fix-all-review-issues`, `conduit/alpha-completion`, `ci/conduit-verify-2026-10-06`, `snapshot/conduit-fix-all-review-issues-20261013`. No `.superpowers/` state is tracked (it is git-ignored; `docs/superpowers/specs/` is a design document and was kept).

## Blocked on owner
- Full Xcode: run `swift test` and an Xcode build; VoiceOver/contrast pass for dimension 9.
- Developer ID certificate, notarization credentials, and the sandbox/entitlements decision (`docs/RELEASING.md`).
- LICENSE choice.
- Decision on bundling Python and `hermes`/`cua-driver`.
- GitHub Actions billing so CI can run.
- Triage of the four unmerged branches listed above.
