# Contributing

## Setup
- macOS 14+, Swift 5.9+ (Command Line Tools are enough to build and test; tests need the Swift 6 toolchain for Swift Testing), Python 3.9+, optionally `ruff` and `shellcheck`.

## Check before you push
```bash
./scripts/verify.sh
```
This runs version consistency, shellcheck, ruff lint and format, sidecar unit tests, `swift build`, Swift tests via `scripts/swift_test.sh` and the isolated protocol smoke test. It lists anything it had to skip.

## Conventions
- Small commits; keep behavior backward compatible with the protocol in `docs/contracts/`.
- Never log or commit secrets; no personal paths. Use `ConduitLog` (Swift) and `log()` (sidecar), which redact.
- Sidecar stays stdlib-only. New routes need auth tests in `Sidecar/tests/`.
- Bump `VERSION`, `Info.plist` and `SIDECAR_VERSION` together (`scripts/check_version.sh` enforces this) and update `CHANGELOG.md`.
- `./scripts/build.sh` quits the running app by design; set `CONDUIT_NO_LAUNCH=1` to build without that.
