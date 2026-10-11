# F4 focus-workmode — AX poll + Work Mode tiling

**Confidence:** high (0.92)  
**Happy path:** 1s AX focus poll → AppModel timeline; Work Mode enter → tile rail + work app

## Sources

| Path | Role |
|------|------|
| `App/AppDelegate.swift` | Own/start/stop sensor; exit work mode |
| `Platform/FocusSensor.swift` | Poll + AX snapshot |
| `Platform/WorkModeController.swift` | Tile panel + work window |
| `Shell/RailRootView.swift` | Bridge `$context` → model; WORK MODE badge |
| `Shell/WorkView.swift` | Focus UI + Work Mode chips |
| `Core/AppModel.swift` | `recordFocusEvent`, `workContextPreamble` |
| `Models/WorkDomain.swift` | `FocusedAppContext`, `WorkAppTarget.catalog` |

## Findings

1. Focus: timer + app-activate → `tick` → AX title/secure-field → publish → optional timeline.
2. Work Mode: pick catalog app → save frames → open app → AX resize → `isActive`.
3. Secure fields blank title; no value read.
4. Chat preamble is downstream consumer (F5).

## Mermaid

```mermaid
flowchart TD
  A16["focusSensor.start 1.0<br/>AppDelegate.swift:16"]
  FS12["FocusSensor.start<br/>FocusSensor.swift:12"]
  FS15["tick immediate + Timer 1s<br/>FocusSensor.swift:15-21"]
  FS53["tick<br/>FocusSensor.swift:53"]
  FS54["AXIsProcessTrusted<br/>FocusSensor.swift:54"]
  FS95["axSnapshot title + secure role<br/>FocusSensor.swift:95-119"]
  FS73["publish FocusedAppContext<br/>FocusSensor.swift:72-81"]
  RRV23["onReceive $context<br/>RailRootView.swift:23-28"]
  AM473["recordFocusEvent if !paused<br/>AppModel.swift:473-499"]

  A16 --> FS12 --> FS15 --> FS53 --> FS54 --> FS95 --> FS73 --> RRV23 --> AM473

  WV206["workAppChip enter<br/>WorkView.swift:206-207"]
  WM15["WorkModeController.enter<br/>WorkModeController.swift:15"]
  WM22["compute rail/work frames<br/>WorkModeController.swift:22-38"]
  WM40["tile Conduit panel<br/>WorkModeController.swift:40-46"]
  WM59["openApplication<br/>WorkModeController.swift:59"]
  WM128["setFrontWindowFrame AX<br/>WorkModeController.swift:128-152"]
  WM78["isActive=true<br/>WorkModeController.swift:78-79"]
  RRV178["WORK MODE badge<br/>RailRootView.swift:178-186"]

  WV206 --> WM15 --> WM22 --> WM40 --> WM59 --> WM128 --> WM78 --> RRV178

  WV190["Exit Work Mode<br/>WorkView.swift:189-192"]
  WM88["exit restore frames<br/>WorkModeController.swift:88-100"]
  WV190 --> WM88
```

## External dependencies

- Accessibility permission
- AppKit NSWorkspace / NSPanel
- F5 consumes `workContextPreamble` on send

## Gaps

- Missing app still sets `isActive`.
- Timeline requires existing session row.
