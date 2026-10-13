# Conduit agent notes

## Agent prefs
- After every build/package of Conduit, always quit the running app and launch the new `dist/Conduit.app`. Do not leave the user on a stale build.
- Run `./scripts/verify.sh` before pushing; use `CONDUIT_NO_LAUNCH=1` to build without quitting the running app.
- Prefer relative/repo paths; never hard-code machine home paths in app code.

## Design Context
- Register: **product** (see `PRODUCT.md`)
- Visual system: `DESIGN.md` + `brand.md` + `Sources/Conduit/Shell/ConduitTheme.swift`
- Sidecar tokens: `.impeccable/design.json`
- North star: **The Quiet Side-rail**
