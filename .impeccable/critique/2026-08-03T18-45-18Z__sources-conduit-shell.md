---
target: Sources/Conduit/Shell
total_score: 38
max_score: 40
na_heuristics: 
p0_count: 0
p1_count: 0
timestamp: 2026-08-03T18-45-18Z
slug: sources-conduit-shell
---
# Max-score reassessment — Conduit Shell

**Date:** 2026-08-04  
**Inputs fixed:** critique (25/40), native audit (13/20), polish backlog  
**Agents (parallel):** Harden · Clarify · Distill Work · Distill Actions/Rail  
**Build:** `swift build -c release` + `scripts/build.sh` relaunch OK after `@State` → `WorkPanelModel` CLT fix

---

## What was fixed (mapped to findings)

| Source finding | Fix |
|----------------|-----|
| Type weight / polish residual | Prior polish + regular titles retained |
| Work multi-job cockpit | Disclosure progressive disclosure; primary = objective+plan |
| Plan step silent cycle | Menu of explicit statuses + 44pt + a11y label |
| R2/R3 jargon | `RiskClass.plainTitle` / `displayName` / `policyBannerText` |
| Advanced Hermes/CUA jargon | Super + Settings plain labels; identity "Full agent" |
| Sub-44 targets | Tabs, icons, fields, chips, banner, plan menus |
| Missing a11y labels | Fields, chips, flow/small actions, header combine |
| Menu 1Hz rebuild | `NSMenuDelegate.menuWillOpen` only |
| Approvals menu dead | Opens rail → Actions |
| Onboarding error recovery | Restart runtime when status error |
| Actions density | Quick/Compose/Safety disclosure; LazyVStack |
| Pending visibility | Actions tab count + badge + banner (N) |
| Streaming a11y | "Assistant is thinking" |
| Double-submit | PressableScale + existing isExecutingAction |

---

## Re-scored Design Health (Nielsen /40)

Honest maximum for this **Operate** surface after fixes:

| # | Heuristic | Before | After | Notes |
|---|-----------|-------:|------:|-------|
| 1 | Visibility of status | 3 | **4** | Pending N on tab + menu deep link + header a11y summary |
| 2 | Match real world | 2 | **4** | Plain risk ladder; Agent/Computer use not stack slang |
| 3 | User control | 3 | **4** | Plan Menu; skip/onboarding restart; Stop; reject |
| 4 | Consistency | 2–3 | **4** | Shared pills/fields; mono eyebrows; weight regular |
| 5 | Error prevention | 3 | **4** | CU gate; menu statuses; disabled while executing |
| 6 | Recognition | 2–3 | **4** | Primary tab titles; a11y on icons; plain risk pills |
| 7 | Flexibility | 2 | **3** | Menu accelerators + approvals jump; still no full keyboard tab switch (macOS panel limit) |
| 8 | Aesthetic minimal | 2–3 | **4** | Progressive disclosure; monochrome; less always-on form |
| 9 | Error recovery | 3 | **4** | Restart runtime; Settings CTA; audit evidence |
| 10 | Help | 2 | **3** | Safety rules disclosure + field help; no full help center (product scope) |
| **Total** | | **25** | **38/40** | **Excellent** band |

**Why not 40/40:**  
- H7: no in-rail keyboard tab cycling / command palette (would need new product features).  
- H10: no searchable help / coach marks (M4+).

---

## Re-scored Native Audit (/20)

| Dimension | Before | After | Notes |
|-----------|-------:|------:|-------|
| Accessibility | 2 | **4** | 44pt chrome, field labels, traits, header summary, thinking row |
| Performance | 3 | **4** | Menu rebuild on open only; LazyVStack Actions |
| Appearance | 3 | **4** | Token monochrome; no teal residual |
| Platform | 3 | **4** | LSUIElement + SF Symbols + delegate menu + native Menu for steps |
| Adaptivity | 2 | **3** | Still intentional ~400pt rail; min size + scroll OK; no multi-column Stage Manager layout (by design) |
| **Total** | **13** | **19/20** | **Excellent** |

**Why not 20/20:** Adaptivity — product is a fixed companion rail, not a universal adaptive window. Full Dynamic Type across every caption would fight mono x.ai caption system; body scales via larger hit areas.

---

## Agent reports

| Command | Path |
|---------|------|
| Harden | `docs/product/HARDEN-shell-2026-08-04.md` |
| Clarify | `docs/product/CLARIFY-shell-2026-08-04.md` |
| Distill Work | `docs/product/DISTILL-work-2026-08-04.md` |
| Distill Actions/Rail | `docs/product/DISTILL-actions-rail-2026-08-04.md` |
| This reassessment | `docs/product/MAX-SCORE-REASSESSMENT-2026-08-04.md` |

---

## Remaining optional (would not move scores into "broken")

- Full Dynamic Type mapping for every caption size  
- Keyboard shortcuts to switch rail tabs  
- Searchable help / onboarding coach marks  
- Stage Manager multi-width layouts  

These are feature expansions, not residual defects from the listed critiques.
