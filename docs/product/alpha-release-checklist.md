# Conduit Alpha Release Checklist

**Scope:** M1 conversational shell, M2 Work Mode, M3 safe execution, and the
optional Super integrations already present in the app.

**M4 additions in this branch:** explicit local memory snapshots, opt-in Work
Journal capture, visible agent presence, and bounded computer-use lifecycle
observability. QMD indexing, silent background capture, and unbounded
autonomous computer use remain out of scope.

## Automated gate

- [x] `swift build -c release` passes on the current Command Line Tools setup.
- [x] `python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v` passes.
- [x] `./scripts/smoke_protocol.sh` passes on isolated port `18742`. Controller
  verification outside the worker sandbox passed: unauthorized health returned
  `401`; authenticated health returned `200` with status `ok`; and the message
  stream contained `missing_key` and `done`. The worker sandbox itself could
  not bind loopback: `PermissionError: [Errno 1] Operation not permitted`.
- [ ] `swift test` passes under full Xcode. The direct run exits 1 because the
  current Command Line Tools cannot resolve the `XCTest` module; `/Applications/Xcode.app`
  is absent.
- [x] `./scripts/build.sh` packaged and launched the isolated worktree app;
  live port `8742` reported `ConduitRuntime/0.2.1-secure`, and unauthenticated
  health returned `401`.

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
- [ ] Presence dock shows all five mark states and reduced-motion behavior.
- [ ] Work Journal is off by default, pauses, ends, and records privacy gaps.
- [ ] Memory saves only after an explicit action and relaunch reuses vault authorization.
- [ ] Computer-use approval is target-bound; Stop, target change, secure field,
      and excluded-app paths leave redacted audit events.
- [ ] Permission doctor distinguishes Accessibility, Screen Recording, and
      computer-use approval.

## Release evidence

## Current evidence — 2026-08-10

- Working branch: `conduit/alpha-completion`; controller verification evidence
  was collected on the reviewed worktree during Task 5.
- `swift build -c release`: pass (exit 0; `Build complete!`).
- Sidecar unit tests: pass (5 tests, exit 0).
- `./scripts/smoke_protocol.sh`: controller verification outside the worker
  sandbox passed on isolated port `18742`: unauthorized health returned `401`,
  authenticated health returned `200` with status `ok`, and the message stream
  contained `missing_key` and `done`. The worker sandbox itself could not bind
  loopback: `PermissionError: [Errno 1] Operation not permitted`.
- `./scripts/build.sh`: controller verification packaged and launched the
  isolated worktree app; live port `8742` reported
  `ConduitRuntime/0.2.1-secure`, and unauthenticated health returned `401`.
- `swift test`: blocked under the installed Command Line Tools; it exits 1
  with `unable to resolve module dependency: 'XCTest'`. Full Xcode is not
  installed at `/Applications/Xcode.app`.
- Native M4 integration compiles with `swift build -c release`; interactive
  TCC/UI validation remains unchecked.
- `swift test` remains blocked under the installed Command Line Tools; full
  Xcode is required for XCTest.
