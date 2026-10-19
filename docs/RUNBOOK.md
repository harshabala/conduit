# Runbook and diagnostics

## Where things are
| What | Where |
|---|---|
| Sidecar log (redacted, 1 MB cap, one rotation `.1`) | `~/Library/Application Support/Conduit/Logs/sidecar.log` |
| App log | Console.app, subsystem `ai.conduit.app` |
| App state | `~/Library/Application Support/Conduit/*.json` |
| Quarantined unreadable state | `*.json.corrupt-<unix time>` next to the original |

## Health
`GET /health` on `127.0.0.1:8742` with `Authorization: Bearer <token>` returns `status`, `protocol_version`, `sidecar_version` and `nonce`; it is cheap by design. Hermes/CUA/Dayflow status is at `GET /v1/super/status` (cached 30 s, `?refresh=1` to re-probe). The token is per launch and only the app knows it. To test the sidecar on its own, run `./scripts/smoke_protocol.sh` (isolated port 18742, own token).

## Symptoms
- **Chat says runtime unhealthy / keeps restarting.** Read `sidecar.log`. Check `python3` is on PATH. Port 8742 busy: `lsof -nP -iTCP:8742 -sTCP:LISTEN`; the app never trusts a listener whose nonce differs, so quit the other process. Sidecars started by the app exit on their own within about a second of the app dying.
- **401 from the sidecar.** Token mismatch means a stale sidecar from an old launch; quit it and relaunch (`./scripts/build.sh` does this).
- **`missing_key` in chat.** Add a key in Settings; keys live in the Keychain.
- **Hermes errors.** Super tab shows install status; run `hermes version` in a terminal.
- **State file reset after a crash.** Look for `*.corrupt-*` files in the support folder and restore by renaming.

## Crash handling
Sidecar failures are detected by the health loop and restarted; stream errors surface in the rail. There is no crash reporter by design (see `PRIVACY.md`); attach `sidecar.log` and the Console.app entries when reporting a bug.
