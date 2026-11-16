#!/usr/bin/env bash
# Protocol smoke without live provider keys (expects missing_key error path).
# Uses an isolated port by default so it never silently tests the app's live sidecar.
# Uses CONDUIT_SIDECAR_TOKEN (mints if unset). Verifies 401 without token.
set -euo pipefail
PORT="${1:-18742}"
if ! [[ "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
  echo "FAIL: port must be an integer from 1 to 65535"
  exit 2
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN="${CONDUIT_SIDECAR_TOKEN:-smoke-token-$(uuidgen | tr '[:upper:]' '[:lower:]')}"
export CONDUIT_SIDECAR_TOKEN="$TOKEN"
export CONDUIT_ALLOW_INSECURE=0

PID_FILE="/tmp/conduit-smoke-sidecar-${PORT}.pid"
LOG_FILE="/tmp/conduit-smoke-sidecar-${PORT}.log"

cleanup() {
  if [[ -f "$PID_FILE" ]]; then
    kill "$(cat "$PID_FILE")" 2>/dev/null || true
    rm -f "$PID_FILE"
  fi
}
trap cleanup EXIT

# Kill leftover on port if we own smoke pid
if [[ -f "$PID_FILE" ]]; then
  kill "$(cat "$PID_FILE")" 2>/dev/null || true
  rm -f "$PID_FILE"
fi

python3 "$ROOT/Sidecar/conduit_runtime/server.py" --port "$PORT" >"$LOG_FILE" 2>&1 &
echo $! > "$PID_FILE"
# Wait for the port instead of guessing a delay (a loaded machine can take seconds to import).
for _ in $(seq 1 100); do
  if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:${PORT}/health"; then break; fi
  kill -0 "$(cat "$PID_FILE")" 2>/dev/null || break
  sleep 0.1
done

if ! kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
  echo "FAIL: sidecar did not start on port $PORT"
  sed -n '1,80p' "$LOG_FILE"
  exit 1
fi

AUTH=(-H "Authorization: Bearer ${TOKEN}" -H "X-Conduit-Token: ${TOKEN}")

echo "== unauthorized health (expect 401) =="
CODE=$(curl -s -o /tmp/conduit-unauth.json -w "%{http_code}" "http://127.0.0.1:${PORT}/health" || true)
echo "status=$CODE body=$(cat /tmp/conduit-unauth.json)"
if [[ "$CODE" != "401" ]]; then
  echo "FAIL: expected 401 without token, got $CODE"
  exit 1
fi

echo "== health with token =="
curl -s "${AUTH[@]}" "http://127.0.0.1:${PORT}/health" | tee /tmp/conduit-health.json
echo

echo "== message stream (no key) =="
curl -sN --max-time 5 -X POST "http://127.0.0.1:${PORT}/v1/message" \
  "${AUTH[@]}" \
  -H 'Content-Type: application/json' \
  -d '{"protocol_version":"1.0","session_id":"ses_smoke","identity_id":"work_fast","messages":[{"role":"user","content":"hi"}],"credentials":{}}' \
  | head -5 || true

echo
echo "OK: smoke finished (token auth verified)"
