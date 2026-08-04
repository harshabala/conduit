# F6 actions-pipeline — propose/approve/execute + CU bind

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["proposeAction → ActionPipeline<br/>AppModel façade"] --> B["ConduitAction.propose + ActionPolicy<br/>ActionDomain.swift"]
  B --> C{"status"}
  C -->|approved R1| D["executeAction re-entry guard<br/>ActionPipeline.swift:244"]
  C -->|awaiting R2/R3| E["approveAction"]
  E --> F{"computerUseConsent?"}
  F -->|yes| G["bind one-shot + originTab · no executor"]
  F -->|no| D
  D --> H["ActionExecutor.run<br/>ActionExecutor.swift:32"]
  H --> I["persist ActionStore + evidence"]
  J["require/consume CU from Chat/Super"] --> G
```

## External deps
F5/F7 CU preflight · F3 evidence attach · AppKit/AX
