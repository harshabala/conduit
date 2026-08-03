#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
"$ROOT/scripts/build.sh"
# Kill stale sidecar on default port if we own it
if lsof -iTCP:8742 -sTCP:LISTEN -n -P 2>/dev/null | grep -q python; then
  echo "Note: port 8742 already in use — app will attach if healthy"
fi
open "$ROOT/dist/Conduit.app"
