# Changelog

Format follows Keep a Changelog. Versions come from `VERSION`.

## [Unreleased]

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
