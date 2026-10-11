# F3 work-graph — create / select objective + plan steps

**Confidence:** high (0.92)  
**Happy path:** load objectives → create/resume → seed plan → update steps → persist JSON

## Sources

| Path | Role |
|------|------|
| `Shell/WorkView.swift` | Create, list, plan UI |
| `Core/AppModel.swift` | Work APIs + `persistWorkGraph` |
| `Models/WorkDomain.swift` | Objective, plan, seed plan |
| `Services/ObjectiveStore.swift` | Application Support JSON |

## Findings

1. Create: `Objective.create` + `WorkPlan.seedPlan` (5 steps) → first step `.inProgress` → `resumeObjective` → persist.
2. Select: list → `resumeObjective` → link session → UserDefaults active id.
3. Plan ops: `updateStepStatus`, `addCustomStep`, `regeneratePlan` all bump revision + persist.
4. No network; pure local model + disk.

## Mermaid

```mermaid
flowchart TD
  A1["loadPersisted<br/>AppModel.swift:227-262"]
  A3["ObjectiveStore.loadObjectives/Sessions<br/>ObjectiveStore.swift:32-41"]
  A10["Work tab → WorkView<br/>RailRootView.swift:48-54"]
  W1{"activeObjective?<br/>WorkView.swift:23"}
  W2["empty + New objective<br/>WorkView.swift:26-36"]
  W3["active card + planCard<br/>WorkView.swift:24-25"]

  A1 --> A3 --> A10 --> W1
  W1 -->|no| W2
  W1 -->|yes| W3

  C2["Create & resume<br/>WorkView.swift:235-244"]
  C3["createObjective<br/>AppModel.swift:360-373"]
  C6["Objective.create + seedPlan<br/>WorkDomain.swift:43-59,173-182"]
  C11["resumeObjective<br/>AppModel.swift:376-387"]
  C13["persistWorkGraph<br/>AppModel.swift:265-269"]

  W2 --> C2 --> C3 --> C6 --> C11 --> C13

  S1["tap objective<br/>WorkView.swift:433-434"]
  S2["resumeObjective<br/>AppModel.swift:376-387"]
  S8["linkSessionToObjective<br/>AppModel.swift:459-470"]
  W4["All objectives list<br/>WorkView.swift:429-470"]
  W1 --> W4 --> S1 --> S2 --> S8 --> C13

  P3["plan status Menu<br/>WorkView.swift:337-355"]
  U1["updateStepStatus<br/>AppModel.swift:412-434"]
  P4["Add step<br/>WorkView.swift:316-331"]
  M1["addCustomStep<br/>AppModel.swift:449-456"]
  P5["Regenerate plan<br/>WorkView.swift:281"]
  R1["regeneratePlan<br/>AppModel.swift:437-446"]

  W3 --> P3 --> U1 --> C13
  W3 --> P4 --> M1 --> C13
  W3 --> P5 --> R1 --> C13

  X2["saveObjectives/Sessions JSON<br/>ObjectiveStore.swift:36-55"]
  C13 --> X2
```

## External dependencies

- UserDefaults active objective id
- Application Support `Conduit/objectives.json`, `sessions.json`
- F4 focus can attach related apps later (not required)

## Gaps

- Silent store I/O failures.
- Nested multi-persist on create/resume.
