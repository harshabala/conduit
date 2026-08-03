---
target: Sources/Conduit/Shell
total_score: 25
max_score: 40
na_heuristics: 
p0_count: 0
p1_count: 4
timestamp: 2026-08-03T18-24-39Z
slug: sources-conduit-shell
---
# Critique synthesis — Sources/Conduit/Shell (post-x.ai)

Method: dual-agent (A: design review · B: detector/source scan) + polish implementer + native audit

## Design Health Score

| # | Heuristic | Score | Key Issue |
|---|-----------|-------|-----------|
| 1 | Visibility of System Status | 3 | Banner only first pending; no tab badges |
| 2 | Match System / Real World | 2 | R2/R3 jargon; Hermes/CUA stack labels |
| 3 | User Control and Freedom | 3 | Plan step cycle easy to overshoot |
| 4 | Consistency and Standards | 2→3 | Weight-400 polish applied; residual |
| 5 | Error Prevention | 3 | CU approval good; plan cycle weak |
| 6 | Recognition Rather Than Recall | 2 | Icon-only Settings/Advanced |
| 7 | Flexibility and Efficiency | 2 | No shortcuts beyond menu bar |
| 8 | Aesthetic and Minimalist Design | 3 | Monochrome landed; Work still dense |
| 9 | Error Recovery | 3 | Clear runtime/key errors |
| 10 | Help and Documentation | 2 | Policy banner only |
| **Total** | | **25/40** | Acceptable → Good after polish |

## Design Specificity

**LLM (A):** Authored monochrome system for Conduit companion rail; specificity strong at tokens, uneven at density/type.

**Detector (B):** HTML detect unusable (native Swift). Manual scan: teal residual 0; 18 unlabeled buttons (pre-fix); hit targets <44; weight skew improved by polish.

## Priority Issues (post-run)

| Sev | Issue | Status after this run |
|-----|--------|----------------------|
| P1 | Weight 400 system | Polish applied (8 files) |
| P1 | Sub-44pt targets | Fixed tabs/icons/approve/fields/chips |
| P1 | Missing a11y labels | Field title labels + suggestion chips |
| P1 | Work multi-job density | Open (needs shape/distill) |
| P2 | R2/R3 jargon | Open (clarify) |
| P2 | Icon-only secondary nav | Labels via a11y; visual labels optional |

## What's Working
- x.ai canvas/pill system in ConduitTheme
- Companion-first primary tabs
- Approval banner + Actions safety
- Stop while streaming; skip onboarding keys

## Audit Health (native)
**13/20 Acceptable** — see AUDIT-shell-native-2026-08-03.md

## Polish
See POLISH-shell-2026-08-03.md + hit-target follow-up this session.
