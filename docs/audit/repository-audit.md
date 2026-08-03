# Repository Audit — Conduit M1

**Date:** 2026-08-03  
**Decision:** Create clean M1 target (do not repair broken legacy pbxproj)

## Findings

| Item | Status |
|------|--------|
| Full Xcode.app | **Missing** — only Command Line Tools |
| `xcodebuild` | Fails without Xcode |
| `swiftc` / AppKit | **Works** via CLT |
| `xcodegen` | Installed (`/opt/homebrew/bin/xcodegen`) |
| Legacy `Conduit/` sources | Incomplete; ~30 pbxproj refs missing on disk |
| Missing UI | `ContentView`, `FloatingPanel`, `MenuBarController`, many Views/Tools |
| Dependencies (old) | GRDB, HotKey, MarkdownUI, Highlightr, Sparkle — overkill for M1 |
| App sandbox | Was on; M1 enables **network.client** for providers |

## Recommendation

1. Archive legacy tree under `archive/legacy-pre-m1/`.
2. Ship M1 as **SPM executable + app-bundle script** so build works without full Xcode.
3. Keep optional `project.yml` for Xcode users later.
4. Agent runtime = **local Python sidecar** behind Conduit-owned HTTP protocol (not Hermes internals).

## Build blockers resolved by M1 layout

- Missing source files → new shell sources under `Sources/Conduit/`
- Xcode requirement → `scripts/build.sh` uses `swift build`
- Broken references → new Package.swift, no legacy pbxproj

## Next audit after M1

Re-evaluate Hermes shallow integration vs custom sidecar once chat loop is proven.
