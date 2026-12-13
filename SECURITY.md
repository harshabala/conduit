# Security

## Reporting
Report vulnerabilities privately to the repository owner through GitHub private vulnerability reporting (Security tab). Do not open public issues for security problems.

## Threat model (summary)
- **Single user, single Mac.** Conduit is a desktop app for its owner. There are no accounts, no server and no multi-tenant data.
- **Local-only control plane.** The only listener is the Python sidecar on `127.0.0.1`, behind a per-launch bearer token. Other users and remote hosts are out of scope; same-user local processes are partly trusted (see Known limits).
- **Secrets stay in the Keychain.** Provider keys are never written to disk by Conduit and are redacted from logs.
- **Your own providers.** Chat content leaves the machine only to the AI provider you configured, with your key.
- **Nothing irreversible without approval.** Native actions and goal steps carry a risk tier; anything that sends, submits or changes state outside the app waits for your approval, and the highest tier is blocked.

## Details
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
- **Unsigned builds.** `scripts/build.sh` does not code-sign or notarize. Build from source, or verify any binary you are given; no signed release exists yet.
- **Sandbox not reconciled.** The entitlements declare the App Sandbox, but spawning the sidecar and Accessibility control conflict with it. Until the owner decides, treat the app as running with your user's full permissions, including Accessibility when granted.
- **Prompt injection.** Text from model replies, web pages or (in future) browser tabs can try to steer the assistant. The approval policy is the control: R2/R3 actions and goal steps run only after you approve that specific item. Read proposals before approving.
- **Optional engines.** Hermes, Cua and Dayflow are third-party code you clone into `vendor/`. They run with your permissions and are outside the scope of this repository's review.
- **Browser tab reading** is implemented behind consent and exclusion rules but the real AppleScript source has not been run or reviewed on screen.
- An internal portfolio security audit (2026-11-22) rated Conduit with 0 critical, 0 high, 1 medium and 2 low findings; the itemised medium and low findings were not published with that summary and are not yet tracked here.
