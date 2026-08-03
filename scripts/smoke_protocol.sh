#!/usr/bin/env bash
# Protocol smoke without live provider keys (expects missing_key error path).
# Uses CONDUIT_SIDECAR_TOKEN (mints if unset). Verifies 401 without token.
set -euo pipefail
PORT="${1:-8742}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN="${CONDUIT_SIDECAR_TOKEN:-smoke-token-$(uuidgen | tr '[:upper:]' '[:lower:]')}"
export CONDUIT_SIDECAR_TOKEN="$TOKEN"
export CONDUIT_ALLOW_INSECURE=0

# Kill leftover on port if we own smoke pid
if [[ -f /tmp/conduit-smoke-sidecar.pid ]]; then
  kill "$(cat /tmp/conduit-smoke-sidecar.pid)" 2>/dev/null || true
  rm -f /tmp/conduit-smoke-sidecar.pid
fi

python3 "$ROOT/Sidecar/conduit_runtime/server.py" --port "$PORT" >/tmp/conduit-smoke-sidecar.log 2>&1 &
echo $! > /tmp/conduit-smoke-sidecar.pid
sleep 0.6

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

# Cleanup
if [[ -f /tmp/conduit-smoke-sidecar.pid ]]; then
  kill "$(cat /tmp/conduit-smoke-sidecar.pid)" 2>/dev/null || true
  rm -f /tmp/conduit-smoke-sidecar.pid
fi
