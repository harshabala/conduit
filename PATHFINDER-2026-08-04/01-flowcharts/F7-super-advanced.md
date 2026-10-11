# F7 super-advanced — SuperView + SidecarHTTPClient Super REST

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["SuperView.task refresh<br/>SuperView.swift:144"] --> B["syncClient skip empty token<br/>SuperView.swift:20-28"]
  B --> C["superStatus health nest or /v1/super/status<br/>SidecarHTTPClient.swift:198"]
  C --> D["pills hermes/cua/dayflow"]
  D --> E["dayflowTimeline RO"]
  F["Run agent once"] --> G["CU require origin .superApp<br/>ActionPipeline"]
  G -->|ok| H["hermesChat POST /v1/super/hermes/chat"]
  I["Install CUA"] --> J["POST /v1/super/cua/install"]
```

## External deps
F5 shared client · F6 CU · F8 HermesEngineControls · hermes/cua/dayflow bins
