#!/usr/bin/env bash
# Runs the Swift Testing suite with full Xcode or Command Line Tools only.
# CLT ships the Testing macro plugin but SwiftPM does not find it on its own.
set -euo pipefail
cd "$(dirname "$0")/.."

args=()
if ! xcrun --find xctest >/dev/null 2>&1; then
  dev_dir="$(xcode-select -p)"
  plugins="$dev_dir/usr/lib/swift/host/plugins/testing"
  if [[ -d "$plugins" ]]; then
    args+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
  fi
fi
exec swift test ${args[@]+"${args[@]}"} "$@"
