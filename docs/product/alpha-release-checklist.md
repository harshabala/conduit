# Conduit Alpha Release Checklist

**Scope:** M1 conversational shell, M2 Work Mode, M3 safe execution, and the
optional Super integrations already present in the app.

**Out of scope:** Obsidian/QMD durable memory, continuous journal capture, and
unbounded autonomous computer use. Those belong to a separate M4 plan.

## Automated gate

- [x] `swift build -c release` passes on the current Command Line Tools setup.
- [x] `python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v` passes.
- [ ] `./scripts/smoke_protocol.sh` passes on isolated port `18742`. The current
  sandbox cannot bind the sidecar loopback socket: `PermissionError: [Errno 1]
  Operation not permitted`.
- [ ] `swift test` passes under full Xcode. The direct run exits 1 because the
  current Command Line Tools cannot resolve the `XCTest` module; `/Applications/Xcode.app`
  is absent.
- [ ] `./scripts/build.sh` packages and launches a fresh `dist/Conduit.app`.
  This was not rerun as part of Task 5, and no live-app evidence is recorded here.

## Manual macOS journey

- [ ] Onboarding can skip keys and later save a Keychain key.
- [ ] Work Fast and Deep Work can be configured and used for streamed chat.
- [ ] Work creates an objective, plan steps can be updated, and the objective
  survives relaunch.
- [ ] Work Mode tiles the selected app and focus sensing can be paused or
  excluded without reading secure-field content.
- [ ] An R1 action runs immediately, R2/R3 actions require approval, and R4 is
  blocked.
- [ ] Chat streaming can be stopped and the local runtime can be restarted.
- [ ] Super status failure presents a plain recovery path.
- [ ] No API key or full computer-use prompt appears in logs or audit previews.

## Release evidence

## Current evidence — 2026-08-07

- Working branch: `conduit/alpha-completion` at final commit `3bf2649`; evidence
  was collected at `1d24ca1` before this docs-only correction.
- `swift build -c release`: pass (exit 0; `Build complete!`).
- Sidecar unit tests: pass (3 tests, exit 0).
- `./scripts/smoke_protocol.sh`: blocked by the sandbox loopback restriction;
  the sidecar could not bind isolated port `18742` and exited with
  `PermissionError: [Errno 1] Operation not permitted`.
- `swift test`: blocked under the installed Command Line Tools; it exits 1
  with `unable to resolve module dependency: 'XCTest'`. Full Xcode is not
  installed at `/Applications/Xcode.app`.
- The manual macOS journey remains unchecked. No live-app, provider, or TCC
  evidence was collected in this worktree.
- M4 durable memory and continuous journal capture remain out of scope and are
  not claimed as shipped.
