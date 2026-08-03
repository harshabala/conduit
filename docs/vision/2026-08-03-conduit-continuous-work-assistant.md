# Conduit v2 — Continuous Work Assistant (Planning)

**Status:** Research + product plan (pre-implementation)  
**Date:** 2026-08-03  
**Repo:** `harshabala/Conduit` (private) · local: `~/Documents/Projects/Conduit`  
**Obsidian vault (source of knowledge):**  
`~/Library/Mobile Documents/iCloud~md~obsidian/Documents`  
(also mirrored structure under `Documents/…`; primary vault path from Obsidian config)

---

## 1. One-line product

**Conduit is a persistent, multi-model AI work harness for macOS:** a left-rail assistant that always knows what you are doing (via Accessibility + light screen context), can drive your apps (computer use), switches the right-hand “work tile” across Outlook / Teams / Browser / Finder / Office / etc., and writes durable memory into **your existing Obsidian vault** (indexed with QMD-style retrieval + an LLM wiki layer).

---

## 2. Current Conduit (what exists today)

| Area | Reality |
|------|---------|
| Positioning | “Native macOS AI agent orchestrator (Gemini) — menu bar + floating panel” |
| Stack | Swift · macOS 14+ · GRDB · HotKey · MarkdownUI · Sparkle · Keychain |
| Core design | Intent → Context → Plan → Execute → Memory (`ContextOrchestrator`) |
| Provider | Gemini-only client in code today |
| Shell intent | Menu bar + floating `NSPanel` + global hotkey (⌘⇧Space in design) |
| UI source | **Incomplete:** `ContentView`, `FloatingPanel`, `MenuBarController` are referenced in the Xcode project but **missing on disk** |
| Build/run | **Cannot launch:** active toolchain is Command Line Tools only (`xcode-select` → no full Xcode); no built `Conduit.app` found |
| Tests | Orchestrator, safety/PII, memory write strategy, offline, rate limit |

**Implication:** Treat today’s Conduit as a **Swift shell + orchestrator sketch**. The v2 product is a deliberate rebuild around a proven harness (Hermes), with Conduit as the **native macOS work surface** (tiling + a11y + Obsidian memory), not a from-scratch agent runtime.

---

## 3. Target experience (user story)

1. You start Conduit (menu bar always on; optional launch at login).  
2. Conduit enters **Work Mode**: splits the display into a **two-tile layout**:
   - **Left (~30–35%):** Conduit rail — chat, status, active task, work timeline, approvals.
   - **Right (~65–70%):** **Active work app** (Outlook, Teams, Chrome/Safari, Finder, Word, PowerPoint, Apple Music, etc.).
3. You talk continuously: “summarise this email,” “draft a reply,” “what did I decide on Project X,” “open the deck and fix slide 4.”  
4. Conduit **reads context** from:
   - focused app AX tree (primary),
   - optional screenshot / SOM when AX is sparse,
   - Dayflow-style activity history,
   - Obsidian (personal wiki + projects).
5. Conduit **acts** via computer-use (click/type/scroll) and native tools (files, optional Google APIs later).  
6. Everything durable lands in **Obsidian** (decisions, tasks, day journal, wiki pages); retrieval uses **QMD-class** hybrid search.

This is not a chat tab you open occasionally — it is a **continuous co-worker** for multi-app work.

---

## 4. Research synthesis (what to steal / fork)

### 4.1 Hermes Agent — the harness to fork/build on  
**Source:** [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) · docs: [hermes-agent.nousresearch.com](https://hermes-agent.nousresearch.com/docs/)

| Hermes capability | Why Conduit needs it |
|-------------------|----------------------|
| Multi-provider models (`hermes model`, OpenRouter, OpenAI, local, Nous Portal) | “Any AI identity” — API keys + OAuth where available |
| Toolsets + skills (agentskills.io) | Specializations (work mode, computer use, wiki) without rewriting the loop |
| **Computer use** via **cua-driver** MCP | Background click/type/scroll; cursor does not steal focus |
| Memory + FTS5 session recall + Honcho user modeling | Cross-session continuity |
| Cron / gateway | Optional later (standup digests, messaging) |
| LLM Wiki skill already documented | Aligns with Karpathy pattern |

**Computer use (critical detail):** Hermes uses [`trycua/cua`](https://github.com/trycua/cua) / `cua-driver`:
- macOS: Accessibility tree + SkyLight SPI for **pid-scoped input without warping the real cursor**
- Requires: **Accessibility** + **Screen Recording** TCC grants
- Works with any vision tool-capable model; text-only can use `mode="ax"`
- Approvals for destructive actions; hard-blocked dangerous patterns

**Fork strategy (recommended):**
- Do **not** reimplement the agent loop in Swift first.
- Run Hermes (or a Conduit-branded fork) as a **local runtime** (CLI/gateway/MCP).
- Conduit native app = **control plane UI + window manager + permission UX + Obsidian/QMD bridges**.
- Long-term: optional thin reimplementation of hot paths in Swift once contracts are stable.

**License note:** Hermes is MIT — forking is allowed; keep attribution and security review discipline.

---

### 4.2 Dayflow — work history from the screen  
**Source:** [JerryZLiu/Dayflow](https://github.com/JerryZLiu/Dayflow) (Swift, local-first, ~MIT)

| Dayflow idea | Conduit mapping |
|--------------|-----------------|
| Lightweight screen chunks → activity cards | Continuous **Work Timeline** in left rail |
| Daily standup / priorities / blockers | Morning brief + “what am I doing” |
| Chat with work journal | Ask Conduit about *today’s actual work*, not just chat logs |
| Provider choice (local / Gemini / Claude / ChatGPT) | Same multi-identity model as harness |
| Export timeline as Markdown | Write into Obsidian `Work/Journal/` |
| Storage under Application Support | Mirror journal MD to vault; keep heavy media local |

**Fork strategy:**
- Option A (faster): **integrate Dayflow patterns** (capture cadence, card schema, privacy defaults) into Conduit’s “Work Journal” module without full app fork.
- Option B: fork Dayflow as a sibling binary / framework if timeline quality is best-in-class and reuse is high.
- Prefer **AX-enriched** events over pure screenshots when possible (cheaper, more private, more accurate). Screenshots remain fallback.

---

### 4.3 QMD (Tobi Lütke) — retrieval for agent memory  
**Source:** [tobi/qmd](https://github.com/tobi/qmd)

QMD is **not** “memory” itself — it is **local hybrid retrieval**:
- BM25 (FTS5) + vector embeddings + LLM re-rank
- Collections over markdown folders
- **Hierarchical context** (`qmd context add`) — critical for agent document selection
- CLI + MCP (`qmd mcp`) for agents
- Fully local GGUF models (embed / rerank / query expansion)

**Conduit mapping:**
- Index the **existing Obsidian vault** as one or more QMD collections, e.g.:
  - `qmd://obsidian-work` → `Work/`
  - `qmd://obsidian-wiki` → `Wiki/`
  - `qmd://obsidian-projects` → `My Projects/`
  - `qmd://conduit-journal` → auto-written day logs / tasks
- Agent tools: `memory_search` → `qmd query --json`, `memory_get` → `qmd get`
- Prefer MCP subprocess kept warm (HTTP mode) to avoid model reload latency

---

### 4.4 Karpathy LLM Wiki + Obsidian  
**Pattern:** raw sources → compiled interlinked wiki pages the LLM maintains; “Obsidian is the IDE; the LLM is the programmer; the wiki is the codebase.”

**Vault already has:** `Wiki/`, `Work/`, `My Projects/`, `Sources/`, `00 Inbox/`, etc. — good fit.

**Conduit mapping:**
| Layer | Path idea (under vault) | Writer |
|-------|-------------------------|--------|
| Raw captures | `Sources/Conduit/raw/YYYY-MM-DD/` | Journal + optional redacted AX summaries |
| Day journal | `Work/Journal/YYYY-MM-DD.md` | Dayflow-like pipeline |
| Tasks | `01 Lists/` or `Work/Tasks/` | Extracted action items |
| Durable wiki | `Wiki/` | LLM wiki compile jobs (nightly / on demand) |
| Decisions | `Work/Decisions/` | Explicit “remember this” + auto-extracted |

Hermes already ships a research skill for LLM Wiki — reuse, don’t invent another schema until needed.

---

### 4.5 macOS Accessibility & “computer use” (platform research)

**Primary signal: Accessibility API (`AXUIElement`)**
- Semantic tree: roles, titles, values, frames, actions (`AXPress`, etc.)
- Prefer **read tree → act on elements** over “see pixels → guess click”
- 2026 consensus: pure screenshot loops are expensive and fragile; AX is the Mac-native advantage

**Permissions (must be first-class product UX):**
1. **Accessibility** (System Settings → Privacy & Security → Accessibility)  
2. **Screen Recording** (for capture / SOM / Dayflow-style chunks)  
3. Optional: **Automation** (Apple Events) for specific apps  
4. Optional later: Full Disk Access only if required for specific paths

**Window tiling / “secondary tile switches apps”:**
- Use `NSWorkspace` to launch/activate apps
- Position windows via Accessibility `AXPosition`/`AXSize` or window managers APIs
- Maintain a **Work Session** object: `{ left: Conduit, right: AppBundleID, displayID, layout }`
- When user or agent switches context (email → deck → browser), only the **right tile** swaps; left rail stays fixed
- Multi-display: pin Conduit to primary left; work tile on remaining space or second display

**cua-driver integration path:**
- Phase 1: shell out / MCP to Hermes `computer_use` + cua-driver (already production-minded)
- Phase 2: optional native Swift AX reader for continuous “where am I” without full action loop cost

**Safety (non-negotiable):**
- Never auto-click TCC permission dialogs
- Never type passwords / secrets from screen OCR into prompts by default
- Confirmation for destructive UI (send email, delete, payments)
- Redact bank/PII regions in journal screenshots
- Pause computer-use when user is in a secure field (password AX role)

---

## 5. Product architecture (target)

```
┌──────────────────────────────────────────────────────────────────────────┐
│                         macOS Work Session (tiler)                        │
│  ┌─────────────────────┐  ┌────────────────────────────────────────────┐ │
│  │  CONDUIT RAIL       │  │  WORK TILE (switches apps)                 │ │
│  │  - Chat / voice     │  │  Outlook | Teams | Browser | Word | …      │ │
│  │  - Live context     │  │  Managed by WindowSessionController        │ │
│  │  - Approvals        │  │                                            │ │
│  │  - Timeline strip   │  │                                            │ │
│  └──────────┬──────────┘  └────────────────────┬───────────────────────┘ │
└─────────────┼──────────────────────────────────┼─────────────────────────┘
              │                                  │
              ▼                                  ▼
     ┌─────────────────┐              ┌─────────────────────┐
     │ Context sensors │              │ Action plane        │
     │ - AX focused app│              │ - cua-driver MCP    │
     │ - App metadata  │              │ - File tools        │
     │ - Journal ticks │              │ - Optional Google   │
     └────────┬────────┘              └──────────┬──────────┘
              │                                  │
              └──────────────┬───────────────────┘
                             ▼
                    ┌─────────────────┐
                    │  Agent harness  │  ← Hermes fork / sidecar
                    │  multi-provider │
                    │  skills/tools   │
                    └────────┬────────┘
                             │
              ┌──────────────┼──────────────┐
              ▼              ▼              ▼
         Providers      Memory plane    Journal
         OpenAI/Grok    QMD ↔ Obsidian  Dayflow-like
         Gemini/Claude  LLM Wiki        MD export
         local/OAI-comp
```

### Layers (ownable modules)

| Module | Responsibility | Likely tech |
|--------|----------------|-------------|
| **Shell** | Menu bar, rail UI, hotkeys, settings, TCC onboarding | SwiftUI + AppKit |
| **WindowSessionController** | Tile left/right, switch work app, restore layout | AppKit + AX |
| **ContextSensor** | Focused app, AX snapshot, optional capture | AX + ScreenCaptureKit |
| **HarnessBridge** | Talk to Hermes (stdio/MCP/HTTP), stream events | Swift + local process |
| **ProviderHub** | Identities: API keys in Keychain; Google OAuth for Gemini; OpenAI; xAI/Grok; OpenRouter | Keychain + OAuth |
| **WorkJournal** | Dayflow-like activity → tasks/timeline | Swift capture + LLM summarize |
| **MemoryBridge** | QMD index of vault; write paths into Obsidian | `qmd` CLI/MCP + FS bookmarks |
| **WikiCompiler** | Nightly / on-demand LLM wiki updates | Hermes skill / cron |
| **Safety** | Approvals, redaction, blocked actions | Shared policy |

---

## 6. Multi-identity providers (“any AI”)

| Identity | Auth | Notes |
|----------|------|--------|
| Gemini | API key and/or Google OAuth | Existing Conduit design; Google ecosystem tools later |
| OpenAI | API key | GPT family + computer-use friendly |
| Anthropic | API key | Strong computer-use if used as model |
| xAI / Grok | API key | Via OpenAI-compatible or native |
| OpenRouter | API key | One key, many models |
| Local | OpenAI-compatible base URL | Ollama / LM Studio / vLLM |
| Hermes Portal (optional) | OAuth | Bundled tools if desired |

**Product UX:** “Identities” not just models — name them (e.g. *Work Fast*, *Deep Think*, *Private Local*), each with provider + model + tool permissions + cost/latency profile.

**Implementation:** Prefer Hermes provider layer rather than N native SDKs in Swift.

---

## 7. Obsidian as system of record

**Vault path (confirmed):**  
`/Users/harshabalakrishnan/Library/Mobile Documents/iCloud~md~obsidian/Documents`

**Existing top-level that Conduit should respect:**  
`00 Inbox`, `01 Lists`, `Wiki`, `Work`, `My Projects`, `Sources`, `Conversations`, …

**Proposed Conduit namespaces (create, don’t scatter):**

```
Sources/Conduit/
  raw/YYYY-MM-DD/          # redacted AX/session summaries (optional)
  sessions/                # session manifests
Work/Journal/
  YYYY-MM-DD.md            # Dayflow-style day page
Work/Tasks/
  active.md                # kanban-friendly task dump
Wiki/                      # LLM-maintained durable pages (existing)
My Projects/<name>/        # project-specific context (existing habit)
```

**Write rules:**
- User-owned markdown; human-editable always  
- Frontmatter: `source: conduit`, `session_id`, `apps`, `confidence`  
- Never overwrite human prose without a merge policy  
- iCloud vault: prefer small frequent writes; avoid huge binary dumps in vault (keep recordings in `~/Library/Application Support/Conduit/`)

**QMD bootstrap (planned commands):**

```bash
qmd collection add "$OBSIDIAN_VAULT/Work" --name work
qmd collection add "$OBSIDIAN_VAULT/Wiki" --name wiki
qmd collection add "$OBSIDIAN_VAULT/My Projects" --name projects
qmd context add qmd://work "Active work journal, tasks, decisions"
qmd context add qmd://wiki "Durable personal knowledge wiki"
qmd embed
```

---

## 8. Phased roadmap

### Phase 0 — Unblock the shell (1–2 days)
- Install full **Xcode** (required to build/run native Conduit).
- Restore or regenerate missing UI files (`ContentView`, `FloatingPanel`, `MenuBarController`) **or** freeze old UI and start a new `WorkMode` target.
- Decision gate: **sidecar Hermes** vs pure Swift rewrite (recommend sidecar).

### Phase 1 — Harness + identities (MVP brain)
- Install Hermes (or private fork) as Conduit runtime.
- ProviderHub: add ≥2 providers (e.g. Gemini + OpenAI or OpenRouter).
- Chat in left rail streams from harness.
- Keychain for secrets; simple model picker.

### Phase 2 — Work Mode tiling (MVP body)
- WindowSessionController: Conduit left, one work app right.
- App switcher in rail (or agent-driven): Outlook / browser / Finder / Word / …
- Persist layout per display.
- Global hotkey toggle Work Mode.

### Phase 3 — Perception (know where you are)
- Accessibility permission onboarding UX.
- ContextSensor: focused app + condensed AX summary every N seconds / on focus change.
- Inject into harness as system context (“User is in Mail, subject: …”).
- Prefer AX; optional screenshot on demand.

### Phase 4 — Computer use specialization
- Enable Hermes `computer_use` + cua-driver.
- Doctor checklist in Settings (a11y, screen recording, driver health).
- Approvals UI in left rail for clicks/types.
- First skills: “reply to this email,” “open this meeting link,” “copy selection to note.”

### Phase 5 — Work journal (Dayflow DNA)
- Background capture policy (interval, pause on battery / fullscreen media / secure fields).
- Activity cards + timeline UI in rail.
- Export daily MD → Obsidian `Work/Journal/`.
- Extract tasks → `Work/Tasks/` or `01 Lists/`.

### Phase 6 — Memory that compounds
- QMD index over vault; MCP tools for agent.
- “Remember this” + auto-extract decisions.
- Nightly LLM wiki lint/update for `Wiki/`.
- Optional: session search like Hermes FTS + Honcho later.

### Phase 7 — Polish product
- Multi-display, multi-profile, cost meter, pause all sensing.
- Sharing / export for standups.
- Security audit of computer-use + journal redaction.

---

## 9. Explicit non-goals (v1 Work Mode)

- Replacing IDE coding agents (Cursor/Claude Code) as the primary coding loop  
- Full unattended 24/7 desktop control without approvals  
- Cloud-hosted screen history by default  
- Building a better Obsidian — **use Obsidian**, don’t fork it  
- Pixel-perfect recreation of every Dayflow chart before core assist loop works  

---

## 10. Risks & open questions

| Risk | Mitigation |
|------|------------|
| AX trees empty in Electron/custom UIs | Fallback to SOM screenshots; app-specific recipes |
| TCC / Gatekeeper friction | First-run wizard; `doctor` status; clear copy |
| cua-driver private SPI breakage on macOS updates | Pin tested driver versions; Hermes doctor |
| Token cost of continuous vision | AX-first; throttle captures; evict old screenshots (Hermes pattern) |
| iCloud Obsidian conflicts | Small MD writes; Application Support for media |
| Scope explosion (fork Hermes + Dayflow + rewrite) | Sidecar harness first; integrate patterns, full forks only when needed |
| Missing UI sources in current repo | Treat as greenfield shell under new plan |

**Open questions for next message / shared file:**
1. Prefer **Hermes as subprocess** forever, or eventual pure-native harness?  
2. Dayflow: **pattern borrow** vs **code fork**?  
3. Default model for day-to-day work vs computer-use moments?  
4. Work Mode layout ratios / multi-monitor rules?  
5. Which apps are day-one “switcher” targets (Outlook, Teams, Chrome, Word, PPT, Finder, …)?  
6. Voice input in scope for v1?  

---

## 11. Success metrics (product, not vanity)

| Metric | Definition |
|--------|------------|
| **Activation** | First successful Work Mode session with a11y granted + one provider configured |
| **Time-to-first-help** | < 60s from launch to useful answer grounded in focused app context |
| **Context hit rate** | % of turns where agent correctly names current app/task without user restating |
| **Journal utility** | User opens / queries day journal ≥3 days in a week |
| **Memory utility** | ≥1 Obsidian retrieval used in a successful task per active day |
| **Trust** | Computer-use approval deny rate not catastrophic; zero critical safety incidents |
| **Retention** | Work Mode used on ≥4 weekdays after week 2 |

---

## 12. Immediate next actions

1. **Install Xcode** so Conduit can be built and shown visually.  
2. User shares the **additional file** mentioned (merge into this plan).  
3. Spike (half-day each, serial):  
   - A: Hermes install + chat from Terminal with 2 providers  
   - B: cua-driver doctor + one scripted AX click on Notes  
   - C: QMD collection over Obsidian vault + `qmd query` smoke  
   - D: Prototype WindowSessionController (two-app tile only)  
4. Update this doc with spike results and freeze Phase 1–2 scope.

---

## 13. Reference links

| Resource | URL |
|----------|-----|
| Conduit (private) | https://github.com/harshabala/Conduit |
| Hermes Agent | https://github.com/NousResearch/hermes-agent |
| Hermes computer use | https://hermes-agent.nousresearch.com/docs/user-guide/features/computer-use |
| cua-driver | https://github.com/trycua/cua |
| Dayflow | https://github.com/JerryZLiu/Dayflow |
| QMD | https://github.com/tobi/qmd |
| Karpathy LLM Wiki gist | https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f |
| Prior Conduit design | `docs/superpowers/specs/2026-04-15-conduit-design.md` |

---

## 14. CV-ready one-liner (for later)

**Conduit** *(in progress)* — Building a native macOS continuous work assistant: multi-provider AI harness, Accessibility-driven computer use, tiled persistent coach UI, and Obsidian/QMD memory so the agent always knows the work across email, docs, and browser.

---

*End of planning draft. Append user-supplied files under `docs/vision/inputs/` and revise §8–10.*
