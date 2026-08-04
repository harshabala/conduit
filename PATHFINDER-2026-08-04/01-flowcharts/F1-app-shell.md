# F1 app-shell — launch → rail with tabs

**Confidence:** high  
**Happy path:** process entry → AppDelegate bring-up → menu bar + rail panel → main tabs (if onboarded)

## Sources

| File | Lines |
|------|-------|
| `Sources/Conduit/App/main.swift` | 1–8 |
| `Sources/Conduit/App/AppDelegate.swift` | 1–57 |
| `Sources/Conduit/Shell/MenuBarController.swift` | 1–126 |
| `Sources/Conduit/Shell/RailPanelController.swift` | 1–113 |
| `Sources/Conduit/Shell/RailRootView.swift` | 1–294 |
| `Sources/Conduit/Shell/ConduitTheme.swift` | 1–127 |
| `Sources/Conduit/Platform/BrandAssets.swift` | 1–115 |
| `Sources/Conduit/Core/AppModel.swift` | 5–44, 120–263 |
| `Sources/Conduit/Bridges/RuntimeManager.swift` | 1–75 |
| `Sources/Conduit/Platform/FocusSensor.swift` | 1–79 |

## Findings

1. `main.swift` sets `.accessory` policy and runs `AppDelegate`.
2. Launch: `loadPersisted` → `runtime.attach` + `startIfNeeded` → `focusSensor.start(1.0)` → menu bar + rail `show()`.
3. Rail hosts `RailRootView`: onboarding gate vs `mainRail` (header + tab bar + tab content).
4. Default tab `.work`. Primary tabs: Work / Chat / Actions; secondary Settings + Super.

## Mermaid

```mermaid
flowchart TD
  A["main entry<br/>App/main.swift:3-8"] --> B["setActivationPolicy .accessory<br/>App/main.swift:4"]
  B --> C["AppDelegate + app.run<br/>App/main.swift:6-8"]
  C --> D["applicationDidFinishLaunching<br/>App/AppDelegate.swift:12"]
  D --> E["AppModel constructed<br/>App/AppDelegate.swift:7"]
  E --> F["AppModel.init sessionID<br/>Core/AppModel.swift:194-201"]
  D --> G["loadPersisted<br/>AppDelegate.swift:13 → AppModel.swift:227-263"]
  G --> H["runtime.attach<br/>AppDelegate.swift:14 → RuntimeManager.swift:18-24"]
  H --> I["runtime.startIfNeeded<br/>AppDelegate.swift:15 → RuntimeManager.swift:26-60"]
  I --> I1["spawn sidecar + health<br/>RuntimeManager.swift:45-52"]
  D --> J["focusSensor.start 1.0s<br/>AppDelegate.swift:16 → FocusSensor.swift:12-28"]
  D --> K["MenuBarController<br/>AppDelegate.swift:18 → MenuBarController.swift:16-43"]
  K --> K1["statusItem + BrandAssets.menuBarIcon<br/>MenuBarController.swift:18-42"]
  D --> M["RailPanelController<br/>AppDelegate.swift:34-39"]
  M --> N["rail.show<br/>AppDelegate.swift:40 → RailPanelController.swift:41-47"]
  N --> O["makePanel + RailRootView<br/>RailPanelController.swift:61-111"]
  O --> S["RailRootView.body<br/>RailRootView.swift:13-28"]
  S --> T{"hasCompletedOnboarding?<br/>RailRootView.swift:15"}
  T -->|no| U["OnboardingView<br/>RailRootView.swift:18"]
  T -->|yes| V["mainRail<br/>RailRootView.swift:31-63"]
  V --> W["header + BrandAssets.appMark<br/>RailRootView.swift:133-203"]
  V --> X["tabBar primaryTabs<br/>RailRootView.swift:205-234"]
  V --> Y["switch selectedTab default .work<br/>RailRootView.swift:45-61"]
  Y --> Z["WorkView visible<br/>RailRootView.swift:48-54"]
```

## External dependencies

- F5 runtime/sidecar (async start at launch)
- F4 FocusSensor (started at launch)
- F2 Onboarding (blocks tabs if incomplete)
- Persistence: ObjectiveStore, ActionStore, KeychainStore via `loadPersisted`

## Gaps

- Rail can appear while runtime still `Starting`.
- Onboarding false → tabs not shown.
