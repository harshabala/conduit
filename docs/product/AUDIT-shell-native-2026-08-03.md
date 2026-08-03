# Conduit Shell — Native Technical Audit

**Command:** `$impeccable audit.native`  
**Date:** 2026-08-03  
**Project:** `/Users/harshabalakrishnan/Documents/Projects/Conduit`  
**Target:** `Sources/Conduit/Shell/**` (+ skim `AppDelegate.swift`, `RailPanelController.swift`)  
**Platform:** macOS agent app (LSUIElement floating rail) — scored against native checklist in `audit.native.md` / `ios.md` HIG patterns adapted to AppKit/SwiftUI macOS  
**Mode:** Evaluate only — **no fixes implemented**

---

## Audit Health Score

| # | Dimension | Score | Key Finding |
|---|-----------|-------|-------------|
| 1 | Accessibility | **2** | Labels on primary chrome; many secondary controls unlabeled; 32–36pt targets; fixed type sizes |
| 2 | Performance | **3** | Chat `LazyVStack` + streaming scroll OK; menu rebuild 1Hz; other lists eager |
| 3 | Appearance & Theming | **3** | `ConduitTheme` tokens + dark-first x.ai; minor hard-coded panel RGB / radii |
| 4 | Platform Conformance | **3** | LSUIElement rail, SF Symbols, native Toggle/Menu; custom pill chrome intentional |
| 5 | Adaptivity | **2** | Resizable ≥360pt, height from screen; still one-column ~400pt rail, no keyboard inset / Dynamic Type |
| **Total** | | **13/20** | **Acceptable** |

**Rating bands:** 18–20 Excellent · 14–17 Good · **10–13 Acceptable** · 6–9 Poor · 0–5 Critical

---

## Platform Conformance Verdict

**Pass with caveats — reads as a native macOS agent rail, not a web port.**

Evidence it is native:
- `LSUIElement` agent (`Sources/Conduit/Resources/Info.plist`)
- Floating `NSPanel` / `ConduitRailPanel` with traffic lights; yellow minimize → hide to menu bar (`RailPanelController.swift`)
- Menu bar extra with SF Symbol template image + standard shortcuts (`MenuBarController.swift`)
- System controls where they matter: `Toggle` + `.switch`, `Stepper`, `Menu`, `SecureField`, `ProgressView`
- Icons exclusively SF Symbols
- Forced dark Aqua chrome aligned with product (not a broken half-light theme)

Caveats (not “web slop,” but HIG friction):
- Fully custom segmented tab bar and pill buttons (`.buttonStyle(.plain)`) instead of `Picker` / system segmented control — justified by x.ai brand, still off-HIG
- Dense custom hit areas often under 44pt
- No system text styles / Dynamic Type
- Zoom traffic light exposed without a meaningful “zoom to ideal rail size” behavior

**Verdict:** Fluent Mac users will recognize an agent utility. VoiceOver and pointer precision users will hit gaps before visual users do.

---

## Executive Summary

- **Audit Health Score: 13/20 (Acceptable)**
- **Issues:** **0 P0** · **7 P1** · **8 P2** · **4 P3** (≈19 actionable items)
- **Top critical issues:**
  1. Sub-44pt hit targets on tabs, chips, approval banner, plan steps
  2. `ConduitField` / many text fields have empty placeholders — weak VoiceOver names
  3. Widespread missing `accessibilityLabel` / traits on secondary actions
  4. Fixed `Font.system(size:)` — no accessibility text scaling
  5. Single-column ~400pt rail with no keyboard/composer inset strategy
- **Recommended next steps:** `$impeccable harden` (a11y labels + form association) → `$impeccable layout` (44pt targets) → `$impeccable typeset` (scalable type) → `$impeccable adapt` (rail size / keyboard) → `$impeccable optimize` (menu timer, lazy lists) → `$impeccable polish`

---

## Detailed Findings by Severity

### P1 Major

#### [P1] Hit targets under 44pt on primary navigation and safety controls
- **Location:**
  - `Sources/Conduit/Shell/RailRootView.swift` — primary tabs `minHeight: 32` (~L196); secondary icon tabs `36×36` (~L220); Approve/Reject banner `minHeight: 32` (~L87–100)
  - `Sources/Conduit/Shell/WorkView.swift` — work app chips `padding.vertical: 7` (~L165); plan step icon buttons (~L282–288)
  - `Sources/Conduit/Shell/ActionsView.swift` — `smallAction` vertical padding 7 (~L197–205); `flowButton` vertical 6 (~L191)
  - `Sources/Conduit/Shell/ChatView.swift` — suggestion chips vertical 8 (~L89–90)
- **Category:** Accessibility / Platform Conformance
- **Impact:** Mis-taps on Approve vs Reject and cramped tab switching; fails PRODUCT.md “~44pt primary controls” and HIG 44×44 minimum.
- **Guideline:** Apple HIG — minimum 44×44 pt touch/pointer targets.
- **Recommendation:** Enforce `ConduitTheme.minHitTarget` (already 44) on all interactive chrome; expand contentShape / padding without changing visual density via invisible hit expansion where needed.
- **Suggested command:** `$impeccable layout`

#### [P1] Form fields lack associated accessibility names
- **Location:** `Sources/Conduit/Shell/ConduitTheme.swift` — `ConduitField` uses `SecureField("", text:)` / `TextField("", text:)` with empty prompt (~L241–244); visible title is a separate `Text`, not wired as accessibility label.
- **Also:** `ChatView` message field has `.accessibilityLabel("Message")` (~L186) — good pattern not applied to fields; Work plan `TextField("Add step…")` (~L261); Super/Settings reuse `ConduitField`.
- **Category:** Accessibility
- **Impact:** VoiceOver may announce bare “secure text field” for API keys during onboarding/settings — high friction for completing connect flow.
- **Guideline:** Accessibility — labeled form controls; associate label with control.
- **Recommendation:** `.accessibilityLabel(title)` (and optional hint from `help`) on the field Group; ensure secure fields announce purpose.
- **Suggested command:** `$impeccable harden`

#### [P1] Secondary interactive controls missing accessibility labels / state
- **Location:**
  - `WorkView.swift` — `workAppChip` (~L154–174), plan cycle button only `.help("Cycle status")` (~L289), objective resume rows (~L340–371), exclusion toggle (~L96–109)
  - `ActionsView.swift` — `flowButton`, `smallAction` (~L179–208)
  - `ChatView.swift` — `suggestionChip` (~L81–96)
  - `SuperView.swift` — Refresh / text links (~L160–166, L247–257, L269–279)
  - `SettingsView.swift` — identity picker rows (~L112–133)
- **Category:** Accessibility
- **Impact:** VoiceOver users get incomplete action inventory; selected Work Mode app / identity may not announce state.
- **Guideline:** Interactive elements need labels, roles, and selected state.
- **Recommendation:** Add `.accessibilityLabel` / `.accessibilityAddTraits` (selected) consistently; prefer traits over color-only selection.
- **Suggested command:** `$impeccable harden`

#### [P1] Fixed point sizes — no Dynamic Type / larger accessibility text
- **Location:** All Shell views — pervasive `.font(.system(size: N))` (e.g. 9–14pt captions and body). Theme exposes only `monoCaption(size:)` with fixed sizes.
- **Category:** Accessibility / Adaptivity
- **Impact:** Users with larger text settings get no scale-up; 9–10pt mono captions remain tiny.
- **Guideline:** Prefer system text styles / relative sizing on macOS where feasible.
- **Recommendation:** Map body/UI to semantic sizes or `@ScaledMetric`; keep mono eyebrows intentionally small but ensure body ≥11pt scaled.
- **Suggested command:** `$impeccable typeset`

#### [P1] Header / status context not exposed as an accessibility summary
- **Location:** `RailRootView.swift` header (~L111–167) — `StatusDot` is `.accessibilityHidden` (theme) but status text is separate; Work Mode badge and identity pill are decorative-only for AT.
- **Category:** Accessibility
- **Impact:** Runtime status and active objective title may be harder to discover as a single “status” region.
- **Guideline:** Status should be available as text (color is not the only channel — partially met via rawValue text).
- **Recommendation:** Combine header status into one `.accessibilityElement` with label like “Status ready, objective …, identity Work Fast”.
- **Suggested command:** `$impeccable harden`

#### [P1] Fixed ~400pt single-column rail; limited size-class behavior
- **Location:** `RailPanelController.swift` — default width 400, min 360×520 (~L72–90, L102–109); all tab content assumes one narrow column.
- **Category:** Adaptivity
- **Impact:** Product is intentionally a quiet side-rail (acceptable product-wise) but audit flags no multi-width layouts, no Stage Manager / multi-display reposition, cramped min width for Settings compose + dual buttons.
- **Guideline:** Layouts should remain usable at min size and across displays.
- **Recommendation:** Document intentional constraints; still fix min-height overflow (onboarding already scrolls), stack dual CTAs, clamp max width if ever wider, reposition on screen change.
- **Suggested command:** `$impeccable adapt`

#### [P1] No keyboard avoidance for bottom composer / focused fields
- **Location:** `ChatView.swift` composer pinned below messages (~L145–198); other forms in `ScrollView` without `scrollDismissesKeyboard` / focus scroll-into-view guarantees on short panels.
- **Category:** Adaptivity / Accessibility
- **Impact:** On short panel heights (~520 min), focusing Message or Settings fields can leave caret/context awkward; macOS software keyboard is rare but hardware focus + panel clipping still matters.
- **Guideline:** Focused fields should remain visible.
- **Recommendation:** `ScrollViewReader` scroll-to-focused field; ensure chat list + composer split keeps composer always visible (already structural — verify at min height).
- **Suggested command:** `$impeccable adapt`

---

### P2 Minor

#### [P2] Menu bar rebuilds every second on a timer
- **Location:** `MenuBarController.swift` ~L29–31 — `Timer.scheduledTimer(withTimeInterval: 1.0)` → `rebuildMenu()`
- **Category:** Performance
- **Impact:** Unnecessary main-thread work and menu recreation even when status unchanged.
- **Recommendation:** Observe `AppModel` publishers / status changes only; debounce.
- **Suggested command:** `$impeccable optimize`

#### [P2] Non-lazy vertical lists outside Chat
- **Location:**
  - `WorkView.swift` — plan steps + objectives in `ScrollView`/`VStack`/`ForEach` (~L11–27, L257–259, L339)
  - `ActionsView.swift` — audit log `ForEach` prefix 30 (~L126–128)
  - `SuperView.swift` — Dayflow cards prefix 6 (~L296)
- **Category:** Performance
- **Impact:** Low today (capped lists); will jank if logs/objectives grow without Lazy stacks.
- **Recommendation:** Prefer `LazyVStack` for audit log and objectives when unbounded.
- **Suggested command:** `$impeccable optimize`

#### [P2] Streaming scroll animates on every token update
- **Location:** `ChatView.swift` ~L121–126, L130–140 — `onChange` of last message content → `scrollToEnd` with animation
- **Category:** Performance / Accessibility
- **Impact:** Potential scroll jank during long streams; Reduce Motion disables animation (good) but still frequent layout.
- **Recommendation:** Throttle scroll-to-bottom while streaming (e.g. 100–150ms).
- **Suggested command:** `$impeccable optimize`

#### [P2] Panel background hard-codes canvas RGB
- **Location:** `RailPanelController.swift` ~L86–87 — `NSColor(srgbRed: 0.039, ...)` duplicates `ConduitTheme.canvas`
- **Category:** Appearance & Theming
- **Impact:** Theme drift if canvas token changes.
- **Recommendation:** Share NSColor from theme helper.
- **Suggested command:** `$impeccable document` (token sync) or fix under polish

#### [P2] Inconsistent corner radii vs theme
- **Location:** `WorkView.swift` objective rows `cornerRadius: 10` (~L362); chat bubbles `14` (`ChatView.swift` ~L223); theme `radiusCard = 8`
- **Category:** Appearance & Theming
- **Impact:** Subtle system inconsistency vs x.ai 8px cards.
- **Recommendation:** Use `ConduitTheme.radiusCard` / documented bubble radius token.
- **Suggested command:** `$impeccable layout`

#### [P2] Mute / tertiary text contrast at small sizes
- **Location:** `ConduitTheme.mute` ≈ `#7d8187` on `#0a0a0a`; used at 9–11pt mono captions (`SettingsView` metric labels 9pt ~L178; header mono 10pt)
- **Category:** Accessibility / Appearance
- **Impact:** May fail WCAG AA for small text (~4.5:1 borderline depending on measurement); larger body/ink is fine.
- **Recommendation:** Lighten mute for ≤11pt or bump caption size; keep body `#dadbdf`.
- **Suggested command:** `$impeccable colorize` or `$impeccable typeset`

#### [P2] Custom plain buttons omit focus ring / keyboard discoverability
- **Location:** Widespread `.buttonStyle(.plain)` without focus ring styling; `PressableScaleStyle` defined but unused by primary/secondary buttons.
- **Category:** Accessibility / Platform Conformance
- **Impact:** Full Keyboard Access users get weaker focus visibility on custom pills.
- **Recommendation:** Add focus ring using `focused` / `focusable` styles with `ConduitTheme.outline`.
- **Suggested command:** `$impeccable harden`

#### [P2] Reduce Motion coverage incomplete outside theme helpers
- **Location:** Press + chat scroll honor `reduceMotion()` (`ConduitTheme`, `ChatView`); no `accessibilityReduceMotion` environment observer for live changes; onboarding step changes hard-cut (OK).
- **Category:** Accessibility
- **Impact:** If user toggles Reduce Motion while app runs, helpers re-read workspace flag (OK on next call) — low risk. No large parallax found.
- **Recommendation:** Prefer `@Environment(\.accessibilityReduceMotion)` in SwiftUI for live updates.
- **Suggested command:** `$impeccable animate` (only if motion expands)

---

### P3 Polish

#### [P3] StatusDot decorative — ensure always paired with text
- **Location:** `ConduitTheme.swift` StatusDot `accessibilityHidden` (~L116); paired with text in header/settings — good. Super engine pills use text status only — fine.
- **Suggested command:** `$impeccable polish`

#### [P3] Zoom traffic light enabled without ideal-size behavior
- **Location:** `RailPanelController.swift` ~L99 — zoom visible; no `zoom` override for “reset to 400×ideal”
- **Suggested command:** `$impeccable adapt`

#### [P3] Duplicate accessibility traits on buttons that already are Buttons
- **Location:** Primary/secondary buttons add `.accessibilityAddTraits(.isButton)` — redundant but harmless.
- **Suggested command:** `$impeccable polish`

#### [P3] Super / Advanced secondary placement is correct product-wise
- **Location:** `RailRootView` secondary icon tabs for settings + super — aligns PRODUCT “companion over cockpit.” Not a defect; note as intentional.
- **Suggested command:** n/a

---

## Patterns & Systemic Issues

1. **Hit-target debt:** Theme defines `minHitTarget = 44` and primary/secondary buttons honor it, but ad-hoc chips, tabs, and banner actions systematically use 32–36pt. Pattern, not one-offs.
2. **Label coverage split:** Shared components (`ConduitPrimaryButton`, tabs, Send) are labeled; feature-local buttons rarely are.
3. **Empty-prompt TextFields:** `ConduitField` centralizes the anti-pattern for all API key and compose fields.
4. **Typography is pixel-fixed:** Brand mono captions are intentional; body UI should still scale.
5. **Tokens mostly win:** Nearly all colors go through `ConduitTheme`; residual hard-codes are panel chrome and a few radii.
6. **Lists are small and eager:** Acceptable for M1 caps; Chat is the only virtualized stream surface.

---

## Positive Findings

- **Design token spine:** `ConduitTheme` maps DESIGN.md x.ai palette (canvas, ink, outline pills, mono captions) with semantic aliases (`bg`, `fg`, `danger`, etc.).
- **Dark-first product truth:** Panel `appearance = .darkAqua`, opaque near-black chrome — matches “Quiet Side-rail.”
- **Reduce Motion helpers:** `reduceMotion()`, `contentAnimation`, `pressAnimation`, chat scroll respects reduced motion.
- **Primary control a11y:** Send/Stop labels switch correctly; tabs announce selection; onboarding step progress labeled; approval banner labels include action title; message bubbles combine role + content.
- **Chat performance path:** `LazyVStack` + `ScrollViewReader` for streaming conversations.
- **Native agent shell:** LSUIElement, menu bar template SF Symbol, floating panel, minimize→menu bar, `canBecomeKey`.
- **Safety UI structure:** Approval banner + Actions approval cards with Reject / Approve & run; policy copy present.
- **Shared buttons:** 44pt min height on `ConduitPrimaryButton` / `ConduitSecondaryButton` / `SendIconButton` contentShape.
- **Super demoted:** Secondary icon rail — aligns with PRODUCT principles (improvement vs earlier Super-first critiques).

---

## Dimension Notes (scoring rationale)

### 1. Accessibility — 2/4
Partial: meaningful work on primary chrome and Reduce Motion; blocked from 3 by unlabeled secondaries, empty-field AT names, sub-44 targets, and fixed type.

### 2. Performance — 3/4
Good: streaming chat virtualized; Super network work on `@MainActor`; no heavy images. Deductions for 1Hz menu rebuild and eager lists.

### 3. Appearance & Theming — 3/4
Good: tokenized monochrome system, intentional dark-only product. Not 4: hard-coded panel color, radius drift, small-caption contrast risk.

### 4. Platform Conformance — 3/4
Mostly conformant agent utility. Custom pills are brand-intentional; not scored as “web port.” Deductions for under-HIG targets and weak keyboard focus affordances.

### 5. Adaptivity — 2/4
Partial: height follows `NSScreen.visibleFrame`; width resizable with min 360. Product-fixed rail is expected, but min-size density, multi-display, and focus visibility need work. Not 0 — not a single hard-coded non-resizable rect forever.

---

## Recommended Actions

1. **[P1] `$impeccable harden`**: Wire `ConduitField` accessibility labels/hints; label Work/Actions/Chat secondary controls; header status summary; keyboard focus rings on plain buttons.
2. **[P1] `$impeccable layout`**: Enforce 44pt hit targets (tabs, chips, approval banner, plan steps, small actions) using `minHitTarget` + expanded `contentShape`.
3. **[P1] `$impeccable typeset`**: Introduce scalable body styles; audit 9–10pt mute captions for contrast/size.
4. **[P1] `$impeccable adapt`**: Min-size rail pass, composer visibility, optional multi-display frame, zoom-reset behavior.
5. **[P2] `$impeccable optimize`**: Replace menu 1Hz timer with observation; throttle stream auto-scroll; Lazy stacks for audit/objectives if unbounded.
6. **[P2] `$impeccable colorize`** (optional): Nudge mute/tertiary for AA at caption sizes without breaking monochrome brand.
7. **[final] `$impeccable polish`**: Radius token cleanup, redundant traits, StatusDot pairing sweep.

---

## Source inventory (audited)

| File | Role |
|------|------|
| `Sources/Conduit/Shell/ConduitTheme.swift` | Tokens + shared controls |
| `Sources/Conduit/Shell/RailRootView.swift` | Shell chrome, tabs, approval banner |
| `Sources/Conduit/Shell/RailPanelController.swift` | NSPanel / LSUIElement rail |
| `Sources/Conduit/Shell/MenuBarController.swift` | Status item + menu |
| `Sources/Conduit/Shell/ChatView.swift` | Streaming chat |
| `Sources/Conduit/Shell/WorkView.swift` | Objectives, Work Mode, context |
| `Sources/Conduit/Shell/ActionsView.swift` | Approvals, compose, audit |
| `Sources/Conduit/Shell/SettingsView.swift` | Identity, keys, runtime |
| `Sources/Conduit/Shell/SuperView.swift` | Advanced engines |
| `Sources/Conduit/Shell/OnboardingView.swift` | First-run |
| `Sources/Conduit/App/AppDelegate.swift` | (skim) lifecycle, show rail |

---

*End of audit. No code changes were made.*

You can ask to run recommended commands one at a time, all at once, or in any order.

Re-run `$impeccable audit.native` after fixes to see the score improve.
