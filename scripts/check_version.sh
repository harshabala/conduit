#!/usr/bin/env bash
# Fails when VERSION, Info.plist and the sidecar disagree (single source: VERSION).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
want="$(tr -d '[:space:]' < "$ROOT/VERSION")"
plist="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Sources/Conduit/Resources/Info.plist" 2>/dev/null \
  || sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$ROOT/Sources/Conduit/Resources/Info.plist")"
sidecar="$(sed -n 's/^SIDECAR_VERSION = "\(.*\)"$/\1/p' "$ROOT/Sidecar/conduit_runtime/server.py")"
status=0
[[ "$plist" == "$want" ]] || { echo "Info.plist version '$plist' != VERSION '$want'"; status=1; }
[[ "$sidecar" == "$want" ]] || { echo "sidecar version '$sidecar' != VERSION '$want'"; status=1; }
[[ $status -eq 0 ]] && echo "OK: version $want consistent"
exit $status
