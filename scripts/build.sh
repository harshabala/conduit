#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> swift build (release)"
swift build -c release

BIN="$ROOT/.build/release/Conduit"
APP="$ROOT/dist/Conduit.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources/Sidecar/conduit_runtime"

cp "$BIN" "$APP/Contents/MacOS/Conduit"
cp "$ROOT/Sources/Conduit/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Sidecar/conduit_runtime/server.py" "$APP/Contents/Resources/Sidecar/conduit_runtime/server.py"
cp "$ROOT/Sidecar/conduit_runtime/super_engines.py" "$APP/Contents/Resources/Sidecar/conduit_runtime/super_engines.py"
chmod +x "$APP/Contents/MacOS/Conduit"
chmod +x "$APP/Contents/Resources/Sidecar/conduit_runtime/server.py"

# Brand icons (app + menu bar)
ICONS_SRC="$ROOT/Sources/Conduit/Resources/Icons"
ICONS_DST="$APP/Contents/Resources/Icons"
mkdir -p "$ICONS_DST"
if [[ -d "$ICONS_SRC" ]]; then
  cp -f "$ICONS_SRC"/*.png "$ICONS_DST/" 2>/dev/null || true
  if [[ -f "$ICONS_SRC/AppIcon.icns" ]]; then
    cp -f "$ICONS_SRC/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    cp -f "$ICONS_SRC/AppIcon.icns" "$ICONS_DST/AppIcon.icns"
    echo "    bundled AppIcon.icns + menu bar assets"
  fi
fi

# Bundle CUA driver + hermes when present on the build machine so the app
# ships "pre-wired" for computer-use (no separate install step for the user).
BIN_DIR="$APP/Contents/Resources/bin"
mkdir -p "$BIN_DIR"
bundle_tool() {
  local name="$1"
  local src
  src="$(command -v "$name" 2>/dev/null || true)"
  if [[ -z "$src" && -x "$HOME/.local/bin/$name" ]]; then
    src="$HOME/.local/bin/$name"
  fi
  if [[ -n "$src" && -x "$src" ]] && ! file -b "$(realpath "$src")" | grep -q '^Mach-O'; then
    # Wrapper scripts (e.g. a venv shim) point at this machine's paths and would shadow
    # the user's own install on another Mac; only self-contained binaries are bundled.
    echo "    (skip) $name at $src is a script, not a binary — not bundled"
  elif [[ -n "$src" && -x "$src" ]]; then
    cp -f "$(realpath "$src")" "$BIN_DIR/$name"
    chmod +x "$BIN_DIR/$name"
    echo "    bundled $name from $src"
  else
    echo "    (skip) $name not on PATH — computer-use install remains available in Super"
  fi
}
bundle_tool "cua-driver"
bundle_tool "hermes"

# PkgInfo
echo -n "APPL????" > "$APP/Contents/PkgInfo"

echo "==> Built $APP"
echo "    Run: open \"$APP\""
echo "    Or:  \"$APP/Contents/MacOS/Conduit\""

# Replace orphaned Conduit sidecars as well as the app process. A killed app can
# leave its Python child listening on the default port, which would otherwise
# make the fresh app attach to a stale unauthenticated runtime.
stale_sidecar_pids=""
if [[ "${CONDUIT_NO_LAUNCH:-}" != "1" ]]; then
  stale_sidecar_pids="$(lsof -nP -iTCP:8742 -sTCP:LISTEN -t 2>/dev/null || true)"
fi
for pid in $stale_sidecar_pids; do
  command_line="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  working_directory="$(lsof -p "$pid" -a -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' || true)"
  is_current_bundle=false
  is_current_repo=false
  is_relative_repo=false
  if [[ "$command_line" == *"$APP/Contents/Resources/Sidecar/conduit_runtime/server.py"* ]]; then
    is_current_bundle=true
  fi
  if [[ "$command_line" == *"$ROOT/Sidecar/conduit_runtime/server.py"* ]]; then
    is_current_repo=true
  fi
  if [[ "$working_directory" == "$ROOT" && "$command_line" == *"Sidecar/conduit_runtime/server.py"* ]]; then
    is_relative_repo=true
  fi
  if [[ "$is_current_bundle" == true || "$is_current_repo" == true || "$is_relative_repo" == true ]]; then
    echo "==> Quitting stale Conduit sidecar pid=${pid}…"
    kill "$pid" 2>/dev/null || true
  else
    echo "==> Port 8742 is held by an unrelated process; leaving pid=$pid alone"
  fi
done

# Always replace the running app so the user is not left on a stale binary
# (CONDUIT_NO_LAUNCH=1 builds only: CI and release checks leave running apps alone).
if [[ "${CONDUIT_NO_LAUNCH:-}" != "1" ]] && pgrep -x Conduit >/dev/null 2>&1; then
  echo "==> Quitting running Conduit…"
  pkill -x Conduit 2>/dev/null || true
  sleep 0.4
fi
if [[ "${CONDUIT_NO_LAUNCH:-}" != "1" ]]; then
  echo "==> Launching new build…"
  open "$APP"
fi
