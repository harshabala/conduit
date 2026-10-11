# F4 focus-workmode — AX poll + Work Mode + hint

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["focusSensor.start<br/>AppDelegate.swift:16"] --> B["tick 1s + AX snapshot<br/>FocusSensor.swift:53-119"]
  B --> C["onReceive → lastFocusContext<br/>RailRootView.swift:23-28"]
  C --> D["recordFocusEvent WorkGraphService<br/>WorkGraphService.swift:146"]
  E["Work Mode hint chip<br/>WorkView.swift:169"] --> F["enter WorkModeController<br/>WorkModeController.swift:15"]
  F --> G["tile panel + open app + AX resize"]
  H["exit restore frames<br/>WorkModeController.swift:88"]
```

## External deps
Accessibility · F5 workContextPreamble consumer · F3 session for timeline
