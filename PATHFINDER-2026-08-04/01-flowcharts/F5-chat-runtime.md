# F5 chat-runtime — token+nonce spawn → SSE chat

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["startIfNeeded mint token+nonce<br/>RuntimeManager.swift:31-43"] --> B["launchSidecar env TOKEN+NONCE<br/>RuntimeManager.swift:242-278"]
  B --> C["health + nonce match<br/>RuntimeManager.swift:281-295"]
  C --> D["ChatView sendCurrentDraft<br/>ChatView.swift:194"]
  D --> E["requireComputerUseApprovalIfNeeded<br/>ActionPipeline.swift:101"]
  E -->|ok| F["consume CU · MessageRequestDTO<br/>RuntimeManager.swift:152-194"]
  F --> G["SidecarHTTPClient.streamMessage<br/>SidecarHTTPClient.swift:155"]
  G --> H["server POST /v1/message SSE<br/>server.py:327-405"]
  H --> I["RuntimeSSEParser → finishStream<br/>RuntimeManager.swift:224"]
```

## External deps
F6 CU consent · F8 credentials · F3/F4 preamble · python3 sidecar
