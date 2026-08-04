# F7 — super-advanced

**Date:** 2026-08-04  
**Feature:** Hermes / CUA / Dayflow bridges (Advanced rail tab)  
**Happy path (from inventory):** status → optional CU approval → hermes chat / dayflow RO  
**Confidence:** **high** (0.92) — live code paths fully traced; vendor binaries external

---

## Sources

| Layer | Path | Role |
|-------|------|------|
| Shell entry | `Sources/Conduit/Shell/RailRootView.swift` | Tab switch `.superApp` → `SuperView` |
| UI + panel | `Sources/Conduit/Shell/SuperView.swift` | `SuperPanelModel` + `SuperView` |
| Bridge | `Sources/Conduit/Bridges/SuperClient.swift` | Auth’d HTTP to sidecar super routes |
| Auth / spawn | `Sources/Conduit/Bridges/RuntimeManager.swift` | Mints token, sets `CONDUIT_BIN_DIR`, launches sidecar |
| Shared state | `Sources/Conduit/Core/AppModel.swift` | Hermes toggles, one-shot CU flag, approve CU |
| Sidecar HTTP | `Sidecar/conduit_runtime/server.py` | `/v1/super/*`, `/health` embeds super |
| Engines | `Sidecar/conduit_runtime/super_engines.py` | hermes/cua/dayflow process + SQLite |
| Product note | `docs/product/SUPER-FORKS.md` | Vendor fork map |
| Inventory | `PATHFINDER-2026-08-04/00-features.md` | F7 boundary |

---

## Findings

1. **Entry is demoted Advanced tab** (`RailTab.superApp`), secondary icon in rail — not primary Work/Chat.
2. **Status path prefers `/health`**, which nests `super_status()`; dedicated `/v1/super/status` exists on client fallback and server GET.
3. **Dayflow is read-only** SQLite at `~/Library/Application Support/Dayflow/chunks.sqlite` (`timeline_cards`, optional `journal_entries`).
4. **CUA install** is no-op if `cua-driver` already resolved; else `hermes computer-use install` (up to 600s).
5. **Hermes chat (Super “Run agent once”)** posts `/v1/super/hermes/chat` → `hermes chat -Q -q …` (+ `-t computer_use` if approved). Result also appended to Chat history as `[Agent]\n…`.
6. **Computer-use is one-shot R3:** if `hermesComputerUse` and no `computerUseApprovedForNextRun`, Super proposes approval and jumps to Actions; approve sets flag and currently routes tab to **Chat** (not Super) — Super run must be re-triggered after approval.
7. **Chat path reuses same CU gate** via `RuntimeManager.send` + SSE `/v1/message` with `identity_id=hermes` / `computer_use` (cross-feature, not SuperClient).
8. **Auth:** SuperClient attaches `Bearer` + `X-Conduit-Token`; server denies without token unless `CONDUIT_ALLOW_INSECURE=1` and empty token.
9. **Bin resolution:** `ensure_path()` + `CONDUIT_BIN_DIR` / `CONDUIT_RESOURCES_BIN` / Homebrew / `~/.local/bin`.
10. **DTOs exist** (`SuperStatusDTO`, etc.) but UI refresh parses `/health` JSON manually; `superStatus()` typed decode is unused by SuperView today.

---

## External dependencies

| Dep | How used |
|-----|----------|
| **hermes** CLI | `version`, `computer-use status/install`, `chat -Q -q` |
| **cua-driver** | Presence = computer-use installed (bundled/path/user_local) |
| **Dayflow app DB** | RO SQLite journal (`chunks.sqlite`) |
| **macOS TCC** | Accessibility + Screen Recording when CU actually drives UI |
| **vendor/** trees | Forks only (not compiled into shell); documented in SUPER-FORKS |
| **Sidecar process** | `127.0.0.1:runtimePort` (default 8742), token from RuntimeManager |

---

## FULL Mermaid (flowchart TD)

```mermaid
flowchart TD
  %% ── Entry ──
  A0["RailRootView mainRail<br/>RailRootView.swift:44-47"] --> A1{"selectedTab == .superApp?<br/>RailRootView.swift:46"}
  A1 -->|yes| A2["SuperView body<br/>SuperView.swift:112-138"]
  A1 -->|no| A0x["Other tabs — out of F7"]

  A2 --> A3[".task → SuperPanelModel.refresh<br/>SuperView.swift:138"]
  A2 --> UI_INTRO["intro / engines / agent / journal UI<br/>SuperView.swift:117-133"]

  %% ── Configure + status ──
  A3 --> B0["busy=true; configure port+token<br/>SuperView.swift:26-29"]
  B0 --> B1["SuperClient.updatePort + setAuthToken<br/>SuperClient.swift:92-98"]
  B1 --> B2["GET /health dataPublic<br/>SuperView.swift:31 · SuperClient.swift:141-143"]
  B2 --> B3["applyAuth Bearer + X-Conduit-Token<br/>SuperClient.swift:100-104"]
  B3 --> B4["URLSession → 127.0.0.1:port<br/>SuperClient.swift:145-153"]

  B4 --> S_AUTH{"server _require_auth<br/>server.py:250-254 · 238-248"}
  S_AUTH -->|401| B_ERR["statusText = Can't reach runtime…<br/>SuperView.swift:49-52"]
  S_AUTH -->|ok GET /health| S_H["Handler do_GET /health<br/>server.py:265-278"]

  S_H --> S_SUP{"super_status import OK?<br/>server.py:26-52 · 272-276"}
  S_SUP -->|yes| SE_STAT["super_status()<br/>super_engines.py:261-285"]
  S_SUP -->|no| S_H2["health without super nest"]

  SE_STAT --> SE_H["hermes_status → hermes version<br/>super_engines.py:97-107 · 71-72"]
  SE_STAT --> SE_C["cua_status → cua-driver + hermes computer-use status<br/>super_engines.py:110-136"]
  SE_STAT --> SE_D["dayflow meta db_exists path<br/>super_engines.py:206-207 · 269-273"]
  SE_STAT --> SE_V["vendor paths + fork URLs<br/>super_engines.py:274-283"]
  SE_H --> SE_BIN["resolve_bin PATH + CONDUIT_BIN_DIR<br/>super_engines.py:50-68 · 16-47"]
  SE_C --> SE_BIN

  SE_STAT --> B5["Parse health.super → hermesOK/cuaOK/dayflowOK<br/>SuperView.swift:32-44"]
  S_H2 --> B5b["statusText = Sidecar up<br/>SuperView.swift:45-47"]
  B5 --> B6["statusText = Runtime ready<br/>SuperView.swift:44"]
  B5 --> C0["await loadDayflow<br/>SuperView.swift:48"]
  B5b --> C0

  %% Alt status endpoint on SuperClient only
  B_ALT["SuperClient.superStatus fallback<br/>SuperClient.swift:106-116"] -.->|"if no nested super"| B_ALT2["GET /v1/super/status<br/>server.py:309-310 → super_status()"]
  note1["SuperView does not call superStatus() today<br/>uses /health only"]

  %% ── Dayflow RO branch ──
  C0 --> C1["GET /v1/super/dayflow<br/>SuperClient.swift:118-120"]
  C1 --> S_AUTH2{"auth<br/>server.py:250"}
  S_AUTH2 --> S_DF["dayflow_timeline limit=50<br/>server.py:312-313 · super_engines.py:210-258"]
  S_DF --> S_DB{"chunks.sqlite exists?<br/>super_engines.py:206-218"}
  S_DB -->|no| C_EMPTY["ok=false cards=[] message launch Dayflow<br/>super_engines.py:213-217"]
  S_DB -->|yes| S_SQL["RO sqlite3 timeline_cards ORDER BY start_ts<br/>super_engines.py:220-234"]
  S_SQL --> S_J["optional journal_entries<br/>super_engines.py:238-248"]
  S_J --> C2["cards / dayflowMessage UI prefix 6<br/>SuperView.swift:60-64 · 294-320"]
  C_EMPTY --> C2
  UI_J["Journal Refresh button<br/>SuperView.swift:272-278"] --> C0

  UI_R["Refresh button intro<br/>SuperView.swift:158-160"] --> A3

  %% ── CUA install branch ──
  UI_INST{"!cuaOK Install driver button<br/>SuperView.swift:225-229"} -->|tap| D0["installCUA<br/>SuperView.swift:71-82"]
  D0 --> D1["POST /v1/super/cua/install body={}<br/>SuperClient.swift:123-125"]
  D1 --> S_AUTH3{"auth"} --> S_INST["install_cua_via_hermes<br/>server.py:335-336 · super_engines.py:139-164"]
  S_INST --> D2{"cua_driver already present?<br/>super_engines.py:141-147"}
  D2 -->|yes| D_OK["ok=true already available"]
  D2 -->|no hermes?| D_NO["ok=false hermes_not / rebuild note<br/>super_engines.py:149-156"]
  D2 -->|hermes| D3["hermes computer-use install timeout 600<br/>super_engines.py:157"]
  D3 --> D4["return cua_after status"]
  D_OK --> D5["log + refresh<br/>SuperView.swift:78-79"]
  D4 --> D5
  D_NO --> D5e["log install failed / message"]

  %% ── Hermes run once + optional CU approval ──
  UI_RUN["Run agent once<br/>SuperView.swift:234-245"] --> E0["runHermes computerUse=hermesComputerUse<br/>SuperView.swift:86-109"]
  E0 --> E1{"computerUse && !computerUseApprovedForNextRun?<br/>SuperView.swift:87"}
  E1 -->|yes| E2["proposeComputerUseApproval R3<br/>AppModel.swift:335-354"]
  E2 --> E3["actionLog insert awaitingApproval<br/>title Allow computer use Hermes+CUA"]
  E3 --> E4["selectedTab=.actions · log Approve…<br/>SuperView.swift:89-91"]
  E4 --> E5["User ActionsView approve/reject"]
  E5 --> E6{"approveAction title contains computer use?<br/>AppModel.swift:595-605"}
  E6 -->|approve| E7["computerUseApprovedForNextRun=true<br/>selectedTab=.chat note"]
  E6 -->|reject| E8["flag=false cancelled<br/>AppModel.swift:630-638"]
  E7 --> E9["User returns Super + Run again OR Chat send"]
  E9 --> E0

  E1 -->|no / approved| E10["useCU = computerUse && approved; clear flag<br/>SuperView.swift:93-94"]
  E10 --> E11["POST /v1/super/hermes/chat<br/>prompt + computer_use<br/>SuperClient.swift:128-137"]
  E11 --> S_AUTH4{"auth"} --> S_HC["hermes_chat from JSON<br/>server.py:339-348"]
  S_HC --> SE_CHAT{"hermes_bin?<br/>super_engines.py:175-177"}
  SE_CHAT -->|no| E_FAIL["502 ok=false hermes_not_installed"]
  SE_CHAT -->|yes| SE_ARGS["hermes chat -Q -q prompt<br/>optional -m -t computer_use<br/>super_engines.py:179-203"]
  SE_ARGS --> SE_RUN["run_cmd timeout default 180<br/>super_engines.py:79-94"]
  SE_RUN --> E12["text strip session_id footer"]
  E12 --> E13["log=text; append ChatMessage Agent<br/>SuperView.swift:101-105"]
  E_FAIL --> E13e["log Agent error"]

  %% ── Toggles / route Chat ──
  T1["Toggle useHermesEngine saveSettings<br/>SuperView.swift:212-216"] --> APP["AppModel prefs<br/>AppModel.swift:142-143 · 280-281"]
  T2["Toggle hermesComputerUse disabled if !useHermes<br/>SuperView.swift:218-223"] --> APP
  T3["Use agent in Chat tab<br/>SuperView.swift:248-254"] --> T4["selectedIdentity=.hermes useHermesEngine=true selectedTab=.chat"]

  %% ── Cross-feature Chat hermes path (related) ──
  CH0["RuntimeManager send Chat path<br/>RuntimeManager.swift:109-130"] -.->|"same CU gate"| E2
  CH0 --> CH1["POST /v1/message SSE identity hermes<br/>server.py:369-397"]
  CH1 --> CH2["hermes_chat + fake stream deltas<br/>server.py:378-397"]

  %% ── Token origin ──
  RM0["RuntimeManager mint authToken<br/>RuntimeManager.swift:32-33"] --> RM1["appModel.runtimeAuthToken"]
  RM0 --> RM2["launchSidecar CONDUIT_SIDECAR_TOKEN + CONDUIT_BIN_DIR<br/>RuntimeManager.swift:46 · 238-244"]
  RM1 --> B1

  classDef ui fill:#e8f4ff,stroke:#336
  classDef bridge fill:#fff4e0,stroke:#864
  classDef side fill:#e8ffe8,stroke:#363
  classDef eng fill:#f5e8ff,stroke:#636
  classDef gate fill:#ffe8e8,stroke:#833
  class A0,A2,UI_INTRO,UI_J,UI_R,UI_RUN,UI_INST,C2 ui
  class B1,B2,B3,B4,C1,D1,E11,B_ALT bridge
  class S_H,S_AUTH,S_DF,S_INST,S_HC,CH1 side
  class SE_STAT,SE_H,SE_C,SE_D,SE_CHAT,SE_ARGS,SE_RUN,S_SQL eng
  class E1,E2,E6,S_AUTH gate
```

---

## Sequence summary (linear)

```
Rail .superApp
  → SuperView.task
    → SuperPanelModel.refresh(port, token)
      → SuperClient GET /health  [Bearer + X-Conduit-Token]
        → server auth → super_status() { hermes, cua, dayflow, vendor }
      → parse pills (hermesOK / cuaOK / dayflowOK)
      → SuperClient GET /v1/super/dayflow
        → dayflow_timeline RO SQLite → cards UI

  Optional: Install CUA
    → POST /v1/super/cua/install → install_cua_via_hermes → refresh

  Optional: Run agent once
    → if CU toggle && !approved:
         proposeComputerUseApproval (R3) → Actions tab
         approve → computerUseApprovedForNextRun=true (tab→Chat)
         re-run Super or Chat
    → POST /v1/super/hermes/chat {prompt, computer_use}
      → hermes chat -Q [-t computer_use]
      → log + ChatMessage [Agent]

  Related (F5): Chat with useHermesEngine / identity hermes
    → same CU gate → /v1/message SSE → hermes_chat chunked
```

---

## File:line index (critical nodes)

| Step | Location |
|------|----------|
| Tab mount SuperView | `RailRootView.swift:46-47` |
| SuperView struct | `SuperView.swift:112` |
| Auto refresh | `SuperView.swift:138` |
| refresh status | `SuperView.swift:26-54` |
| loadDayflow | `SuperView.swift:57-68` |
| installCUA | `SuperView.swift:71-83` |
| runHermes + CU gate | `SuperView.swift:86-109` |
| SuperClient actor | `SuperClient.swift:83` |
| Auth headers | `SuperClient.swift:100-104` |
| superStatus | `SuperClient.swift:106-116` |
| dayflowTimeline | `SuperClient.swift:118-120` |
| installCUA | `SuperClient.swift:123-125` |
| hermesChat | `SuperClient.swift:128-137` |
| Server super imports | `server.py:26-52` |
| Auth check | `server.py:238-254` |
| GET health + super nest | `server.py:265-278` |
| GET /v1/super/status | `server.py:309-310` |
| GET dayflow | `server.py:312-313` |
| GET cua / hermes | `server.py:315-319` |
| POST cua/install | `server.py:335-336` |
| POST hermes/chat | `server.py:339-348` |
| POST message hermes SSE | `server.py:369-397` |
| resolve_bin / ensure_path | `super_engines.py:50-68` |
| hermes_status | `super_engines.py:97-107` |
| cua_status | `super_engines.py:110-136` |
| install_cua_via_hermes | `super_engines.py:139-164` |
| hermes_chat | `super_engines.py:167-203` |
| dayflow_timeline | `super_engines.py:210-258` |
| super_status | `super_engines.py:261-285` |
| proposeComputerUseApproval | `AppModel.swift:335-354` |
| approve CU one-shot | `AppModel.swift:595-605` |
| Chat CU gate (related) | `RuntimeManager.swift:109-130` |
| Token mint | `RuntimeManager.swift:32-33` |

---

## Open risks / quirks

| Issue | Detail |
|-------|--------|
| Approve CU → Chat tab | Super “Run agent once” after approve requires user to leave Chat or re-open Super; Chat send path is the smoother post-approve path. |
| CU action kind | Uses `.openApp` placeholder kind + title string match for CU branch. |
| hermesChat HTTP 502 | Non-2xx throws; UI surfaces localizedDescription. |
| SuperClient.superStatus | Typed path unused by SuperView; health-only. |
| Dayflow not bundled app | Capture still external Dayflow; Conduit only reads DB. |

---

## Confidence

| Area | Score | Notes |
|------|-------|-------|
| UI → SuperClient HTTP | 0.95 | Direct calls |
| Sidecar route dispatch | 0.95 | server.py explicit |
| super_engines CLI/DB | 0.90 | subprocess + sqlite traced |
| CU approval UX | 0.88 | Crosses Actions; tab flip to Chat |
| Vendor binary behavior | 0.70 | External hermes/cua-driver/Dayflow |

**Overall: 0.92 high**
