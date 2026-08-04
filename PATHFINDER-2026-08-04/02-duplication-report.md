# Pathfinder Duplication Report — Conduit

**Date:** 2026-08-04  
**Inputs:** `00-features.md`, `01-flowcharts/*`, Within-Feature + Cross-Feature subagents, live sources  
**Scope:** Live app only (`Sources/Conduit`, `Sources/ConduitCore`, `Sidecar/`)  
**Confidence:** high (0.90)

---

## How to read this

- **Accidental** → unify in Phase 3 (one path, one helper, delete twin).
- **Legitimate specialization** → keep separate; may still share a thin helper.
- Every claim cites ≥2 `file:line` locations.

---

## A. Cross-feature (highest leverage)

### C1 · Dual HTTP clients + copy-paste auth — **accidental (auth)**

| Location | Role |
|----------|------|
| `Bridges/RuntimeClient.swift:22-40`, `101-105` | Actor + `applyAuth` Bearer + `X-Conduit-Token` |
| `Bridges/SuperClient.swift:83-104` | Parallel actor + identical `applyAuth` |
| `Bridges/RuntimeManager.swift:32-36` | Mints token → RuntimeClient only |
| `Shell/SuperView.swift:17-22` | Private SuperClient; reconfigures port/token per call |

**Why diverged:** Chat needed SSE; Super needed JSON REST. Auth was duplicated instead of shared.  
**Verdict:** SSE vs REST methods may stay; **auth/port/token base must be one**.

---

### C2 · Dual Hermes paths (Chat SSE vs Super one-shot) — **mixed**

| Location | Role |
|----------|------|
| `RuntimeManager.swift:101-173` | Chat: history + preamble + `engine=hermes` + SSE |
| `RuntimeClient.swift:60-98` | `POST /v1/message` |
| `server.py:369-397` | Hermes branch → `hermes_chat` + fake deltas |
| `SuperView.swift:86-108` | Super one-shot |
| `SuperClient.swift:128-137` | `POST /v1/super/hermes/chat` |
| `server.py:339-348` | JSON hermes chat |
| `super_engines.py:167` | Shared CLI engine |

**Verdict:** Stream vs batch UX is **legitimate**. Dual preflight / dual history write is **accidental**.

---

### C3 · Dual CU approval gates — **accidental (gates)**

| Location | Role |
|----------|------|
| `RuntimeManager.swift:109-131` | Chat CU gate + consume flag |
| `SuperView.swift:87-94` | Super CU gate |
| `AppModel.swift:335-354` | `proposeComputerUseApproval` |
| `AppModel.swift:595-605` | Approve: title `"computer use"` → flag; **tab → `.chat`** |
| `AppModel.swift:632-638` | Reject clears flag |

**Verdict:** One-shot R3 model is fine; **inline dual gate + title-string match + always-Chat tab are accidental**.

---

### C4 · AppModel god-object — **mixed**

| Location | Role |
|----------|------|
| `AppModel.swift:120-165` | All `@Published` surface |
| Work/actions/settings/onboarding methods | `274+`, `360+`, `552+`, `303+` |
| Mutated by F1–F8 UIs and RuntimeManager | See flowcharts |

**Verdict:** Single `ObservableObject` composition root is **legitimate** for LSUIElement rail. Unbounded domain methods (work, actions, credentials, CU) on the UI model are **accidental accretion**.

---

### C5 · Triple persistence + store clones — **mixed**

| Pattern | Locations |
|---------|-----------|
| Keychain | `KeychainStore.swift:16-68`; `AppModel.swift:238-239`, `274-293` |
| UserDefaults (AppModel) | `AppModel.swift:167-178`, `227-249`, `274-281` |
| JSON objectives/sessions | `ObjectiveStore.swift:20-55` |
| JSON action audit | `ActionStore.swift:3-38` |
| FocusSensor side-channel UD | `FocusSensor.swift:38-43` |
| `persistWorkGraph` multiplex | `AppModel.swift:265-269` (writes work **and** actions) |

**Verdict:** Keychain vs prefs vs domain JSON is **legitimate**. Twin JSON store scaffolding + FocusSensor bypass + misnamed `persistWorkGraph` are **accidental**.

---

### C6 · Dual `saveSettings` policies — **accidental**

| Location | Behavior |
|----------|----------|
| `SettingsView.swift:71-77` | Explicit Save |
| `SettingsView.swift:14-18` | Hermes toggles **no** auto-save |
| `SuperView.swift:216, 223` | Same toggles **auto** `saveSettings` |
| `OnboardingView.swift:371, 388` | Save on connect/skip |

**Verdict:** Same prefs, two commit policies — unify.

---

### C7 · Status / error multiplex — **accidental (bus)**

| Surface | Location |
|---------|----------|
| `status` / `statusDetail` | `AppModel.swift:121-122`; written by RuntimeManager, actions, settings, Super |
| Super `statusText` / `log` | `SuperView.swift:6, 14, 44-50` (disconnected) |
| Menu / rail / Settings / Onboarding | `MenuBarController.swift:60-66`; `RailRootView.swift:162-166`; `SettingsView.swift:54-59` |

**Verdict:** Super engine pills are legitimate; one free-form `statusDetail` bus + parallel Super string is accidental.

---

### C8 · Dual health / super-status decode — **accidental (triple path)**

| Path | Location |
|------|----------|
| Typed RuntimeClient health | `RuntimeClient.swift:43-57` |
| Health loop | `RuntimeManager.swift:47-52`, `268-307` |
| Super manual `/health` parse | `SuperView.swift:31-47` |
| Typed `superStatus()` unused by UI | `SuperClient.swift:106-116` |
| Server nest + dedicated | `server.py:265-277`, `309-310` |

**Verdict:** Coarse vs fine health OK; three client decode paths not OK.

---

### C9 · Dual Hermes toggle UI (Settings + Super) — **accidental**

| Location |
|----------|
| `SettingsView.swift:14-18` |
| `SuperView.swift:212-223`, `248-253` |

---

### C10 · Dual chat transcript writers — **accidental (bypass)**

| Location | Role |
|----------|------|
| `RuntimeManager.swift:118-120` + `AppModel.swift:517-523` | Structured helpers |
| `SuperView.swift:103-105` | Raw `messages.append("[Agent]…")` no user turn |

---

### C11 · Dual log redaction — **legitimate process split / drift risk**

| Location |
|----------|
| `LogRedactor.swift:15-29` |
| `server.py:54-65` `SECRET_PATTERNS` |

---

### C12 · Multi approval UIs — **legitimate specialization**

| Location |
|----------|
| `RailRootView.swift:66-99` banner |
| `ActionsView.swift:10-17` cards |
| `MenuBarController.swift:81-88` menu entry |

Keep multi-surface; ensure single hub methods only (already true).

---

## B. Within-feature (consolidate if cheap)

| ID | Feature | Concern | Sites | Consolidate? |
|----|---------|---------|-------|--------------|
| W1 | F1 | Menu rebuild on both `menuNeedsUpdate` + `menuWillOpen` | `MenuBarController.swift:47-52` | Yes — one hook |
| W2 | F1 | Panel NSColor vs `ConduitTheme.canvas` | `RailPanelController.swift:87`, `ConduitTheme.swift:11` | Yes — shared RGB |
| W3 | F2 | skipConnect vs advance(.connect) leave path | `OnboardingView.swift:366-389` | Yes |
| W4 | F3 | Plan mutate + bump + persist boilerplate | `AppModel.swift:412-456` | Yes |
| W5 | F3 | Nested multi-persist create/resume | `AppModel.swift:360-385`, `459-470` | Yes |
| W6 | F3 | seed first step inProgress twice | `AppModel.swift:363-368`, `441-444` | Yes |
| W7 | F4 | AX focused window in sensor + work mode | `FocusSensor.swift:95-102`, `WorkModeController.swift:103-141` | Yes |
| W8 | F5 | `stream_openai` / `stream_gemini` loop | `server.py:86-221` | Yes |
| W9 | F5 | finish stream state 4 ways | `RuntimeManager.swift:77-206` | Yes |
| W10 | F6 | `ActionPolicy` unused; inline in propose | `ActionDomain.swift:126-132`, `149-160` | Yes — wire or delete |
| W11 | F6 | CU title string match | `AppModel.swift:595`, `632` | Yes — typed flag/kind |
| W12 | F7 | configure port/token every Super call | `SuperView.swift:20-100` | Yes |
| W13 | F8 | OpenAI/Gemini Keychain write twin | `AppModel.swift:284-292` | Yes |

---

## C. Ranked accidental clusters for unification

1. **Sidecar HTTP base** — one auth/port/token client; SSE + REST methods.
2. **Hermes preflight** — one CU gate + configured check; Chat stream and Super batch call it.
3. **CU consent model** — typed action (not title match); approve returns to origin tab.
4. **Settings commit policy** — one rule for Hermes toggles (+ optional shared control).
5. **JSON store helper + rename persist** — shared Application Support writer; split work vs action persist names.
6. **Status channels** — stop overwriting one `statusDetail` for runtime/actions/settings.
7. **AppModel deepening** — extract WorkGraph / ActionPipeline / Credentials as services; keep thin façade.

**Out of unification (legitimate):** multi approval surfaces; Keychain vs UD vs domain JSON media types; Super engine pills vs coarse runtime health; Hermes stream vs batch UX; dual-process redaction (sync patterns only).

---

## Gaps

- Intent “why diverged” partly inferred from structure.
- Line numbers are 2026-08-04 snapshot.
- No automated clone detection; structural only.
