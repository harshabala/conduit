# M1 design audit (skills)

Sources: Emil design-eng, Apple design, UI wiki, frontend-design-guidelines, high-end visual (adapted to native macOS).

## Findings (fixed in this pass)

| Before | After | Why |
| --- | --- | --- |
| Generic system teal + windowBackground | Tokenized `ConduitTheme` + brand.md | Consistent hierarchy; works in light/dark |
| No onboarding; keys dump in Settings | 3-step onboarding (welcome → key → ready) | Progressive disclosure; time-to-value |
| System message as only empty state | Dedicated empty state with CTA | Clear next action (UX empty state rule) |
| Send as bare SF Symbol | Primary circular send with press scale | Instant press feedback (Emil buttons) |
| Flat Form settings | Card groups, labels, helper copy | Scanning + trust |
| Status as plain caption | Live status dot + short detail | Wayfinding / status feedback |
| No focus treatment on fields | Focus ring via accent soft stroke | Keyboard / a11y |
| Raw segmented control only chrome | Segment in muted track + refined header | Hierarchy without chrome noise |
| Session id in settings only | Optional inspector chip in header | Advanced detail progressive |
| No reduced-motion path | Theme animations gated | Accessibility |

## Intentionally not done (macOS native constraints)

- Web-only double-bezel / marketing stagger: overkill for a menu-bar rail used dozens of times/day (Emil: high-frequency → minimal motion).
- Custom display fonts (Clash/Geist): use SF Pro for platform familiarity (Apple principle).
