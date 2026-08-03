# Assessment A — Design Review (Shell)

**Date:** 2026-08-03  
**Mode:** Operate (macOS product rail)  
**Target:** `Sources/Conduit/Shell/` (RailRootView, ChatView, WorkView, OnboardingView, ActionsView, SettingsView, SuperView, ConduitTheme, RailPanelController, MenuBarController)  
**Design language:** xAI-inspired near-black canvas, white pills, mono captions; SF Pro / SF Mono substitutes  
**Sources read:** `PRODUCT.md`, `DESIGN.md`, `brand.md`, all Shell SwiftUI files listed above  
**Scope note:** Design Review only. No detector run. Assessment B not consulted.

---

## Executive summary

The Shell has landed the **xAI monochrome system** at the token and component layer: near-black canvas (`#0A0A0A`), white primary pills, outline capsules, hairline cards, mono eyebrows, reduce-motion-aware press timing, and a companion-first tab split (Work / Chat / Actions primary; Settings / Advanced secondary). Safety is first-class via the approval banner and Actions audit surface.

The product still reads partly as an **engineered prototype**: type weights drift to semibold/bold against a weight-400 system; Work and Actions pack too many jobs into one scroll; white-on-canvas “link” actions lose affordance because `accent` is aliased to primary white; risk language (R2/R3) and Advanced engine labels (Hermes/CUA) outpace the calm companion voice.

| Dimension | Score |
|-----------|-------|
| **Nielsen total** | **25 / 40** |
| Design specificity (qualitative) | Strong tokens; uneven application |
| Cognitive load (qualitative) | Medium–high on Work / Actions |
| Emotional journey (qualitative) | Calm open → dense mid-task → mixed Advanced |

---

## Nielsen heuristics (0–4 each)

Scale: **0** fail · **1** major problem · **2** minor / systemic friction · **3** mostly good · **4** exemplary.

### 1. Visibility of system status — **3 / 4**

**What works**
- Header: `StatusDot` + uppercase mono status, active objective title, Work Mode chip, identity pill (`RailRootView`).
- Global approval banner when `pendingApprovals` non-empty (Approve / Reject always reachable).
- Chat: streaming row (“Thinking…”) + Stop via `SendIconButton`; key-missing banner routes to Settings.
- Super: engine readiness pills + status text; Settings runtime session/port/detail.
- Menu bar tooltip and menu status line refresh (~1s).

**Gaps**
- Tabs never show pending-approval or error badges; user must notice banner or open Actions.
- Banner surfaces only `pendingApprovals.first` — multi-queue depth is invisible.
- Status uses `rawValue.uppercased()`; when detail is technical, mono label alone is thin feedback.
- Super “busy” is `…` on Refresh, not a clear global busy state.

### 2. Match between system and the real world — **2 / 4**

**What works**
- Product voice in places: “Continue”, “Skip for now”, “Add a key…”, “Can't reach runtime — restart from Settings”, brand-aligned empty chat (“Ask about your work”).
- Work Mode, pause sensing, secure-field copy map to real Mac work.

**Gaps**
- Actions policy: “R2/R3”, “No R4” without plain-language risk ladder in UI.
- Plan rows: `owner.rawValue · riskClass.displayName` and “Plan rev N” read as internal model dumps.
- Super: Hermes / CUA / Dayflow / “agent harness” — Advanced is correctly secondary, but labels are vendor/stack language, not job language.
- Identity names (“Work Fast”, “Deep Work”) are product-good; onboarding still mixes “Gemini”, “OpenAI-compatible”, provider base URLs early.

### 3. User control and freedom — **3 / 4**

**What works**
- Onboarding: Back, Skip for now, Continue without key.
- Chat: Stop while streaming; draft preserved via chips → field.
- Approvals: Reject / Approve in banner and `ApprovalCard`; computer-use one-shot gate routes to Actions.
- Work: Exit Work Mode, Pause sensing, exclude app, abandon/complete objective menu.
- Rail: close + minimize-to-menu-bar; menu Show Rail (⌘⇧L), Settings (⌘,).

**Gaps**
- No obvious undo after Approve & run (rely on audit evidence only).
- Plan step status is a silent cycle through five states — easy to overshoot, hard to reverse intentionally.
- No Escape / cancel path documented for in-flight Super “Run agent once” beyond waiting on busy.
- Secondary tabs are icon-only (Settings, Advanced) — control exists, recognition cost higher.

### 4. Consistency and standards — **2 / 4**

**What works**
- `ConduitTheme` maps DESIGN.md colors, radii (card/field 8, pill 999), spacing 4-base, mono caption + tracking 1.2, min hit 44 on primary shared buttons.
- Shared `ConduitCard`, `ConduitPrimaryButton`, `ConduitSecondaryButton`, `ConduitField`, `ConduitEyebrow`, `SendIconButton`, `PressableScaleStyle` + reduce motion.
- Primary nav: companion Work/Chat/Actions segment; Advanced demoted (matches PRODUCT “Companion over cockpit”).

**Gaps**
- Brand / DESIGN: **weight 400 for emphasis via size/tracking** — Shell freely uses `.semibold`, `.bold`, `.weight(.bold)` (Work labels, metric chips, approval title “Approval needed” bold, Settings Ready badges).
- `ConduitTheme.accent` ≡ white primary → text “links” (Settings, Refresh, Open Accessibility, Open Actions) lose button grammar vs outline/filled pills.
- Chat bubbles: continuous corner **14** vs system card **8**.
- Mixed button systems: shared pills vs ad-hoc `.font(.semibold)` plain buttons vs small outline chips with uneven min heights.
- Panel `hasShadow = true` while design language is “no drop shadows; hairline elevation only” (window chrome vs in-content — still a brand edge case).

### 5. Error prevention — **3 / 4**

**What works**
- Secure field active: “content not captured.”
- `canChat` gates send; composer disabled while streaming.
- Computer use requires explicit approval proposal before run.
- Mail framed as draft-only in policy copy; Actions disabled while `isExecutingAction`.
- Onboarding can skip keys without trapping the user.

**Gaps**
- Plan step icon cycle is accidental-click prone (no confirm; five-state carousel).
- Runtime port Stepper changes value before Save — easy partial misconfig until Save/Restart.
- Destructive Abandon in menu is good (`role: .destructive`) but complete/abandon lack secondary confirm.
- Small outline actions in Actions compose lack strong “this will propose an action” preview before card appears (rely on approval later — good for R2/R3, weak for orientation).

### 6. Recognition rather than recall — **3 / 4**

**What works**
- Tab titles for primary jobs; Super intro “Daily work stays on Work and Chat.”
- Chat empty: objective-aware headline + three suggestion chips.
- Active objective + plan current step on Work; identity “Ready / No key” in Settings.
- Approval cards show Effect / Reversible / risk pill.

**Gaps**
- Work is a vertical stack of five+ concepts (Context, Work Mode, New objective, Active, Plan, Objectives) — user must remember scroll order and which card is “home.”
- Risk classes and engine names require prior knowledge.
- Menu bar approvals count is passive (disabled item), not a deep link into the approval UI.

### 7. Flexibility and efficiency of use — **2 / 4**

**What works**
- Menu bar toggle + keyboard show rail; settings shortcut.
- Suggestion chips, work-app chips, quick open actions, identity switch for next message.
- Chat `onSubmit` send; multi-line draft.

**Gaps**
- No keyboard tab switching, no global “focus composer” from other tabs.
- Power users get little density control (no collapse sections on Work, no compact mode).
- Super → Chat handoff (“Use agent in Chat tab”) is good; reverse path (Chat → why agent) is weak.
- `PressableScaleStyle` defined but primary buttons use `.plain` — efficiency of tactile feedback uneven.

### 8. Aesthetic and minimalist design — **2 / 4**

**What works**
- Near-black canvas, white/outline pills, mono eyebrows, no AI-purple rainbow (PRODUCT anti-references largely honored).
- Super labeled “Advanced / Optional engines” — not equal primary nav.
- Onboarding progress capsules + sparse welcome mark are on-brand sparse.

**Gaps**
- Work + Actions scrolls are **dense forms** (compose fields stacked, many section eyebrows) — competes with “calm UI that does not compete with the work app.”
- Header shows **two competing pills** (Work Mode outline + identity filled) plus status + title — crowded for a 400pt rail.
- Success green / danger red / sunset warning are necessary for safety but increase palette noise when overused on plan rows + metrics.
- Marketing-style feature rows on welcome use accentSoft tiles — fine once; elsewhere bold labels feel SaaS settings, not research-lab sparse.

### 9. Help users recognize, diagnose, and recover from errors — **3 / 4**

**What works**
- Runtime: Restart runtime, status detail, Super “Can't reach runtime — restart from Settings.”
- Work Mode `lastError` in-card.
- Chat missing-key path with Settings CTA.
- Audit rows show evidence + errorMessage selectable.
- Brand-aligned failure copy in Super refresh path.

**Gaps**
- Some logs still `String(describing: result)` / localizedDescription dumps in Super last output.
- Onboarding ready step can show raw `statusDetail` without a single recovery button when runtime is down.
- Failed actions in audit lack one-tap “Retry” or “Open related settings.”

### 10. Help and documentation — **2 / 4**

**What works**
- Actions “Safe execution” policy card; Settings Privacy card; field `help` strings on ConduitField; Super computer-use permission note.
- Empty states teach next step (objective, Dayflow, keys).

**Gaps**
- No progressive glossary for risk classes (R1–R4) despite product safety posture.
- No post-onboarding coach marks for Work Mode / approvals first success.
- “Show onboarding again” is debug-ish tertiary, not help center.
- Accessibility / Screen Recording explanation only inside Super, not when Work Mode needs AX.

**Heuristic total: 3+2+3+2+3+3+2+2+3+2 = 25 / 40**

---

## Design specificity

| Spec item (DESIGN / brand / PRODUCT) | Shell implementation | Verdict |
|--------------------------------------|----------------------|---------|
| Canvas `#0A0A0A`, soft/card/hairline, ink/body/mute | `ConduitTheme` exact SRGB mapping; panel background matches | **Pass** |
| White primary + outline pills as interactive vocabulary | Primary/Secondary buttons, tabs, chips; some plain text links | **Partial** |
| Cards 8pt, hairline, no content shadows | `ConduitCard` correct; chat bubbles 14pt; panel hasShadow | **Partial** |
| Mono uppercase tracked captions | `monoCaption` + `ConduitEyebrow`; used well on Actions/Settings headers | **Pass** |
| SF Pro / SF Mono substitutes, weight 400 | System fonts yes; weights often 600/700 | **Fail (type)** |
| Calm motion: press scale, reduce motion | Tokens + `reduceMotion()`; scroll anim gated; PressableScale underused | **Partial** |
| Companion over cockpit | Primary segment vs icon Advanced | **Pass** |
| Safety visible | Banner + ApprovalCard + policy | **Pass** |
| ~44pt primary targets | Shared buttons / send; several 32pt controls in banner & small actions | **Partial** |
| Color not sole status channel | Dot + mono text + labels | **Pass** |
| Voice: short verbs, no hype | Strong in onboarding/chat empty; weaker in Super/R-codes | **Partial** |

**Specificity score (narrative):** Token foundation is production-grade for an alpha monochrome system. Component application is **~70% consistent** — enough to read “xAI-dark,” not enough to feel locked as a single shape/type system under mid-task load.

---

## Cognitive load checklist

| Check | Result | Notes |
|-------|--------|-------|
| One primary job per screen | **Fail (Work, Actions)** | Work: context + tiling + create + plan + list. Actions: policy + queue + quick + compose + audit. |
| Progressive disclosure | **Partial** | Super demoted; compose could collapse; plan advanced meta always visible. |
| Decision density | **High on Actions approve** | Banner + card both ask Approve/Reject (good redundancy, double scan). |
| Jargon load | **Medium–high** | R2/R3/R4, Hermes, CUA, plan rev, riskClass. |
| Visual noise | **Medium** | Header chips + status; Work Mode catalog chips; metric chips. |
| Working memory | **Stressed** | Identity in header, keys in Settings, agent toggles in Super *and* Settings. |
| Empty → first success path | **Good (Chat, Onboarding)** | Skip keys; suggestion chips; create objective copy. |
| Error path length | **Acceptable** | Settings restart / Open Actions generally ≤2 hops. |
| Rail width (~360–400) | **Tight** | Multi-column forms (mail fields) and three-up engine pills compress. |
| Competing CTAs | **Watch** | Filled identity pill (non-button) vs real primary buttons. |

**Overall cognitive load:** **Medium–high** for Operate mode. Chrome is calm; **Work** and **Actions** content surfaces are still cockpit-like.

---

## Emotional journey

| Stage | Intended (PRODUCT) | Observed shell experience |
|-------|--------------------|---------------------------|
| First launch | Frictionless onboarding, focus + safety | **Positive:** sparse welcome, local-keys story, Skip, progress capsules. Connect step slightly form-heavy but skippable. |
| First chat | Control, stream + Stop | **Positive:** empty state + chips; key banner is clear. Type weight in messages is calm. |
| Mid-task reopen (menu bar) | Continuity, don’t compete with work app | **Mixed:** objective in header helps; opening Work forces re-parse of five cards. |
| First approval | Safety, control | **Strong:** banner + full card, risk pill, Reject equal weight. Sunset warning hand icon = correct gravity. |
| Work Mode | Focus | **Mixed:** clear value prop; AX prompt is necessary friction; chip row is playful, slightly tool-palette. |
| Advanced / computer use | Optional power | **Tense:** good demotion, but install/run/log feels lab console — risk of “dev product” identity if user wanders here early. |
| Error / runtime down | Recover, stay calm | **Mostly good** paths; occasional raw log undermines “engineered calm.” |

**Arc:** Onboarding and Chat support **focus + control**. Work/Actions mid-session risk **fatigue**. Advanced can spike **anxiety** if Hermes/CUA fail without plain recovery.

---

## Strengths (2–3)

1. **Tokenized monochrome system is real, not aspirational.** `ConduitTheme` + shared pill/card/field components encode DESIGN.md canvas, outline, mono eyebrows, and motion flags. The rail reads as a dark companion, not a ChatGPT clone or teal SaaS shell.

2. **Safety is structurally first-class.** Global approval banner, dual Approve/Reject affordances, Actions policy + audit evidence, computer-use one-shot consent, secure-field messaging, and Keychain privacy copy match PRODUCT emotional goals (safety, control).

3. **Companion-first IA.** Primary segment (Work / Chat / Actions) vs icon Settings/Advanced, Super intro copy, and onboarding “start with chat, grow into objectives” align with “Companion over cockpit” and reduce Super-first failure mode.

---

## Priority issues (P0–P3)

### P1 — Type weight and hierarchy violate the xAI weight-400 system
**Where:** WorkView labels, Settings identity rows/metrics, Onboarding connect titles, RailRoot approval “Approval needed” `.bold`, metric chips `.bold`, scattered `.semibold` buttons.  
**Why:** DESIGN.md: “Weight 400 for everything… size hierarchy do the emphasis work.” Brand: SF Pro 400–500. Bold reintroduces SaaS hierarchy and fights “research-lab sparse.”  
**Fix direction:** Cap UI at regular/medium; use size, mono eyebrows, and ink/body/mute for hierarchy. Reserve stronger weight only if required for a11y on tiny mono.

### P1 — Work tab is multi-job cockpit (cognitive overload)
**Where:** `WorkView` single ScrollView: Context → Work Mode → New objective → Active/Plan → Objectives.  
**Why:** PRODUCT: short sessions mid-task; “one home per job”; calm rail. Users reopening for “what’s next” must hunt the active plan among sensing controls.  
**Fix direction:** Default to **Active objective + next step + one secondary**; collapse Context/Work Mode/Create behind disclosure or a single “Environment” sheet. Keep Create empty-only or sticky compact field.

### P1 — Interactive affordance collapse (`accent` = white text links)
**Where:** Chat Settings link, Work Accessibility / exclude, Super Refresh, Settings toggles adjacent to plain accent buttons, etc.  
**Why:** Outline/filled pills are the interactive vocabulary; white body-colored text on canvas is not scannable as action under time pressure.  
**Fix direction:** Route all navigational/secondary actions through `ConduitSecondaryButton` or underline + mute, or a dedicated `link` token (body with outline chip), not bare white `accent` labels.

### P2 — Risk language (R2/R3/R4) without plain-language ladder
**Where:** Actions policy banner; plan step meta; observability “R3” chip.  
**Why:** Safety is visible only if understood. Jordan-type users cannot map codes to harm.  
**Fix direction:** “Needs your OK · external / hard to undo” style labels; keep R-codes as mono secondary.

### P2 — Hit targets and radius inconsistencies under brand a11y bar
**Where:** Approval banner buttons `minHeight: 32`; Actions `smallAction` vertical padding ~7; chat bubble radius 14; secondary icon tabs 36×36 (close to 44 with frame).  
**Why:** PRODUCT ~44pt primary; design cards 8pt; inconsistent chrome reads unfinished.  
**Fix direction:** 44pt for Approve/Reject and compose actions; unify radii (bubbles 8 or documented exception).

### P3 — Super / Settings dual toggles for Hermes computer-use
**Where:** SuperView toggles + SettingsView same flags.  
**Why:** Split-brain config increases recall load and accidental agent enablement.  
**Fix direction:** Single source UI (Settings summary + Super “open settings” or Super-only advanced).

---

## Personas — red flags

### Alex — multi-app power user, many short sessions
- **Need:** Resume objective, ask, approve, dismiss rail.  
- **Green:** Header objective, chat suggestions, menu bar toggle, Stop streaming, Work Mode chips.  
- **Red flags:** Work scroll tax every open; no pending badge on Actions tab; no keyboard tab jump; plan step cycle mis-taps under speed.  
- **Risk:** Abandons Work tab, lives in Chat only → objectives rot.

### Jordan — privacy- and control-first
- **Need:** Know what is captured, what runs, what leaves the machine.  
- **Green:** Keychain privacy card, pause sensing, exclude app, secure field, approval required, mail draft-only copy, computer-use explicit approve.  
- **Red flags:** R2/R3 jargon; Super install/driver without plain “what permissions”; statusDetail technical; identity filled pill looks like always-on network.  
- **Risk:** Leaves sensing paused forever or never enables AX → companion half-blind.

### Sam — occasional user, low AI literacy
- **Need:** Obvious next step, few choices, no stack names.  
- **Green:** Onboarding skip, “You’re in”, empty chat “Add a key in Settings”, Advanced demoted.  
- **Red flags:** Icon-only Settings/Advanced (mystery meat); Super engines if opened from curiosity; dual Hermes toggles; compose Actions form looks like developer console.  
- **Risk:** Finishes onboarding without key, cannot find Settings icon, assumes product is broken.

---

## Heuristic scorecard (quick reference)

| # | Heuristic | Score |
|---|-----------|------:|
| 1 | Visibility of system status | 3 |
| 2 | Match system / real world | 2 |
| 3 | User control and freedom | 3 |
| 4 | Consistency and standards | 2 |
| 5 | Error prevention | 3 |
| 6 | Recognition rather than recall | 3 |
| 7 | Flexibility and efficiency | 2 |
| 8 | Aesthetic and minimalist design | 2 |
| 9 | Error recognition and recovery | 3 |
| 10 | Help and documentation | 2 |
| | **Total** | **25 / 40** |

---

## Recommended design focus (post-review, non-binding)

1. Normalize type to brand weights; reassert pill-only interactive grammar.  
2. Restructure Work for mid-task resume (active plan first).  
3. Plain-language risk + tighter Actions progressive disclosure.  
4. Badge pending approvals on Actions tab; deepen multi-approval queue UX.  
5. Keep Super optional; single config surface for agent/computer-use.

---

## Files reviewed

- `/Users/harshabalakrishnan/Documents/Projects/Conduit/PRODUCT.md`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/DESIGN.md`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/brand.md`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/ConduitTheme.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/RailRootView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/ChatView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/WorkView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/OnboardingView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/ActionsView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/SettingsView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/SuperView.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/RailPanelController.swift`
- `/Users/harshabalakrishnan/Documents/Projects/Conduit/Sources/Conduit/Shell/MenuBarController.swift`

---

*End of Assessment A (Design Review only).*
