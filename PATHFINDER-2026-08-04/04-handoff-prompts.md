# Pathfinder Handoff Prompts — Conduit (post-unify residual)

**Date:** 2026-08-04  
**Usage:** Copy a fenced block into `/make-plan` then `/do`.  
**Evidence:** `02-duplication-report.md`, `03-unified-proposal.md`, `01-flowcharts/*`  
**Prior pack:** Pre-unify prompts in `PATHFINDER-2026-08-04-pre-unify/` are **obsolete**.

---

## U1 — Hermes transcript + optional preamble

```
/make-plan Unify Super agent transcript write with Chat helpers

## Goal
Super must not raw-append ChatMessage. Use AppModel helpers (append user optional + assistant agent result). Optionally inject workContextPreamble for Super hermesChat like Chat send.

## Target
- AppModel.appendAgentResult(prompt:result:) or use existing beginAssistant + set content
- SuperView.swift:109-111 rewrite

## Call sites
- SuperView.swift runHermes success path (~109-111)
- RuntimeManager.swift:142-144 reference pattern
- Cite: 01-flowcharts/F5-chat-runtime.md, F7-super-advanced.md

## Anti-patterns
- Do not remove Super REST hermes path
- Do not invent second messages array
```

---

## U2 — Shared server SSE stream loop

```
/make-plan Extract stream_upstream_sse shared by stream_openai and stream_gemini

## Goal
One loop for missing_key / HTTPError / readline data: / delta emit / completed / done. Provider adapters only for URL body and delta extract.

## Target
- Sidecar/conduit_runtime/server.py

## Call sites
- stream_openai server.py:88-148
- stream_gemini server.py:151-223
- Optional hermes fake chunks use emit_text_as_deltas
- Cite: 01-flowcharts/F5-chat-runtime.md

## Anti-patterns
- Do not merge OpenAI and Gemini wire formats into one parser without adapters
```

---

## U3 — Redaction pattern parity

```
/make-plan Sync SECRET_PATTERNS with LogRedactor; rename CU truncate

## Goal
Python server.py SECRET_PATTERNS include api[_-]?key= style like LogRedactor.swift. Rename redactedCUPreview → truncatedCUPreview.

## Call sites
- Sources/ConduitCore/LogRedactor.swift:15-29
- Sidecar/conduit_runtime/server.py:56-67
- ActionPipeline.swift:31-35

## Anti-patterns
- Do not log full secrets
- Do not remove truncation of CU audit text
```

---

## U4 — One superStatus + one client error type

```
/make-plan Single superStatus path and RuntimeClientError for Super REST

## Goal
Pick one: only GET /v1/super/status OR only nested health super. Map Super data/post failures to RuntimeClientError.

## Call sites
- SidecarHTTPClient.swift:198-207, 234-263
- SuperView refresh uses superStatus only (already typed)
- server.py:267-281, 313-314

## Anti-patterns
- Do not keep dual decode forever
- Do not reintroduce SuperClient
```

---

## U5 — Super drop per-call port/token

```
/make-plan SuperView methods take SidecarHTTPClient only; RuntimeManager owns auth

## Goal
Remove syncClient(port:token:) from every Super call. Configure client only when RuntimeManager mints/restarts. Super refresh(client:) only.

## Call sites
- SuperView.swift:20-28, 32-35, 52-54, 66-71, 81-106
- RuntimeManager.swift:15-16, 36-43
- Cite: F7-super-advanced.md

## Anti-patterns
- Do not setAuthToken("") from Super
- Do not mint second token
```

---

## U6 — Session mint + WorkGraph transaction + AX helper

```
/make-plan CredentialsStore.mintSessionID; WorkGraph mutateActive; AXHelpers.focusedWindow

## Goal
1. mintSessionID used by ensureSessionID and AppModel.newSession
2. mutateActiveObjective helper for updateStepStatus/addCustomStep/regeneratePlan; persist only in persist()
3. AXHelpers.focusedWindow(pid:) used by FocusSensor and WorkModeController

## Call sites
- CredentialsStore.swift:100-107, AppModel.swift:414-418
- WorkGraphService.swift:79-123, 20-24, 48
- FocusSensor.swift:95-102, WorkModeController.swift:103-140
- Cite: F3-work-graph.md, F4-focus-workmode.md, F5-chat-runtime.md

## Anti-patterns
- Do not merge objectives and actions schemas
- Do not pull AX into sidecar
```

---

## U7 — Drop legacy CU openApp match

```
/make-plan Remove legacy computer-use openApp title/fingerprint match

## Goal
isComputerUseConsent is only kind == .computerUseConsent. Optional one-time load migration rewrites old rows.

## Call sites
- ActionPipeline.swift:45-52
- Cite: F6-actions-pipeline.md

## Anti-patterns
- Do not break typed CU approve
- Do not reintroduce title-only primary path
```

---

## U8 — Shell polish (optional)

```
/make-plan Menu single rebuild hook + theme canvas NSColor

## Call sites
- MenuBarController.swift:47-53
- RailPanelController.swift:86-87, ConduitTheme.swift:10-11
- Cite: F1-app-shell.md
```

---

## Suggested order

U5 → U2 → U3 → U1 → U4 → U6 → U7 → U8

Pathfinder ends here — no product implementation in this skill.
