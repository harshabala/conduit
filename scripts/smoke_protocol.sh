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
SERVER_PATH="$ROOT/Sidecar/conduit_runtime/server.py"
TOKEN="${CONDUIT_SIDECAR_TOKEN:-smoke-token-$(uuidgen | tr '[:upper:]' '[:lower:]')}"
export CONDUIT_SIDECAR_TOKEN="$TOKEN"
export CONDUIT_ALLOW_INSECURE=0

PID_FILE="/tmp/conduit-smoke-sidecar-${PORT}.pid"
LOG_FILE="/tmp/conduit-smoke-sidecar-${PORT}.log"
UNAUTH_RESPONSE_FILE="/tmp/conduit-smoke-sidecar-${PORT}-unauthorized.json"
HEALTH_RESPONSE_FILE="/tmp/conduit-smoke-sidecar-${PORT}-health.json"
MESSAGE_RESPONSE_FILE="/tmp/conduit-smoke-sidecar-${PORT}-message.sse"

pid_is_owned() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2>/dev/null || return 1

  local command_line
  command_line="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  [[ "$command_line" == *"$SERVER_PATH"* ]]
}

stop_pid_file() {
  if [[ -f "$PID_FILE" ]]; then
    local pid
    pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    if pid_is_owned "$pid"; then
      kill "$pid" 2>/dev/null || true
    else
      echo "==> Leaving stale or non-owned smoke PID file pid=${pid} alone"
    fi
    rm -f "$PID_FILE"
  fi
}

cleanup() {
  stop_pid_file
}
trap cleanup EXIT

# Kill leftover on port if we own smoke pid
stop_pid_file

python3 "$SERVER_PATH" --port "$PORT" >"$LOG_FILE" 2>&1 &
echo $! > "$PID_FILE"
sleep 0.6

if ! kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
  echo "FAIL: sidecar did not start on port $PORT"
  sed -n '1,80p' "$LOG_FILE"
  exit 1
fi

AUTH=(-H "Authorization: Bearer ${TOKEN}" -H "X-Conduit-Token: ${TOKEN}")

echo "== unauthorized health (expect 401) =="
CODE=$(curl -sS -o "$UNAUTH_RESPONSE_FILE" -w "%{http_code}" "http://127.0.0.1:${PORT}/health" || true)
echo "status=$CODE body=$(cat "$UNAUTH_RESPONSE_FILE" 2>/dev/null || true)"
if [[ "$CODE" != "401" ]]; then
  echo "FAIL: expected 401 without token, got $CODE"
  exit 1
fi

echo "== health with token =="
if ! HEALTH_CODE="$(curl -sS -o "$HEALTH_RESPONSE_FILE" -w "%{http_code}" "${AUTH[@]}" "http://127.0.0.1:${PORT}/health")"; then
  echo "FAIL: authenticated health request failed"
  exit 1
fi
echo "status=$HEALTH_CODE body=$(cat "$HEALTH_RESPONSE_FILE")"
if [[ "$HEALTH_CODE" != "200" ]]; then
  echo "FAIL: expected authenticated health HTTP 200, got $HEALTH_CODE"
  exit 1
fi
if ! grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"' "$HEALTH_RESPONSE_FILE"; then
  echo "FAIL: authenticated health response did not contain JSON status ok"
  exit 1
fi

echo "== message stream (no key) =="
if ! curl -sS -N --max-time 5 -X POST "http://127.0.0.1:${PORT}/v1/message" \
  "${AUTH[@]}" \
  -H 'Content-Type: application/json' \
  -d '{"protocol_version":"1.0","session_id":"ses_smoke","identity_id":"work_fast","messages":[{"role":"user","content":"hi"}],"credentials":{}}' \
  >"$MESSAGE_RESPONSE_FILE"; then
  echo "FAIL: authenticated message request failed"
  exit 1
fi
cat "$MESSAGE_RESPONSE_FILE"
if ! grep -Eq '"code"[[:space:]]*:[[:space:]]*"missing_key"' "$MESSAGE_RESPONSE_FILE"; then
  echo "FAIL: message response did not contain missing_key"
  exit 1
fi
if ! grep -Eq '"type"[[:space:]]*:[[:space:]]*"done"' "$MESSAGE_RESPONSE_FILE"; then
  echo "FAIL: message response did not contain done event"
  exit 1
fi

echo "OK: smoke finished (token auth verified)"
