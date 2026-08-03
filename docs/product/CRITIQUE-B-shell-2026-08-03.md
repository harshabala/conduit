# Assessment B — Detector + Evidence (Shell)

**Project:** Conduit  
**Target:** `Sources/Conduit/Shell`  
**Date:** 2026-08-03  
**Scope:** Deterministic detector + manual source scan only. No design-review heuristics. No Assessment A content.

---

## 1. Automated detector

**Command:**
```bash
cd /Users/harshabalakrishnan/Documents/Projects/Conduit && \
  node /Users/harshabalakrishnan/.agents/skills/impeccable/scripts/detect.mjs --json Sources/Conduit/Shell 2>&1
```

| Field | Result |
|--------|--------|
| Exit code | `0` |
| stdout | `[]` (empty JSON array) |
| stderr | (none) |

**Verdict:** Detector is web/HTML-oriented. Target is native SwiftUI (`NSPanel` + Swift views). Empty result is expected and unusable.

> **Deterministic scan unavailable for native Swift; fallback: manual source scan.**

---

## 2. Browser visualization

**SKIPPED** — native `NSPanel` / menu-bar agent app; no local web server or HTML shell to open.

---

## 3. Corpus scanned

| File | Role |
|------|------|
| `ConduitTheme.swift` | Tokens, shared components (`ConduitCard`, buttons, field, send) |
| `RailRootView.swift` | Chrome, tabs, approval banner |
| `RailPanelController.swift` | NSPanel chrome |
| `MenuBarController.swift` | Status item |
| `OnboardingView.swift` | Onboarding flow |
| `ChatView.swift` | Chat empty/list/composer |
| `WorkView.swift` | Objectives / work mode |
| `ActionsView.swift` | Quick actions / compose / approvals |
| `SettingsView.swift` | Identity, keys, runtime |
| `SuperView.swift` | Hermes / CUA / Dayflow |

---

## 4. Manual scan dimensions & counts

### 4.1 Raw hex / color literals outside theme

| Finding | Count | Notes |
|---------|------:|-------|
| `#RRGGBB` string literals outside theme | **0** | Hex only in `ConduitTheme` doc comments |
| Runtime color literals outside `ConduitTheme` | **1** | `RailPanelController.swift:86` — `NSColor(srgbRed: 0.039, …)` duplicates canvas `#0a0a0a` |
| `Color(hex:)` / hardcoded non-theme palettes in views | **0** | Views use `ConduitTheme.*` |

**Evidence:**
```swift
// RailPanelController.swift:86
panel.backgroundColor = NSColor(srgbRed: 0.039, green: 0.039, blue: 0.039, alpha: 1)
```

Theme itself centralizes sRGB via private `Color(srgb:)` helper — in-theme, not “outside theme.”

---

### 4.2 Font weight: `.semibold` / `.bold` vs `.regular`

| Weight | Occurrences (`weight: .X`) |
|--------|---------------------------:|
| `.semibold` | **32** |
| `.bold` | **5** |
| `.semibold` + `.bold` | **37** |
| `.regular` | **26** |
| `.medium` | **8** |

**Ratio (heavy vs regular):** 37 / 26 ≈ **1.42** (more semibold/bold than regular).

**Concentration:** Heaviest use in `WorkView.swift`, `SuperView.swift`, `OnboardingView.swift`, `ActionsView.swift` section labels and row titles. Shared components in `ConduitTheme` favor `.regular` for primary/secondary buttons and fields.

---

### 4.3 Missing `accessibilityLabel` on `Button`s

| Metric | Count |
|--------|------:|
| Raw `Button` constructs in Shell (excl. NS window chrome) | **~26** |
| Explicit `.accessibilityLabel` on buttons / button wrappers | **11** sites (includes wrappers + non-button labels) |
| Buttons with **no** explicit `.accessibilityLabel` | **18** |

**Covered (explicit labels):**
- `ConduitPrimaryButton`, `ConduitSecondaryButton`, `SendIconButton` (theme)
- Rail approval Reject/Approve; primary + secondary tabs
- Onboarding identity picker buttons

**Missing explicit label (by file):**

| File | Lines / control | Severity note |
|------|-----------------|---------------|
| `ActionsView.swift` | `flowButton` ~180 | Title visible; no `.accessibilityLabel` |
| `ActionsView.swift` | `smallAction` ~198 | Same |
| `ChatView.swift` | `suggestionChip` ~82 | Same |
| `ChatView.swift` | `Button("Settings")` ~155 | Title-only implicit |
| `SettingsView.swift` | “Show onboarding again” ~96 | Title-only |
| `SettingsView.swift` | Identity row `Button` ~113 | Multi-text label; no combined a11y |
| `SuperView.swift` | Refresh ~160, Use agent ~247, journal Refresh ~269 | Title-only / ellipsis when busy |
| `WorkView.swift` | Accessibility prompt ~55, exclude app ~99, work app chip ~156 | Title / chip text only |
| `WorkView.swift` | Menu items Mark/Abandon/Regenerate ~226–228 | Menu titles (implicit) |
| `WorkView.swift` | “Add” ~267 | Title-only |
| `WorkView.swift` | Plan step cycle **icon-only** ~282 | **Highest** — only SF Symbol; `.help("Cycle status")` but no `accessibilityLabel` |
| `WorkView.swift` | Resume objective row ~340 | Multi-line content; no combined label |

SwiftUI often exposes string titles to VoiceOver, so many “title-only” buttons are partially usable. Icon-only plan cycle is the clear gap.

---

### 4.4 Hit targets: `minHeight` / frames &lt; 44

Theme constant: `ConduitTheme.minHitTarget = 44`.

| Location | Spec | Finding |
|----------|------|---------|
| `ConduitPrimaryButton` / `ConduitSecondaryButton` | `minHeight: minHitTarget` | OK (44) |
| `SendIconButton` hit area | `frame(44×44)` | OK; **visual** circle is **40×40** |
| `RailRootView` Approve/Reject | `minHeight: 32` | **&lt; 44** |
| `RailRootView` `primaryTabButton` | `minHeight: 32` | **&lt; 44** |
| `RailRootView` `secondaryIconTab` | `36×36` | **&lt; 44** |
| `ActionsView` `flowButton` | vertical pad 6 only | Likely **&lt; 44** |
| `ActionsView` `smallAction` | vertical pad 7 + 11pt type | Likely **&lt; 44** |
| `ChatView` `suggestionChip` | vertical pad 8 | Likely **&lt; 44** |
| `WorkView` `workAppChip` | vertical pad 7 | Likely **&lt; 44** |
| `WorkView` plan step icon button | default control size | Likely **&lt; 44** |

**Deterministic &lt;44 minHeight/frame on interactive chrome:** **≥5** hard-coded (32 / 36 / 40 visual) + **≥5** padding-only controls without min hit target.

---

### 4.5 Pure black `#000` / `Color.black` shadows

| Check | Count |
|-------|------:|
| `Color.black` | **0** |
| `#000` / `#000000` literals | **0** |
| `.shadow(...)` with black | **0** |
| `shadowSoft` | `Color.clear` (explicitly no drop shadows) |
| Panel system shadow | `panel.hasShadow = true` (AppKit chrome, not SwiftUI black shadow) |

Canvas is `#0a0a0a` (near-black), not pure black. **No pure-black shadow findings.**

---

### 4.6 Nested `ConduitCard` patterns

| Metric | Count |
|--------|------:|
| `ConduitCard` definition | 1 |
| Usages (sibling cards in ScrollViews) | **~22** call sites |
| Nested `ConduitCard` inside another `ConduitCard` | **0** |

No card-in-card nesting detected (brace-depth scan).

---

### 4.7 Teal residual (`0D9488`, `2DD4BF`)

| Check | Count |
|-------|------:|
| Hex `0D9488` / `2DD4BF` | **0** |
| Teal RGB / named teal colors | **0** |
| Comment only | 1 — “Primary brand action = white (xAI), **not teal**” |

**Teal residual: clean (0).**

---

### 4.8 Reduce motion

| Item | Status |
|------|--------|
| `ConduitTheme.reduceMotion()` via `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` | Present |
| `contentAnimation` | Defined; **unused** outside theme |
| `pressAnimation` + scale gate | Used only by `PressableScaleStyle` |
| `PressableScaleStyle` | Defined; **never applied** to any Shell `Button` |
| Live reduce-motion use | `ChatView.scrollToEnd` only (`anim = nil` when reduce motion) |

**Coverage:** Infrastructure exists; production usage is **1 call site** (chat scroll). Press scale path is dead code.

---

## 5. Finding inventory (deterministic)

| ID | Dimension | Severity | Count / signal |
|----|-----------|----------|----------------|
| B-01 | Heavy type weight dominance | Medium | 37 semibold+bold vs 26 regular |
| B-02 | Buttons missing explicit `accessibilityLabel` | Medium–High | **18** (icon-only plan cycle highest) |
| B-03 | Interactive hit targets &lt; 44pt | Medium | Tabs 32; icon tabs 36; approve/reject 32; several chips/actions pad-only |
| B-04 | Raw color outside theme | Low | 1× panel `NSColor` duplicate of canvas |
| B-05 | Reduce-motion incomplete | Medium | Only chat scroll wired; `PressableScaleStyle` / `contentAnimation` unused |
| B-06 | Pure black shadows | — | **0** |
| B-07 | Nested ConduitCard | — | **0** |
| B-08 | Teal residual | — | **0** |
| B-09 | Raw hex outside theme (string literals) | — | **0** |
| B-10 | Detector unusable for native Swift | Meta | Empty `[]` exit 0 |

---

## 6. Top 5 deterministic findings

1. **Missing accessibility labels on 18 Buttons** — especially icon-only plan step cycle (`WorkView` ~282: SF Symbol only + `.help`, no `accessibilityLabel`).
2. **Hit targets under 44pt** — rail tabs (`minHeight: 32`), secondary icon tabs (`36×36`), approval banner buttons (`minHeight: 32`); several chip/flow controls rely on padding only.
3. **Font weight skew** — `.semibold`+`.bold` (37) outnumber `.regular` (26); dense emphasis on section/row titles across Work / Super / Actions / Onboarding.
4. **Reduce-motion only partially wired** — `reduceMotion()` exists; only chat auto-scroll respects it; `PressableScaleStyle` and `contentAnimation` are unused.
5. **One off-theme color literal** — `RailPanelController` hardcodes canvas sRGB instead of sharing a single theme export for AppKit chrome (no teal / no pure-black shadows; cards not nested).

---

## 7. Method notes

- Grep + full-file reads of all 10 Shell Swift sources.
- Weight / hex / teal / shadow / card / a11y / frame counts via ripgrep + Python pass.
- Nested cards: brace-depth scan for `ConduitCard {` while already inside a card — zero hits.
- Buttons: explicit `.accessibilityLabel` within ~30 lines of `Button`; Onboarding identity picker verified as **labeled** (label sits just outside a short window).

---

## 8. Summary counts

| Category | Count |
|----------|------:|
| Automated detector findings | 0 (unusable) |
| Raw hex strings outside theme | 0 |
| Raw color literals outside theme | 1 |
| Font `.semibold` | 32 |
| Font `.bold` | 5 |
| Font `.regular` | 26 |
| Buttons missing explicit `accessibilityLabel` | 18 |
| Interactive minHeight/frame &lt; 44 (hard-coded) | ≥5 |
| Pure black / Color.black shadows | 0 |
| Nested ConduitCard | 0 |
| Teal residual | 0 |
| Reduce-motion live call sites | 1 (+ unused helpers) |
| Browser visualization | skipped |
