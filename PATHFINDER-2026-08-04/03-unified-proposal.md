# Unified Architecture Proposal — Conduit (post-unify residual)

**Date:** 2026-08-04  
**HEAD:** `6ca695f`  
**Basis:** `02-duplication-report.md` residual only  
**Principle:** Prefer deletion and one helper over new abstraction layers

---

## Target shape (current + residual)

```
Shell (MenuBar · Rail · Tabs)
        │
        ▼
AppModel (thin observation façade)
   ├── WorkGraphService ── ObjectiveStore ── AppSupportJSON
   ├── ActionPipeline ── ActionStore / ActionExecutor
   ├── CredentialsStore ── Keychain + UserDefaults
   └── messages / draft / tab state
        │
RuntimeManager (token + nonce mint · spawn · health)
        │
SidecarHTTPClient (SSE + Super REST · one applyAuth · one error type)
        │
python sidecar (stream helpers shared · one super_status · redaction parity)
```

---

## Unified systems (residual)

### U1 · `HermesDispatch` + shared transcript write

**Entry:** `AppModel.appendAgentResult(prompt:result:)` + keep Chat SSE path

| Old | Becomes |
|-----|---------|
| Super `messages.append` raw | `appendAgentResult` (optional user turn) |
| Chat SSE hermes | Unchanged stream UX |
| Super REST hermes | Unchanged batch UX |
| Optional | Super inject `workContextPreamble` like Chat |

**Loss:** None if both transports stay.

### U2 · `stream_upstream_sse` on sidecar

**Entry:** `server.py` helper used by `stream_openai` / `stream_gemini`

Provider adapters only for URL/body/delta parse. Hermes fake-stream can call shared `emit_text_as_deltas`.

### U3 · Secret pattern parity

**Entry:** Documented single list; Python `SECRET_PATTERNS` gains `api[_-]?key=` style; rename CU helper to `truncatedCUPreview`.

### U4 · Single super-status + client errors

**Entry:** `SidecarHTTPClient.superStatus()` only hits `GET /v1/super/status` (or only nested health — pick one). Map Super REST failures to `RuntimeClientError`.

### U5 · SuperClient plumbing deletion

**Entry:** Super methods take only `SidecarHTTPClient` already configured by RuntimeManager; remove port/token params + `syncClient` (or sync once on appear).

### U6 · Session mint + WorkGraph transaction + AX helper

| Component | Entry |
|-----------|--------|
| `CredentialsStore.mintSessionID()` | used by ensure + newSession |
| `WorkGraphService.mutateActive` | plan ops + single persist ownership |
| `AXHelpers.focusedWindow(pid:)` | FocusSensor + WorkModeController |

### U7 · Drop legacy CU openApp match

After N days / one migration load that rewrites old rows: `isComputerUseConsent` is kind-only.

### U8 · Shell polish (optional)

Single menu rebuild hook; theme→NSColor for panel.

---

## Combined Mermaid

```mermaid
flowchart TD
  SHELL["Shell tabs"] --> AM["AppModel façade"]
  AM --> WG["WorkGraphService"]
  AM --> AP["ActionPipeline"]
  AM --> CR["CredentialsStore"]
  AM --> TX["appendUser/Agent helpers only"]
  RM["RuntimeManager token+nonce"] --> CLI["SidecarHTTPClient"]
  SHELL --> RM
  CHAT["Chat SSE"] --> RM
  SUPER["Super REST"] --> CLI
  CHAT --> AP
  SUPER --> AP
  SUPER --> TX
  CLI --> PY["server.py stream_upstream_sse + one super_status"]
  PY --> HERMES["hermes_chat engine"]
```

---

## Migration order

1. U5 Super plumbing (cheap, race-related)
2. U2 stream helper
3. U3 redaction parity
4. U1 transcript write
5. U4 superStatus + errors
6. U6 session/workgraph/AX
7. U7 drop legacy CU
8. U8 shell polish

## Rejected

- Protocol registry of clients
- Feature-flag dual Hermes HTTP
- Merging Chat stream UX into Super batch (or vice versa)
- Full TCA/Redux rewrite
- Unifying multi approval surfaces
