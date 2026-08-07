# Conduit Alpha Release Checklist

**Scope:** M1 conversational shell, M2 Work Mode, M3 safe execution, and the
optional Super integrations already present in the app.

**Out of scope:** Obsidian/QMD durable memory, continuous journal capture, and
unbounded autonomous computer use. Those belong to a separate M4 plan.

## Automated gate

- [x] `swift build -c release` passes on the current Command Line Tools setup.
- [x] `python3 -m unittest discover -s Sidecar/tests -p 'test_*.py' -v` passes.
- [x] `./scripts/smoke_protocol.sh` passes on isolated port `18742`.
- [ ] `swift test` passes under full Xcode. The current machine's Command Line
  Tools cannot resolve the XCTest module, so this remains an environment check.
- [x] `./scripts/build.sh` packages and launches a fresh `dist/Conduit.app`.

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

- Working branch: `pathfinder/residual-u5-u8` with local release-hardening changes.
- `swift build -c release`: pass; only Command Line Tools framework search-path
  warnings remain.
- Sidecar unit tests: 3 pass.
- Isolated protocol smoke: pass; `401` without auth, authenticated health,
  `missing_key`, and `done` all verified.
- Fresh package: launched; live port `8742` reports `ConduitRuntime/0.2.1-secure`.

Record the final commit and any manual limitation such as unavailable provider
credentials or TCC grants before calling an alpha build ready for use.
