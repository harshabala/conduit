# Shell polish — xAI monochrome weight & selection pass

**Date:** 2026-08-03  
**Target:** `Sources/Conduit/Shell/**`  
**Spec:** root `DESIGN.md` + `ConduitTheme.swift` (near-black canvas, white pills, no teal)  
**Build:** `bash scripts/build.sh` — **success** (release), auto-relaunch OK  

---

## Summary

Impeccable polish pass focused on **type weight**, **section meta labels**, **plan/identity selection chrome**, and **onboarding feature rows**. IA unchanged (Work / Chat / Actions primary; Settings + Super icon demoted). Primary approve/save pills left as white filled capsules. No teal reintroduced (`accent` remains white; `accentSoft` remains white @ 8%).

---

## Files changed (8)

| File | Role |
|------|------|
| `Sources/Conduit/Shell/WorkView.swift` | Weights, plan step active chrome, objectives selection |
| `Sources/Conduit/Shell/OnboardingView.swift` | Title weights, feature-row outline treatment |
| `Sources/Conduit/Shell/SettingsView.swift` | Identity check ink/white, metric chips mono |
| `Sources/Conduit/Shell/ActionsView.swift` | Banner/audit weights, status defaults monochrome |
| `Sources/Conduit/Shell/SuperView.swift` | Section titles regular 14–16, link ink |
| `Sources/Conduit/Shell/ChatView.swift` | Key banner hairline (no orange wash), Settings link ink |
| `Sources/Conduit/Shell/RailRootView.swift` | Approval banner title medium (not bold) |
| `Sources/Conduit/Shell/ConduitTheme.swift` | `ConduitEyebrow` optional size; doc + consistent mono tracking |

---

## Before → after (by checklist)

### 1. Weight cleanup

| Before | After |
|--------|--------|
| Widespread `.semibold` on card titles, labels, list names | Prefer `.regular` for titles/body |
| `.bold` on status chips / audit status / approval title | `.medium` where status needs emphasis; danger/success colors carry semantics |
| `.medium` overused for plain links | Links/actions use `.regular` + ink |

**Left intentional:** `SendIconButton` icon `.medium` (glyph affordance); objective list **selected** title `.medium`; identity selected name `.medium`; semantic “Ready” / engine “ready” still use success green.

### 2. WorkView plan steps

| Before | After |
|--------|--------|
| `inProgress` icon color = `accent` (brand-like emphasis) | Icon/text = **ink / body**; muted for pending/done |
| No active row chrome | Active step: light white wash + **outline** card stroke |
| Done only via success green | Success green **only** for completed checkmarks (semantic) |

Selected work-app chips unchanged structure: white fill + onPrimary / outline pill.

### 3. Section headers (Actions / Settings / Work / Super)

| Surface | Before | After |
|---------|--------|--------|
| Actions sections | Already `ConduitEyebrow` | Unchanged |
| Settings sections | Already `ConduitEyebrow` | Unchanged |
| Work Plan / Objectives | 12pt semibold SF | **`ConduitEyebrow`** |
| Super “Last output” | 11pt semibold | **`ConduitEyebrow`** |
| Main titles (new objective, empty, agent, journal) | semibold 12–13 | **regular ~14–16, tracking −0.3** |

### 4. Onboarding

| Before | After |
|--------|--------|
| “Connect a model” / “You’re set” `.semibold` | `.regular` + ink + tracking −0.3 |
| Feature icon plate `accentSoft` fill | Canvas fill + **outline** stroke, ink icon |
| Feature title `.semibold` | `.regular` |
| Identity picker title always semibold | Selected `.medium`, else `.regular` |

Welcome path already used `ConduitEyebrow` + regular display title.

### 5. Settings identity list

| Before | After |
|--------|--------|
| Selected check used `accent` (white alias OK but ambiguous) | Explicit **`ConduitTheme.ink`** |
| Name always `.semibold` | Selected `.medium`, else `.regular` |
| “Ready” / “No key” `.semibold` | `.medium`; **Ready keeps success green** (semantic) |

### 6. ConduitEyebrow

- Exists in `ConduitTheme.swift`
- Mono: SF monospaced, size default 11, **`monoTracking` 1.2**, uppercase, mute ink
- Optional `size` parameter for reuse

### 7. Approve / primary pills

- Rail Approve + Actions `Approve & run` / Settings Save: **structure left** (white primary capsule, outline secondary)

### 8–9. Constraints

- Tabs IA: Work / Chat / Actions primary — **unchanged**
- No teal tokens or fills reintroduced

### Chat key banner

| Before | After |
|--------|--------|
| Sunset/orange wash `warning.opacity(0.1)` | Canvas-soft + hairline; warning icon only |
| Settings CTA semibold accent | Regular ink |

---

## Verification

```bash
cd /Users/harshabalakrishnan/Documents/Projects/Conduit && bash scripts/build.sh
```

- **Status:** Build complete (release ~12s)
- **Bundle:** `dist/Conduit.app` with cua-driver + hermes
- **Relaunch:** Quit running Conduit → launch new build

---

## Residual notes (non-blocking)

- Universal Sans / Geist Mono not bundled (SF Pro / SF Mono substitutes remain)
- Semantic green/red/sunset still used for true status (ready, blocked, danger, AX warning) — by design
- Compose mega-card density on Actions not sparsified (out of polish scope / no IA redesign)
