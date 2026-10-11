# F5 chat-runtime — spawn → health → POST SSE → deltas → done

**Confidence:** high (0.92)  
**Happy path:** launch sidecar → health ok → chat send → SSE stream → UI deltas

## Sources

| Layer | Path |
|-------|------|
| Launch | `App/AppDelegate.swift` |
| Orchestration | `Bridges/RuntimeManager.swift` |
| HTTP | `Bridges/RuntimeClient.swift` |
| Protocol | `ConduitCore/RuntimeProtocol.swift` |
| UI | `Shell/ChatView.swift` |
| Sidecar | `Sidecar/conduit_runtime/server.py` |
| Hermes branch | `Sidecar/conduit_runtime/super_engines.py` |

## Findings

1. Spawn once at launch: mint token, `Process` python3 server.py, poll `/health` with Bearer + `X-Conduit-Token`.
2. Send: user/assistant rows → `MessageRequestDTO` + credentials → `POST /v1/message` SSE.
3. Server branches: hermes / gemini (`deep_work`) / openai.
4. Client: `RuntimeSSEParser` → delta/completed/done → AppModel messages.
5. Hermes CU: one-shot approval gate before send (shares F6 consent).

## Mermaid

```mermaid
flowchart TD
  A4["startIfNeeded<br/>AppDelegate.swift:15 · RuntimeManager.swift:26"]
  S2["Mint authToken UUID+UUID<br/>RuntimeManager.swift:32-33"]
  S10["Process python3 server.py --port<br/>RuntimeManager.swift:256-263"]
  H1["waitUntilHealthy 15s<br/>RuntimeManager.swift:276-283"]
  H3["GET /health + applyAuth<br/>RuntimeClient.swift:43-58,101-105"]
  H7["status=.ready + 5s health loop<br/>RuntimeManager.swift:48-52"]

  A4 --> S2 --> S10 --> H1 --> H3 --> H7

  U4["ChatView → sendCurrentDraft<br/>ChatView.swift:194-205"]
  M4{"canChat?<br/>AppModel.swift:188-192"}
  M6{"Hermes CU needs approval?<br/>RuntimeManager.swift:109-115"}
  M8["appendUser + beginAssistant<br/>RuntimeManager.swift:118-125"]
  M12["MessageRequestDTO + CredentialsDTO<br/>RuntimeManager.swift:156-173"]
  C1["POST /v1/message SSE<br/>RuntimeClient.swift:60-98"]

  U4 --> M4 -->|yes| M6 -->|ok| M8 --> M12 --> C1

  R1["server do_POST auth<br/>server.py:323-325"]
  R8{"hermes?"}
  R9{"deep_work?"}
  R10["stream_openai<br/>server.py:400-401"]
  R11["stream_gemini<br/>server.py:398-399"]
  R12["hermes_chat chunked<br/>server.py:370-397"]
  R14["SSE delta → completed → done<br/>server.py:72-74"]

  C1 --> R1 --> R8
  R8 -->|yes| R12 --> R14
  R8 -->|no| R9
  R9 -->|yes| R11 --> R14
  R9 -->|no| R10 --> R14

  C8["RuntimeSSEParser<br/>RuntimeProtocol.swift:119-145"]
  Y1["handle → append delta / set content<br/>RuntimeManager.swift:211-227"]
  Y6["isStreaming=false · ready<br/>RuntimeManager.swift:184-190"]

  R14 --> C8 --> Y1 --> Y6
```

## External dependencies

- python3 sidecar, loopback HTTP
- OpenAI-compatible / Gemini APIs
- Hermes CLI via super_engines
- F8 credentials in memory; F3/F4 preamble; F6 CU approval

## Gaps

- Hermes synthetic chunking (not true upstream stream).
- No server-side abort on cancel.
- Protocol doc slightly stale vs auth/version.
