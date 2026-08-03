# Observability & explainability for Conduit agents

**Goal:** When Hermes, CUA, Work actions, or chat-backed tools act on the Mac, the user can see *what* happened, *why* it was allowed, *risk class*, and *evidence* — primarily in **Settings → Observability** and the **Actions** tab.

**Date:** 2026-08-03

---

## What Conduit already has (first principles core)

| Layer | Today | Gap |
|-------|--------|-----|
| **Action log** | `ActionStore` + Actions UI: propose → approve/reject → execute → evidence | No timeline of *model reasoning*; Hermes tool steps not streamed into the log |
| **Risk classes** | R0–R3 on native actions; CU gated as R3 one-shot | Not all Super/Hermes tool calls create action rows |
| **Redaction** | Sidecar secret patterns; Keychain for keys | Need same redaction on full OTEL export |
| **Session / objective** | Session IDs, work graph, focus sensor (privacy-aware) | Not joined into a single “trace tree” |

**Recommendation:** Treat the **local action ledger** as the product source of truth for *safety explainability*. Add optional **export** to industry tracing backends for *LLM/dev observability* — do not make cloud tracing a hard dependency.

---

## Product surface (what users should see)

1. **Settings → Observability & explainability** (shipped v0)
   - Counts: total actions, pending approvals, succeeded, R3
   - Last N actions with status, risk, evidence
   - Link to Actions tab
2. **Actions tab** — full audit + approve/reject (already primary)
3. **Future: Trace detail**
   - Per run: identity/engine, prompt hash (not raw if sensitive), tools called, CU steps, latency, token estimate, approval IDs
4. **Future: Metrics strip**
   - Approvals/day, block rate, CU runs, failed tool calls, mean time to approve

---

## Open-source options (research)

### A. Full LLM observability platforms (self-host or cloud)

| Project | License / notes | Fit for Conduit |
|---------|-----------------|-----------------|
| **[Langfuse](https://github.com/langfuse/langfuse)** | OSS core + cloud; OTEL; traces, evals, prompts | Best general choice for *optional* remote traces; heavy (ClickHouse stack) if self-hosted |
| **[Arize Phoenix](https://github.com/Arize-ai/phoenix)** | Apache-2.0; OTEL + OpenInference; local `phoenix serve` | Excellent **local-first** tracing UI for developers; lighter local loop than Langfuse |
| **[OpenLLMetry](https://github.com/traceloop/openllmetry)** / Traceloop | OTEL instrumentation | Instrumentation layer, not a product UI |
| **Helicone** | Proxy + observability | Less ideal for desktop local-first; more gateway-shaped |
| **Lunary / Promptfoo** | Monitoring / evals | Complementary for eval, not day-to-day action audit |

### B. Standards to build on (do this even if UI is custom)

| Standard | Why |
|----------|-----|
| **OpenTelemetry (OTEL) GenAI / LLM spans** | Interop: export to Phoenix, Langfuse, Jaeger, Grafana |
| **OpenInference** (Arize) | Semantic conventions for LLM + agent spans |

### C. Agent-action audit (desktop / safety)

| Approach | Notes |
|----------|-------|
| **First-principles ledger (Conduit)** | Best for approvals, risk, Accessibility/CU evidence — *you own the schema* |
| **SIEM-style** (osquery, endpoint) | Overkill; different threat model |
| **Browser agent traces** (e.g. Playwright traces) | Only covers web CU, not macOS AX |

**There is no mature OSS that is both “macOS agent computer-use audit” and “pretty Settings panel” out of the box.** Platforms above excel at **LLM spans**, not **OS-level action consent**.

---

## Architecture recommendation (hybrid)

```
┌─────────────────────────────────────────────────────────┐
│ Conduit App (Swift)                                     │
│  • ActionStore (authoritative for safety)               │
│  • Settings Observability UI                            │
│  • Optional: export button → JSONL / OTEL               │
└───────────────────────┬─────────────────────────────────┘
                        │ events
┌───────────────────────▼─────────────────────────────────┐
│ Sidecar                                                 │
│  • Emit structured events: chat.turn, hermes.tool,      │
│    cua.step, action.propose/approve/exec                │
│  • Redact secrets always                                │
└───────────────────────┬─────────────────────────────────┘
                        │ optional OTEL export
          ┌─────────────┴──────────────┐
          ▼                            ▼
   Phoenix (local)              Langfuse (self-host/cloud)
   developer deep dives         team / multi-session analytics
```

### Build vs buy

| Capability | Build in Conduit | Use OSS |
|------------|------------------|---------|
| Approval UX + risk + block list | **Build** (have it) | — |
| Per-action evidence for CU/AX | **Build** (extend ActionStore) | — |
| Token/latency flame charts | Thin UI | **Phoenix / Langfuse** |
| Eval datasets / LLM-as-judge | Later | **Langfuse / Phoenix evals** |
| Prompt versioning | Later | Langfuse or first-principles |

**Do not** vendor entire Langfuse/Phoenix into the menu-bar app. **Do** emit a stable event schema and optionally ship a “Open in Phoenix” / export path.

---

## Proposed event schema (v1, first principles)

```json
{
  "id": "evt_…",
  "ts": "2026-08-03T12:00:00Z",
  "session_id": "ses_…",
  "objective_id": "obj_…",
  "engine": "hermes|openai|gemini|native",
  "kind": "chat.delta|tool.call|action.propose|action.approve|action.exec|cua.step",
  "risk": "r0|r1|r2|r3",
  "title": "short human label",
  "detail": "redacted",
  "status": "pending|ok|error|cancelled",
  "parent_id": null,
  "evidence": "optional",
  "metrics": { "latency_ms": 120, "tokens_in": 0, "tokens_out": 0 }
}
```

Store: SQLite under Application Support (mirror ActionStore) + ring buffer for in-memory UI.

---

## Phased plan

| Phase | Deliverable |
|-------|-------------|
| **M0 (now)** | Settings Observability summary from `actionLog`; research doc |
| **M1** | Sidecar structured event log file; Hermes tool calls → action rows when CU/tools run |
| **M2** | Export JSONL; optional OTEL → Phoenix localhost |
| **M3** | Metrics: approval latency, CU rate, fail rate; redacted share/export |

---

## CUA packaging note (related)

Full “pre-built computer use” means shipping `cua-driver` inside `Conduit.app/Contents/Resources/bin/` at build time (`scripts/build.sh` copies from PATH / `~/.local/bin`). Accessibility + Screen Recording permissions remain **user-granted once** — that cannot be pre-baked into the binary without violating macOS security.

---

## Decision for Conduit

1. **Authoritative explainability** = first-principles local ledger (extend what Actions already is).  
2. **Optional deep LLM observability** = OpenTelemetry export → **Phoenix** (local) or **Langfuse** (team).  
3. **Do not** depend on cloud for core safety audit.  
4. **Do not** reimplement Langfuse UI inside the rail; keep Settings metrics thin and link to Actions + export.
