# Security

## Reporting
Report vulnerabilities privately to the repository owner through GitHub private vulnerability reporting (Security tab). Do not open public issues for security problems.

## Model
- **Sidecar authentication.** Each app launch mints a random bearer token and a spawn nonce and passes them in the sidecar's environment. Every route, including `/health`, requires the token (constant-time compare). With no token configured the sidecar denies everything. `CONDUIT_ALLOW_INSECURE=1` exists for local development only and is never set by the app.
- **Loopback only.** The sidecar refuses to start on a non-loopback `--host` and binds `127.0.0.1` by default. The app attaches only to a sidecar whose `/health` echoes its own nonce.
- **Input limits.** Bodies over 4 MiB are rejected; `Content-Length` and JSON shape are validated; Hermes `model`, `toolsets` and `timeout` are validated before reaching the CLI (no argument injection).
- **Secrets.** Provider keys are stored in the macOS Keychain, sent to the sidecar per request over loopback, and never logged: both `ConduitLog` and the sidecar redact `sk-`, `AIza`, bearer tokens and `api_key=` assignments. Gemini keys travel in a header, not the URL. No `.env` files are used.
- **Tool and action confirmation.** R1 actions run immediately, R2/R3 require explicit approval, R4 is blocked. Computer-use requires a consent action that is never auto-executed. Typing into secure fields and `file:`/`javascript:` URLs are refused.
- **Sandbox.** The shipped entitlements file declares the App Sandbox, but the build script does not sign the app. Spawning Python and using Accessibility conflict with a strict sandbox; reconciling this is an owner decision before distribution (see `docs/RELEASING.md`).

## Known limits
- Same-user local processes that can read the sidecar's environment can read the token. This is inherent to the design and acceptable for a single-user desktop app.
- Provider requests leave the machine by design (see `PRIVACY.md`).
- Python dependencies: none (stdlib only), so there is nothing to audit; Swift dependencies: none.
