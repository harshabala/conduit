# Conduit Super — Hermes · Dayflow · CUA

## GitHub forks (harshabala)

| Upstream | Your fork |
|----------|-----------|
| [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) | https://github.com/harshabala/hermes-agent |
| [JerryZLiu/Dayflow](https://github.com/JerryZLiu/Dayflow) | https://github.com/harshabala/Dayflow |
| [trycua/cua](https://github.com/trycua/cua) | https://github.com/harshabala/cua |

## Local vendor trees

```
vendor/hermes-agent   # agent harness
vendor/Dayflow        # work journal (Swift)
vendor/cua            # computer-use driver stack
```

Cloned shallow + remotes aimed at your forks (`origin` = harshabala, `upstream` = original where set).

## Runtime wiring

| Engine | How Conduit uses it |
|--------|---------------------|
| **Hermes** | Sidecar `identity_id=hermes` / `engine=hermes` → `hermes chat -Q -q …` (+ optional `computer_use` toolset). UI: **Super** tab + Chat identity. |
| **CUA** | Via Hermes `computer-use install/status`. Super tab install button. Actions + Hermes agent runs. |
| **Dayflow** | Read-only bridge to `~/Library/Application Support/Dayflow/chunks.sqlite` timeline_cards. Super tab journal list. Open vendor Xcode for full Dayflow app. |

Sidecar modules: `Sidecar/conduit_runtime/server.py` + `super_engines.py` (v0.2.0-super).

## UI

New rail tab: **Super** — engine status, Hermes runs, CUA install, Dayflow timeline, fork links.

Settings: “Prefer Hermes harness”, “Hermes computer-use toolset (CUA)”.

## Honest scope

- **Not** a full monorepo rewrite of Hermes/Dayflow/CUA into one binary.
- **Yes** vendored forks, live bridges, and product UI that operates them as one Conduit Super surface.
- Dayflow capture still runs best as the Dayflow app; Conduit **reads** its journal and links you to the fork.
- CUA requires `hermes computer-use install` + macOS Accessibility/Screen Recording once.

## Refresh vendors

```bash
cd vendor/hermes-agent && git pull origin main
cd ../Dayflow && git pull origin main
cd ../cua && git pull origin main
```
