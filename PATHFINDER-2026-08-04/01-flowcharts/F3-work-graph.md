# F3 work-graph — WorkGraphService create/resume + plan

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["load → workGraph.load<br/>WorkGraphService.swift:10"] --> B["WorkView<br/>RailRootView.swift:50-56"]
  B --> C["createObjective<br/>WorkGraphService.swift:27-37"]
  C --> D["Objective.create + seedPlan + markFirstInProgress<br/>WorkDomain.swift"]
  D --> E["resumeObjective persist:false then persist once"]
  B --> F["resumeObjective<br/>WorkGraphService.swift:40-53"]
  F --> G["linkSessionToObjective"]
  B --> H["updateStepStatus / addCustomStep / regeneratePlan"]
  E --> I["persist → ObjectiveStore → AppSupportJSON"]
  G --> I
  H --> I
```

## External deps
UserDefaults active id · Application Support JSON · optional F4/F6
