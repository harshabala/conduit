# F1 app-shell — launch → rail with tabs

**Confidence:** high  
**Happy path:** main → AppDelegate → loadPersisted → runtime.start + focus.start → MenuBar + rail.show → tabs

## Sources
`App/main.swift`, `App/AppDelegate.swift`, `Shell/MenuBarController.swift`, `Shell/RailPanelController.swift`, `Shell/RailRootView.swift`, `Platform/BrandAssets.swift`, `Shell/ConduitTheme.swift`

## Mermaid
```mermaid
flowchart TD
  A["main accessory + AppDelegate<br/>App/main.swift:3-8"] --> B["applicationDidFinishLaunching<br/>AppDelegate.swift:12"]
  B --> C["loadPersisted<br/>AppModel.swift:224"]
  B --> D["runtime.attach + startIfNeeded<br/>AppDelegate.swift:14-15"]
  B --> E["focusSensor.start 1.0<br/>AppDelegate.swift:16"]
  B --> F["MenuBarController + rail.show<br/>AppDelegate.swift:18-40"]
  F --> G["RailRootView body<br/>RailRootView.swift:13"]
  G --> H{"hasCompletedOnboarding?<br/>RailRootView.swift:15"}
  H -->|no| I["OnboardingView F2"]
  H -->|yes| J["mainRail tabs Work Chat Actions<br/>+ Settings Super<br/>RailRootView.swift:31-63"]
```

## External deps
F2 onboarding gate · F5 runtime start · F4 focus · F3–F8 tab leaves
