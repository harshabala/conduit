# Pathfinder Duplication Report — Conduit (post-unify)

**Date:** 2026-08-04  
**HEAD:** `6ca695f`  
**Inputs:** Phase 1 flowcharts, Within + Cross subagents, live sources  
**Prior pack:** `PATHFINDER-2026-08-04-pre-unify/` (pre SidecarHTTPClient / services)

---

## Resolved since pre-unify (not residual)

| Cluster | Status |
|---------|--------|
| Dual RuntimeClient / SuperClient | **Unified** → `SidecarHTTPClient` |
| Dual CU gate bodies | **Unified** → `ActionPipeline` require/consume |
| Dual Hermes toggle policies | **Unified** → `HermesEngineControls` + setters |
| Twin JSON store boilerplate | **Unified** → `AppSupportJSON` |
| ActionPolicy unused | **Wired** into `ConduitAction.propose` |
| Pure title-match CU (primary) | **Typed** `.computerUseConsent` (+ legacy fallback) |
| Multiplex `statusDetail` for actions | **Split** → `actionFeedback` / `settingsFlash` |
| Double execute / empty Super token / health hijack | **Fixed** in review-fix pass |

---

## A. Cross-feature residual (accidental first)

### R1 · Dual Hermes dispatch (Chat SSE vs Super JSON) — **mixed**

| Sites |
|-------|
| `RuntimeManager.swift:122-194` Chat SSE + history |
| `SuperView.swift:81-114` Super one-shot |
| `server.py:343-353` vs `374-401` both → `hermes_chat` |

**Verdict:** Stream vs batch UX **legitimate**. Dual history/preamble and fake-SSE vs JSON **accidental**.

### R2 · Super bypasses transcript helpers — **accidental**

| Sites |
|-------|
| `SuperView.swift:109-111` raw `messages.append` |
| `AppModel.swift:394-411` structured chat helpers |

### R3 · AppModel still fat façade — **mixed**

| Sites |
|-------|
| `AppModel.swift:120-182` all domain `@Published` |
| Services mutate via `on model:` |

**Verdict:** Single observation root **legitimate**; residual draft/convenience bag **accidental**.

### R4 · Dual secret redaction + CU “redact” = truncate — **mixed**

| Sites |
|-------|
| `LogRedactor.swift:15-29` (includes `api_key=`) |
| `server.py:56-67` (missing `api_key=` pattern) |
| `ActionPipeline.swift:31-35` truncate 120, not scrub |

### R5 · Dual SSE stream helpers OpenAI/Gemini — **accidental**

| Sites |
|-------|
| `server.py:88-148` `stream_openai` |
| `server.py:151-223` `stream_gemini` |

### R6 · Dual super-status decode — **accidental**

| Sites |
|-------|
| `SidecarHTTPClient.swift:198-207` health nest then `/v1/super/status` |
| `server.py:267-281` + `313-314` |

### R7 · Super per-call syncClient — **accidental residual**

| Sites |
|-------|
| `SuperView.swift:20-28, 35, 54, 71, 106` |

Empty-token guard **legitimate**; re-plumbing every call **accidental**.

### R8 · Legacy CU openApp predicate — **transitional accidental**

| Sites |
|-------|
| `ActionPipeline.swift:45-52` |

### R9 · Super statusText island — **mixed**

| Sites |
|-------|
| `SuperView.swift:6-14` vs `AppModel.status` |

### R10 · AX focused-window boilerplate — **mixed**

| Sites |
|-------|
| `FocusSensor.swift:95-119` |
| `WorkModeController.swift:103-154` |
| `ActionExecutor.swift:112-133` |

### R11 · Dual session-ID mint — **accidental**

| Sites |
|-------|
| `CredentialsStore.swift:100-107` |
| `AppModel.swift:414-418` |

### R12 · Dual error taxonomy on SidecarHTTPClient — **accidental**

| Sites |
|-------|
| `RuntimeClientError` vs Super `URLError`/`NSError` in same actor |

### Legitimate multi-surface (do not unify)

- Approval banner + Actions cards + menu entry
- Keychain explicit Save vs Hermes auto-persist
- Process-split redaction (if patterns stay synced)

---

## B. Within-feature (high leverage)

| ID | Feature | Concern | Sites |
|----|---------|---------|-------|
| W1 | F1 | Dual menu rebuild hooks | `MenuBarController.swift:47-53` |
| W2 | F1 | Panel NSColor vs theme canvas | `RailPanelController.swift:86-87`, `ConduitTheme.swift:10-11` |
| W3 | F2 | skipConnect ≈ advance connect leave | `OnboardingView.swift:366-389` |
| W4 | F3 | Active-objective mutate boilerplate | `WorkGraphService.swift:79-123` |
| W5 | F3 | Nested persist flags | `WorkGraphService.swift:33-51,126-142` |
| W6 | F5 | stream_openai/gemini | `server.py:88-223` |
| W7 | F5 | health vs data GET twin | `SidecarHTTPClient.swift:138-153,234-242` |
| W8 | F6 | execute success/fail twin finalize | `ActionPipeline.swift:261-284` |
| W9 | F6 | bind valid hash check ×2 | `ActionPipeline.swift:108-136` |
| W10 | F8 | Keychain openai/gemini twin | `CredentialsStore.swift:53-67` |
| W11 | F8 | CU bind clear ×3 | CredentialsStore load, ActionPipeline, AppModel setter |

---

## C. Ranked residual for Phase 3

1. Chat/Super Hermes: shared transcript write + optional preamble (keep dual UX)
2. Server `stream_*` shared loop
3. Sync SECRET_PATTERNS (+ rename CU truncate)
4. One superStatus path + one client error type
5. Super methods drop per-call port/token plumbing
6. Session mint single helper
7. WorkGraph mutateActive + single persist ownership
8. AX window helper; menu single rebuild; theme NSColor
9. Drop legacy CU openApp match after migration window
10. Further AppModel thin (optional)

**Confidence:** 0.89 overall
