# Project Learnings

> Managed by `/learn`. Append-only — latest entry wins on conflicts.

## Patterns

## Pitfalls

## Preferences

### always-relaunch-after-build
- **Insight:** After every Conduit build/package update, quit the old app and launch the new `dist/Conduit.app` so the user is never left on a stale binary (do not make the user quit manually).
- **Confidence:** 10/10
- **Source:** user-preference
- **Files:** scripts/build.sh, dist/Conduit.app
- **Date:** 2026-08-03


## Architecture

## Tools
