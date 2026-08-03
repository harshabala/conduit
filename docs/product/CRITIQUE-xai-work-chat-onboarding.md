# Critique: Conduit shell vs xAI design language

**Scope:** Work, Chat, Onboarding, Rail chrome (header/tabs)  
**Sources:** `DESIGN.md` (xAI), `PRODUCT.md` (product register), `Sources/Conduit/Shell/{ConduitTheme,WorkView,ChatView,OnboardingView,RailRootView}.swift`  
**Date:** 2026-08-03  

**Note on product conflict:** `PRODUCT.md` still specifies a teal brand identity and AA contrast against teal accents. This critique scores **only** against `DESIGN.md` (xAI near-black / white-pill language). PRODUCT.md should be amended if the xAI remint is intentional.

---

## Surface scores (0–20)

| Surface | Score | One-line |
|--------|------:|----------|
| **Work** | **6** | Dense multi-card stack; teal status/links/chips; no mono eyebrows; functional but SaaS-admin, not engineered-sparse |
| **Chat** | **8** | Calmest surface; still teal empty state + accent send + teal focus; bubbles ok; missing outline-pill vocabulary |
| **Onboarding** | **5** | Teal progress + teal primary fill + marketing feature rows; closest to “product launch” chrome |
| **Rail chrome** | **5** | Teal mark, teal identity capsule, multi-semantic chips (green Work Mode), shadow on tab selection |

**Overall: 6 / 20** (mean of surfaces; theme tokens drag every screen).

---

## What DESIGN.md requires (rubric)

| Principle | Target |
|-----------|--------|
| Canvas | Near-black only `#0a0a0a`; soft `#1a1c20`; card `#191919`; hairline `#212327` |
| Ink | White `#ffffff`, body `#dadbdf`, mute `#7d8187` |
| Interactive | White filled pill **or** 1px white-translucent outline pill (`radius 9999`) — almost never filled color CTAs |
| Brand color | **No teal**; no multi-color marketing chrome; optional `#ff7a17` sparingly |
| Type | Geometric sans weight **400**; mono **UPPERCASE** tracked eyebrows/meta |
| Elevation | Flat + hairline only — **no shadows** |
| Cards | Sparse, `radius 8`, hairline, no stacked admin density |
| Mode | Dark-canvas only (no light dual-theme as brand surface) |

---

## 1. ConduitTheme — token audit (root cause)

File: `Sources/Conduit/Shell/ConduitTheme.swift`

### Current dark values (approx)

| Token | Current (dark) | Hex ≈ | xAI target | Delta |
|-------|----------------|-------|------------|-------|
| `bg` | 0.047, 0.051, 0.063 | `#0C0D10` | `#0a0a0a` canvas | Slight blue lift |
| `bgElevated` | 0.086, 0.094, 0.114 | `#16181D` | `#191919` card | Wrong role; bluer |
| `bgMuted` | 0.118, 0.129, 0.157 | `#1E2130` | `#1a1c20` soft | Too blue/purple-gray |
| `accent` | 0.176, 0.831, 0.749 | **`#2DD4BF` teal** | White primary / rare sunset | **P0 brand break** |
| `accent` light | 0.051, 0.580, 0.533 | `#0D9488` | (no light brand) | Light mode + teal |
| `border` | system separator @ 0.55 | variable | `#212327` hairline | Unstable |
| `fg` / secondary / tertiary | system label colors | adaptive | `#ffffff` / `#dadbdf` / `#7d8187` | Close in dark; not exact |
| `userBubble` | teal @ 0.14 | tinted | white @ ~0.08 or card | Teal wash |
| `radiusCard` | **12** | — | **8** (`rounded.sm`) | Soft “app” not lab |
| `radiusField` | **10** | — | **8** inputs; **9999** buttons | Wrong shape system |
| `shadowSoft` | label @ 0.12 | — | **none** | Elevation anti-pattern |
| Primary button | filled **teal** rect | — | white fill + near-black ink **pill** | Shape + color |
| Secondary button | muted fill rect | — | outline hairline/translucent **pill** | Shape + treatment |

### Exact token remaps (teal → xAI)

Replace / add in `ConduitTheme` (dark-first; drop or ignore light brand path for shell):

```swift
// Surfaces
bg            → #0a0a0a   // canvas
bgSoft        → #1a1c20   // canvas-soft (rename from bgMuted role)
bgCard        → #191919   // canvas-card (rename/repurpose bgElevated)
bgMid         → #363a3f   // nested / code-like
hairline      → #212327   // replace border

// Ink
fg            → #ffffff   // ink
fgSecondary   → #dadbdf   // body
fgTertiary    → #7d8187   // mute / body-mid
onPrimary     → #0a0a0a   // text on white pill

// Interactive (kill teal)
accent        → #ffffff   // primary interactive ink/fill
// DELETE accent as brand color, OR:
// accentBrand  → #ff7a17 only for rare “attention” (approval urgency optional)
// accentSoft   → white.opacity(0.08)  // was accent.opacity(0.12) teal wash

// Bubbles
userBubble      → Color.white.opacity(0.10)   // was accent.opacity(0.14)
assistantBubble → Color.white.opacity(0.04)  // or #191919
systemBubble    → Color.white.opacity(0.06)  // was orange wash; keep warning only for true system alerts

// Semantic (retain, but never as marketing chrome)
success / warning / danger → system ok for status dots only; do not tint headers/identity

// Radius
radiusCard  → 8
radiusField → 8
radiusPill  → 9999   // NEW — all CTAs, chips, tab pills, send if reshaped

// Elevation
// REMOVE shadowSoft usage on tabs/cards
```

**Hex table for implementers**

| Old token | Old value | New token | New value |
|-----------|-----------|-----------|-----------|
| `accent` (dark) | `#2DD4BF` | `primary` / white fill | `#ffffff` |
| `accent` (light) | `#0D9488` | *(remove shell light brand)* | — |
| `accentSoft` | teal 12% | `surfaceHover` | `white @ 0.08` or `#1a1c20` |
| `bg` | `#0C0D10` | `canvas` | `#0a0a0a` |
| `bgElevated` | `#16181D` | `canvasCard` | `#191919` |
| `bgMuted` | `#1E2130` | `canvasSoft` | `#1a1c20` |
| `border` | separator | `hairline` | `#212327` |
| outline border runtime | n/a | `pillOutline` | `white @ 0.25` (DESIGN: translucent white) |
| sunset (optional) | n/a | `accentSunset` | `#ff7a17` |

---

## 2. Findings by severity

### P0 — brand / shape system broken

1. **Teal is the interactive brand color everywhere**  
   `ConduitTheme.accent = #2DD4BF` drives primary buttons, focus rings, links, icons, identity capsule, secondary tabs, plan status, selected chips.  
   **DESIGN:** primary interactive is white (fill or outline), not a brand teal.  
   Files: `ConduitTheme.swift:30–36`, all four surfaces.

2. **Primary CTA is teal filled rounded-rect, not white pill**  
   `ConduitPrimaryButton` uses `background(accent)`, `radiusField` 10, semibold 13.  
   **DESIGN:** `button-primary` = white fill, `#0a0a0a` ink, `rounded.pill` 9999, weight 400.  
   File: `ConduitTheme.swift:139–177`. Used in Work create + Onboarding footer.

3. **Secondary CTA is solid muted fill, not outline pill**  
   `ConduitSecondaryButton` fills `bgMuted` with rect radius 10.  
   **DESIGN:** outline-on-dark pill, 1px hairline / white@0.25, transparent bg.  
   File: `ConduitTheme.swift:179–198`.

4. **Light-mode dual theme on shell canvas**  
   `bg` / `bgElevated` / `accent` all branch aqua vs darkAqua.  
   **DESIGN:** dark-canvas only; no light-mode brand counterpart.  
   File: `ConduitTheme.swift:8–34`.

5. **Rail mark + identity use teal marketing chrome**  
   Logo square filled `accentSoft` + bolt in `accent`; identity capsule `accent` on `accentSoft`.  
   **DESIGN:** white ink, no multi-color chrome; optional monochrome mark.  
   File: `RailRootView.swift:105–153`.

6. **Tab selection uses soft shadow elevation**  
   Selected primary tab: `shadow(color: shadowSoft, radius: 2, y: 1)`.  
   **DESIGN:** hairline only; no drop shadows.  
   File: `RailRootView.swift:194–196`.

7. **Send control is filled teal circle**  
   `SendIconButton` fill `accent` / white icon.  
   **DESIGN:** white fill pill (or outline pill); if circular, still white/on-dark, not teal.  
   File: `ConduitTheme.swift:241–273`; `ChatView.swift:184–189`.

### P1 — structure / type / density

8. **No mono uppercase caption system**  
   Section labels use `.semibold` SF at 12pt (e.g. “Context”, “Work Mode”, “Plan”, “New objective”).  
   **DESIGN:** `caption-mono` UPPERCASE + ~1.2–1.4 tracking for eyebrows/meta.  
   Files: `WorkView.swift` throughout; `ChatView` role labels partially OK (uppercase + tracking 0.4 but not mono).

9. **Weight hierarchy is semibold/bold, not 400**  
   Headers, buttons, chips, status use `.semibold` / `.bold`.  
   **DESIGN:** weight 400; size + tracking do emphasis.  
   All surfaces; worst: `RailRootView` Work Mode `.bold` 10pt, approval Approve `.bold`.

10. **Card radius 12 + dense card stack on Work**  
    Six+ `ConduitCard` blocks (context, work mode, create, active, plan, empty, recent).  
    **DESIGN:** sparse cards, radius 8, hairline; avoid dense SaaS admin nesting.  
    File: `WorkView.swift:10–28`, `ConduitTheme.swift:56,108–121`.

11. **Focus rings use teal**  
    `ConduitField` / chat composer stroke `accent.opacity(0.45–0.55)`.  
    **DESIGN:** white/hairline focus; no teal.  
    Files: `ConduitTheme.swift:226–228`, `ChatView.swift:173–175`.

12. **Onboarding progress = teal fill capsules**  
    Progress bar fills with `accent`.  
    **DESIGN:** white / mute hairline segments.  
    File: `OnboardingView.swift:47–58`.

13. **Onboarding feature rows = marketing card chrome + teal icon tiles**  
    Three elevated cards with accent icon wells — “launch site” not companion.  
    File: `OnboardingView.swift:87–91,247–270`.

14. **Approval banner multi-color chrome**  
    Warning wash + danger Reject + **accent Approve** + bold type.  
    Prefer outline white Approve + muted Reject; sunset only if risk is critical.  
    File: `RailRootView.swift:64–101`.

### P2 — polish / consistency

15. **Chat empty state hero icon** — teal circle + bubble (`ChatView.swift:38–45`). Use white outline or soft white well.

16. **User message bubbles** — teal tint (`userBubble`); remap to white@~0.1.

17. **Work app chips** — selected state teal fill/stroke (`WorkView.swift:166–171`); use white outline pill / white@0.08 fill.

18. **Recent objective active border** — teal stroke (`WorkView.swift:365–368`); white hairline / white@0.25.

19. **Plan step in-progress** — `accent` color (`WorkView.swift:325`); white or mute, not teal.

20. **Composer field radius 10** vs cards 12 vs bubbles 14 — unify to 8 cards/fields; pills for actions only.

21. **PRODUCT.md teal language** still documents brand teal — update register when reminting to avoid dual sources of truth.

22. **System orange/green** on Work Mode pill + status ok for semantics, but header “Work Mode” success capsule is multi-color marketing; demote to mute outline + mono label.

---

## 3. Per-surface notes

### Work — 6/20

**Strengths:** Clear job structure (context → mode → objective → plan); short verbs; secure-field copy aligns with PRODUCT safety.

**Against DESIGN:**
- Every interactive affordance is teal (AX link, exclude app, chips, create CTA, plan Add, checkmarks).
- Nested cards + horizontal chip scroller reads as settings admin, not sparse lab UI.
- Labels are product-UI semibold, not mono eyebrows (`CONTEXT`, `WORK MODE`, `PLAN`).
- `ConduitPrimaryButton` “Create & resume” is the wrong shape language for the only hard CTA on the page.

### Chat — 8/20

**Strengths:** Quiet empty state copy; suggestion chips already outline-ish capsules; role labels uppercase + tracking; streaming “Thinking…” muted; reduced-motion aware scroll.

**Against DESIGN:**
- Empty-state glyph and send button reintroduce teal brand.
- Focus ring teal; user bubble teal wash.
- Send is filled circle (chat-clone pattern PRODUCT anti-ref warns about) rather than white/outline pill.
- No mono meta for streaming / provider line.

### Onboarding — 5/20

**Strengths:** Skip path, local-keys messaging, step a11y label, short copy matches PRODUCT voice.

**Against DESIGN:**
- Highest teal density (progress, icons, picker selection, primary Continue).
- Display titles `.semibold` 20–22 with mild tracking; should be regular weight + stronger negative tracking for display-xs/sm feel.
- Feature rows are three marketing cards — PRODUCT anti-ref: hype chrome / dense cards.
- Ready step success-green hero mark is multi-color celebration; prefer white check on canvas.

### Rail chrome — 5/20

**Strengths:** Work/Chat primary vs Settings/Super secondary demotion matches PRODUCT “companion over cockpit.”

**Against DESIGN:**
- Teal logo well + teal identity capsule = brand mark language.
- Tab bar: rounded 10 group + shadow selected chip (elevation).
- Secondary icon tabs: selected `accent` + `accentSoft` + accent stroke.
- Work Mode green capsule + identity teal capsule = multi-color chrome in 36px header.
- Divider uses theme border (ok-ish) but header bg is translucent `bg.opacity(0.92)` — fine if canvas is true near-black.

---

## 4. Top 10 concrete UI changes

1. **Remap `ConduitTheme.accent` off teal** — set interactive primary to white; introduce `pillOutline = white@0.25`, `hairline = #212327`, canvas trio `#0a0a0a / #1a1c20 / #191919`. (`ConduitTheme.swift`)

2. **Rewrite `ConduitPrimaryButton`** — white fill, `#0a0a0a` label, `Capsule()` / radius 9999, font weight `.regular` 14, no teal. (`ConduitTheme.swift`)

3. **Rewrite `ConduitSecondaryButton`** — clear/canvas bg, white label, 1px `white@0.25` or hairline stroke, pill radius. (`ConduitTheme.swift`)

4. **Kill tab shadow; selected tab = white hairline or soft white fill on canvas-soft.** (`RailRootView.swift:191–197`)

5. **Monochrome rail mark** — white bolt or hairline square; identity capsule as outline pill with white/mute text (not teal fill). (`RailRootView.swift:105–153`)

6. **Send control** — white filled circle/pill when enabled; stop remains danger or outline; never teal. (`ConduitTheme.swift` `SendIconButton`)

7. **Eyebrow type helper** — e.g. `.font(.system(size: 11, design: .monospaced)).textCase(.uppercase).tracking(1.2).foregroundStyle(ink)` for Work section titles and Chat meta. (`WorkView`, `ChatView`)

8. **Work density pass** — merge context + pause into one flat section; reduce card count; radius 8; hairline only; app chips as outline pills. (`WorkView.swift`)

9. **Onboarding remint** — progress white/mute; drop teal icon tiles; feature list as simple rows on canvas (no three elevated cards); primary Continue = white pill. (`OnboardingView.swift`)

10. **Focus + selection borders** — replace `accent.opacity(...)` strokes with `white@0.25` or hairline; optional sunset only on high-risk approval Approve if PRODUCT wants urgency. (`ConduitField`, `ChatView` composer, identity picker, objective rows)

---

## 5. Score justification (quick)

| Surface | Points lost (main) |
|---------|-------------------|
| Work 6 | −6 teal CTA/chips/links; −4 card density/radius; −2 no mono eyebrows; −2 weight/bold hierarchy |
| Chat 8 | −5 teal empty+send+focus+bubble; −3 not outline-pill system; −2 type weight; +3 calm layout/copy |
| Onboarding 5 | −7 teal progress/CTA/icons/selection; −4 marketing feature cards; −2 display weight; −2 multi-color ready |
| Rail 5 | −6 teal mark/identity/tabs; −4 shadow + multi-color chips; −3 non-pill selected chrome; −2 bold status |

---

## 6. Suggested implementation order

1. Token remap in `ConduitTheme` (unlocks all surfaces).  
2. Button + field + send primitives.  
3. `RailRootView` header/tabs.  
4. Onboarding (highest marketing residue).  
5. Work density + eyebrows.  
6. Chat empty/send/bubbles polish.  
7. Align `PRODUCT.md` brand paragraph with DESIGN.md (drop “Teal identity”).

---

## Appendix — file index

| File | Role |
|------|------|
| `Sources/Conduit/Shell/ConduitTheme.swift` | Tokens, cards, primary/secondary buttons, field, send |
| `Sources/Conduit/Shell/WorkView.swift` | Work surface |
| `Sources/Conduit/Shell/ChatView.swift` | Chat surface + bubbles |
| `Sources/Conduit/Shell/OnboardingView.swift` | Onboarding steps |
| `Sources/Conduit/Shell/RailRootView.swift` | Header, approval banner, tabs |
| `DESIGN.md` | xAI target language |
| `PRODUCT.md` | Product register (teal conflict) |
