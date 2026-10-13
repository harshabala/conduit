#!/usr/bin/env bash
# One entry point for local and CI verification.
# Runs every check whose tool is installed and reports skipped ones explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."

step() { printf '\n==> %s\n' "$1"; }
skipped=()

step "version consistency"
./scripts/check_version.sh

step "shellcheck"
if command -v shellcheck >/dev/null; then shellcheck scripts/*.sh; else skipped+=("shellcheck"); fi

step "ruff lint + format"
if command -v ruff >/dev/null; then
  ruff check .
  ruff format --check .
else skipped+=("ruff"); fi

step "sidecar unit tests"
(cd Sidecar && python3 -m unittest discover -s tests -p 'test_*.py')

step "swift build"
swift build

step "swift test"
if xcrun --find xctest >/dev/null 2>&1; then swift test; else skipped+=("swift test (needs Xcode/XCTest)"); fi

step "protocol smoke (isolated port)"
./scripts/smoke_protocol.sh >/dev/null

if ((${#skipped[@]})); then
  printf '\nSKIPPED: %s\n' "${skipped[*]}"
fi
echo "verify: done"
