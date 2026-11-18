# Changelog

Format follows Keep a Changelog. Versions come from `VERSION`.

## [Unreleased]

### Added (north star, 2026-11-18)
- A question about open tabs is answered from the last consented snapshot only, with each line citing that tab's URL. A reply that cites a tab that was not read is replaced by a refusal. No model and no browser are called for that question.

### Added (north star, 2026-11-16)
- Work tab button "Find PM roles (demo data)": plans and runs a goal in the background (questions, listings, spreadsheet, CV variants, review inbox item) on the fake provider.
- Goal step kinds `research.listings`, `research.recheck` (always approval tier), `artefact.spreadsheet` (.xlsx/.csv), `cv.variants` (deterministic, refuses lines not in the base CV), plus a `ListingProvider` interface with a fake adapter only. See `docs/provider-notes.md`.
- Browser tab sensor (Brave, Safari), off by default: per-browser consent as an R3 approval, R1 audit rows with counts only, excluded sites, private windows skipped where the browser reports them, page text a separate opt-in. See `docs/browser-tab-reading.md`.
- Risk gate parity test: sidecar and Swift `ActionPolicy` are checked against `docs/contracts/risk-gate.json`.
- Owner profile: a short questionnaire in Settings stores target roles, locations, salary floor, constraints, base CV text and writing samples as plain private files under `Application Support/Conduit/Profile/`; unreadable files are set aside, never overwritten.
- Goal engine in the sidecar (`goals.py`, `--state-dir`): plans of steps with declared reads, writes and risk tier, run in the background, resumable after quit or kill, one inbox of items needing the owner. Approval-tier steps (R2/R3) run only after the app approves them through the existing approval policy and audit log (new `goalStep` action kind); R4 never runs. New routes `/v1/goals*` use the per-launch token.
- Per-goal workspace folders `Goals/<goal id>/files/` with goal-id and path-escape checks (`GoalWorkspace`).

### Fixed (path to 10, 2026-10-19)
- `/health` no longer spawns `hermes` subprocesses on every 5 s poll (a slow `hermes` made the app restart a healthy sidecar); engine status is cached for 30 s, with `?refresh=1` behind the Advanced tab's Refresh button.
- The sidecar exits when the app crashes or is killed (`--exit-with-parent`), so no orphan keeps port 8742.
- Open URL (R2) accepts only http(s); `mailto:` now always goes through Prepare email (R3).
- Apps excluded from focus sensing are no longer written into the persisted session timeline.
- `build.sh` bundles only self-contained `cua-driver`/`hermes` binaries, not wrapper scripts that point at the build machine's home.

### Tests
- Swift tests moved to Swift Testing and run with Command Line Tools (`scripts/swift_test.sh`); 39 tests now cover the action policy, computer-use consent binding, work graph and persistence via `@testable import Conduit`.
- Sidecar tests 25 → 33 (engine-probe cache, parent watch).

### Security
- Sidecar compares bearer tokens in constant time.
- Sidecar caps request bodies at 4 MiB and rejects malformed `Content-Length` and non-object JSON.
- Hermes chat parameters (model, toolsets, timeout) are validated before reaching the CLI.
- Sidecar refuses to start on a non-loopback `--host`.
- Gemini API key is sent in the `x-goog-api-key` header instead of the URL.

### Reliability and operability
- Sidecar stderr (already secret-redacted) is written to `~/Library/Application Support/Conduit/Logs/sidecar.log`, size-capped with one rotation.
- Unreadable app-state JSON is kept as `<name>.corrupt-<time>` instead of being overwritten.

### Build and tooling
- `scripts/verify.sh`, `scripts/check_version.sh`, `VERSION`, `ruff.toml`, GitHub Actions CI workflow.
- `CONDUIT_NO_LAUNCH=1 scripts/build.sh` no longer quits the running app or stale sidecars.
- Sidecar version aligned with app version (0.1.0).
- Hygiene refactors from PR #3 that did not overlap `main` (keychain query, Hermes/OpenAI onboarding leave-path, log-redaction regexes compiled once).

### Docs
- Added ARCHITECTURE, CONTRIBUTING, SECURITY, PRIVACY, RUNBOOK, RELEASING and PRODUCTION_READINESS.

## [0.1.0] - unreleased
- Alpha: menu bar rail, Work graph, chat via local sidecar, action risk tiers (R1-R4), optional Hermes/CUA/Dayflow.
