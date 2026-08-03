# Critique: Actions / Settings / Super vs xAI design language

**Scope:** `ActionsView`, `SettingsView`, `SuperView`, tokens in `ConduitTheme`, shell chrome in `RailRootView`  
**Spec:** [`DESIGN.md`](../../DESIGN.md) (xAI-inspired: near-black monochrome canvas, white pills, hairline borders, sparse cards)  
**Product targets:** no teal brand, no orange warning washes as default chrome, pill primary + outline secondary, muted mono captions, demoted Advanced, clean Settings observability summary  
**Date:** 2026-08-03  

---

## Executive summary

Conduit’s shell has the **right structural instincts** (demoted Advanced + Settings as icon tabs, a compact observability summary card, card + hairline primitives, approval path separated from daily Work/Chat). It still reads as a **teal-on-dark utility app**, not an xAI monochrome surface.

The gap is mostly **token-level and component-level**, not IA. Until `ConduitTheme` and shared buttons stop shipping teal fills / soft accent washes / non-pill radii, every surface (including Actions, Settings, Super) will fail the brand test even when layouts are sparse.

| Area | Score (0–10) | One-line |
|------|-------------:|----------|
| Canvas / monochrome surfaces | **5.0** | Dark canvas exists; wrong hex, light-mode dual track, elevated greys not card-charcoal |
| Color system (no teal brand) | **2.0** | Accent is `#2DD4BF` teal; white is not primary interactive color |
| Buttons (white pill / outline) | **2.5** | Teal filled primary, muted filled secondary, 10px radius — not pills |
| Cards / hairlines / sparsity | **6.0** | Shared `ConduitCard` + hairline OK; radius 12 vs 8; compose is one dense mega-card |
| Typography (muted mono captions) | **3.0** | SF Pro semibold everywhere; mono only for session id / logs, not uppercase eyebrows |
| Semantic color discipline | **4.5** | Warning/success used for status; orange **washes** on rail + approval chrome |
| Advanced demotion (Super + rail) | **7.5** | Rail demotes Super to icon; Super copy says “Advanced” — still teal CTAs |
| Settings observability summary | **6.5** | Summary card present; metric chips are bold/rounded, not mono-muted |
| Actions surface | **5.0** | Clear sections; teal chips + warning-heavy approval cards |
| **Overall (weighted)** | **4.0** | Structure ahead of system; brand tokens block fidelity |

**Overall: 4.0 / 10** — shippable as product chrome, **not** as an xAI-aligned shell.

---

## Target checklist

| Target | Status | Notes |
|--------|--------|-------|
| Near-black monochrome canvas | Partial | `ConduitTheme.bg` dark ≈ `#0C0D10` vs `#0a0a0a`; light mode still defined |
| White pills as interactive vocabulary | Fail | No white-fill / white-outline pill system; teal + muted fills |
| Hairline borders | Partial | `border` via separator @ 0.55 opacity; not `#212327` hairline token |
| Sparse cards | Partial | Cards used well; compose + settings still dense stacks |
| No teal brand | Fail | `accent` teal used for CTAs, icons, chips, focus rings, selected tabs |
| No orange warning washes as default brand | Fail | Rail approval banner `warning.opacity(0.12)`; ApprovalCard risk wash |
| Pill buttons | Fail | `radiusField` 10, `radiusCard` 12 — never `Capsule` / 9999 on primary/secondary |
| Outline secondary | Fail | `ConduitSecondaryButton` = muted fill, no stroke |
| Muted mono captions | Fail | Section titles are 12pt semibold SF; no tracked mono uppercase |
| Demoted Advanced | Pass (structure) | Rail secondary icon; Super intro “Advanced” |
| Clean Settings observability | Partial | Four metrics + “Open Actions”; needs mono/quiet restyle |

---

## File-by-file

### `Sources/Conduit/Shell/ConduitTheme.swift`

**Role:** Single source of visual truth for all reviewed surfaces.

| Finding | Sev | Detail |
|---------|-----|--------|
| Teal as brand accent | **P0** | `accent` dark `#2DD4BF`, light `#0D9488` (L30–34). DESIGN primary interactive color is **white** on `#0a0a0a`. |
| `accentSoft` brand wash | **P0** | `accent.opacity(0.12)` (L36) drives logo plate, identity chip, selected secondary tabs, `smallAction` chips — teal fog on canvas. |
| Primary button = teal filled rect | **P0** | `ConduitPrimaryButton` white text on `accent`, `radiusField` 10 (L139–177) — inverse of xAI white pill / rare white fill on near-black text. |
| Secondary = filled muted, not outline | **P0** | `ConduitSecondaryButton` `bgMuted` fill, no hairline (L179–197). Spec: outline pill, canvas bg, hairline border. |
| Light mode dual track | **P1** | Adaptive `bg` / `bgElevated` / `bgMuted` for aqua (L8–24). DESIGN: dark-canvas only. |
| Canvas not exact monochrome stack | **P1** | Dark bg `0.047/0.051/0.063`; elevated `0.086/0.094/0.114`. xAI: canvas `#0a0a0a`, card `#191919`, soft `#1a1c20`, hairline `#212327`. |
| Card radius 12 vs 8 | **P1** | `radiusCard = 12` (L56); DESIGN `rounded.sm` 8px. |
| Shadows in system | **P1** | `shadowSoft` (L66); used by selected primary tabs in rail. DESIGN: no drop shadows; hairline only. |
| Focus ring teal | **P1** | `ConduitField` focused stroke `accent.opacity(0.55)` (L228). Prefer white/hairline emphasis. |
| Semantic oranges/greens OK | Note | `warning` / `success` / `danger` (L40–42) fine **for status**, not for default chrome washes. |
| `systemBubble` orange wash | **P2** | `systemOrange.opacity(0.10)` (L46) — out of scope for these tabs but same anti-pattern. |
| Type scale not mono-caption aware | **P1** | No caption-mono / weight-400-only helpers; components default to semibold 12–13. |

**Score (theme alone): 2.5 / 10**

---

### `Sources/Conduit/Shell/RailRootView.swift`

**Role:** Shell that frames Actions / Settings / Super; sets brand first impression.

| Finding | Sev | Detail |
|---------|-----|--------|
| Advanced + Settings demoted | **Good** | Primary text tabs Work/Chat/Actions; Settings + Super as icon-only secondary (L160–177, L206–228). Matches “demoted Advanced”. |
| Orange approval wash | **P0** | `approvalBanner` background `ConduitTheme.warning.opacity(0.12)` (L99). Spec: no orange warning washes as default brand chrome; use hairline strip + white/ink type + outline pills for actions. |
| Teal brand in header | **P0** | Logo `accentSoft` plate + teal bolt (L105–112); identity capsule teal (L147–153). |
| Selected secondary tab teal | **P0** | Icon + `accentSoft` fill + teal stroke when selected (L212–221). Active indicator should be **white** (DESIGN `ex-app-shell-row` activeIndicator = primary white). |
| Selected primary tab shadow | **P1** | `shadowSoft` under selected segment (L194–196). |
| Segment control not pill system | **P1** | Segment group radius 10, selected radius 8 (L169–196) — fine as segmented control, but not white outline pill language. |
| Banner Approve as teal text | **P1** | “Approve” `.foregroundStyle(ConduitTheme.accent)` (L90–91) instead of white outline / white fill pill. |
| Reject as plain danger text | **P2** | Acceptable semantic; better as outline pill for consistency. |

**Score (rail chrome): 5.5 / 10** (IA strong; paint wrong)

---

### `Sources/Conduit/Shell/ActionsView.swift`

**Role:** Approvals, quick actions, compose, audit.

| Finding | Sev | Detail |
|---------|-----|--------|
| Clear section structure | **Good** | Policy → approvals → quick → compose → audit (L7–29). |
| `smallAction` teal soft chips | **P0** | `accentSoft` bg + `accent` text + Capsule (L199–208). Closest thing to “pill” is still **teal brand**, not white outline. |
| ApprovalCard warning chrome | **P0** | Hand icon, title, risk chip all warning orange + `warning.opacity(0.15)` wash (L221–232). Semantic “needs approval” can use one muted mono label + optional R-level mono chip; not an orange product band. |
| Primary Approve = teal fill | **P0** | Uses `ConduitPrimaryButton` (L252). Should be white pill (filled white / near-black label) for decisive CTA. |
| Reject secondary filled muted | **P1** | `ConduitSecondaryButton` (L251) — should be outline pill. |
| Audit icons teal | **P1** | `action.kind.systemImage` → `accent` (L137–138). Prefer ink or mute; status color already carries signal. |
| Status color uses accent default | **P2** | `statusColor` default branch returns `accent` (L170). |
| Section titles not mono | **P1** | `sectionTitle` 12pt semibold secondary (L174–178). Target: uppercase tracked mono mute/ink (eyebrow-mono). |
| Compose mega-card density | **P1** | Single card stacks text/url/path/mail with dividers (L69–114). Split into sparse cards or quiet field groups with hairline separators only. |
| Policy banner OK shape | **Good** | Card + lock message; drop semibold if moving to weight 400. |
| flowButton list rows | **P2** | Plain HStack rows inside card (L181–197) — acceptable; optional trailing outline “Run” pill. |
| Empty audit card | **Good** | Sparse empty state (L119–124). |

**Score (Actions): 5.0 / 10**

---

### `Sources/Conduit/Shell/SettingsView.swift`

**Role:** Identity, providers, runtime, observability, save.

| Finding | Sev | Detail |
|---------|-----|--------|
| Observability summary exists | **Good** | Metrics + one-line guidance + “Open Actions” (L64–68, L142–170). Right product shape for “summary only”. |
| Metric chips not mono-muted | **P1** | Bold rounded 14pt values, 9pt medium labels, muted rect fill (L173–185). Target: mono uppercase labels (tracked), regular weight values, hairline or flat canvas-soft, no bold rounded “dashboard” look. |
| Save = teal primary bar | **P0** | Full-width `ConduitPrimaryButton` (L71–73). White pill (or full-width white fill pill) on monochrome. |
| Restart / New session filled secondary | **P1** | Pair of muted fills (L74–81) → outline pills. |
| Identity selection teal check | **P0** | Selected `checkmark.circle.fill` → `accent` (L117–118). Use white/ink selected indicator. |
| “Ready” green semantic | **OK** | Success for configured is fine (L128–130). |
| Section headers not mono eyebrows | **P1** | `sectionHeader` title semibold 12 + subtitle tertiary (L187–197). |
| Hermes toggles above cards | **P2** | Raw toggles (L14–18) feel system-default; wrap in quiet card or demote under Advanced. |
| Privacy card | **Good** | Sparse, useful; reduce weight on label. |
| Debug onboarding link | **OK** | Tertiary plain button (L96–101). |
| Dense vertical stack | **P2** | Many equal-weight sections; Observability should feel quieter than Identity/keys (visual priority). |

**Score (Settings): 5.5 / 10**

---

### `Sources/Conduit/Shell/SuperView.swift`

**Role:** Demoted “Advanced” engines / agent / journal.

| Finding | Sev | Detail |
|---------|-----|--------|
| Framed as Advanced + optional | **Good** | Title “Advanced”, copy pushes daily work to Work/Chat (L145–151). |
| Engine status strip | **Partial** | Three equal cards (L169–193) — sparse OK; still card-elevated mini-dashboard. Prefer single hairline row + mono labels. |
| Teal text buttons | **P0** | Refresh / “Use agent in Chat tab” / journal Refresh use `accent` (L158–163, L245–254, L267–277). |
| Run agent = teal primary | **P0** | `ConduitPrimaryButton` (L231–243). |
| Install driver secondary filled | **P1** | `ConduitSecondaryButton` (L223–226). |
| Title weight 18 semibold | **P1** | Display should be weight 400 with slight negative tracking (DESIGN display-xs-ish), not semibold utility title. |
| Last output mono | **Good** | Monospaced log (L129–131) — correct technical voice; could be caption-mono for section label “LAST OUTPUT”. |
| Journal list dense dividers | **P2** | Acceptable; time range already monospaced (L301–303). |
| Status / busy string UI | **P2** | “…” refresh label when busy (L158) — polish only. |

**Score (Super): 6.0 / 10** (demotion narrative works; still teal utility panel)

---

## Cross-cutting scorecard

| Dimension | Weight | Score | Weighted |
|-----------|-------:|------:|---------:|
| Brand color (white vs teal) | 25% | 2.0 | 0.50 |
| Button system (pill / outline) | 20% | 2.5 | 0.50 |
| Canvas + cards + hairlines | 15% | 5.5 | 0.83 |
| Typography (mono captions, weight 400) | 15% | 3.0 | 0.45 |
| Semantic wash discipline | 10% | 4.0 | 0.40 |
| Advanced demotion | 10% | 7.5 | 0.75 |
| Settings observability clarity | 5% | 6.5 | 0.33 |
| **Overall** | 100% | | **3.76 → 4.0** |

---

## Priority backlog

### P0 — blocks xAI read (do first)

1. **Retoken brand accent away from teal** — `ConduitTheme.swift` L30–36  
   - Map interactive primary to white (`#ffffff`) on near-black.  
   - Reserve teal **out** of default product chrome (or drop entirely).  
   - Replace `accentSoft` brand washes with white @ ~0.06–0.10 or pure canvas-soft.

2. **Rebuild `ConduitPrimaryButton` as white pill** — `ConduitTheme.swift` L139–177  
   - Fill: white; label: near-black; shape: `Capsule()` / cornerRadius 9999; weight 400–medium at most.  
   - Loading/disabled: hairline outline + mute, not teal muted fill.

3. **Rebuild `ConduitSecondaryButton` as outline pill** — `ConduitTheme.swift` L179–197  
   - Transparent/canvas bg, 1px hairline (`#212327` or white @ 0.25), ink label, pill radius.

4. **Kill orange warning wash on default chrome**  
   - `RailRootView.approvalBanner` L99 — use canvas / canvas-soft + hairline bottom border; keep one small semantic glyph if needed.  
   - `ActionsView.ApprovalCard` L221–232 — demote risk to mono chip; no `warning.opacity(0.15)` panel chrome.

5. **Strip teal from Actions chips + Settings identity + Super text CTAs**  
   - `ActionsView.smallAction` L204–206  
   - `SettingsView` selected check L118; identity accents  
   - `SuperView` accent text buttons L162, L253, L276  
   - `RailRootView` logo / identity / selected secondary L107–111, L147–153, L212–221  

6. **Align canvas tokens to monochrome stack** — `ConduitTheme.swift` L8–24, L38  
   - canvas `#0a0a0a`, card `#191919`, soft `#1a1c20`, hairline `#212327`.  
   - Prefer dark-only for brand fidelity (or gate light mode as non-brand).

### P1 — fidelity & hierarchy

7. **Mono uppercase section eyebrows**  
   - Replace `sectionTitle` / `sectionHeader` with 11–12pt monospaced, uppercase, +tracking (~1.0–1.2), mute/ink.  
   - Files: `ActionsView` L174–178, `SettingsView` L187–197, Super section labels L198, L264, L126–128.

8. **Card radius 8, padding denser-but-calm**  
   - `radiusCard` → 8; consider card padding `space4` (16) toward DESIGN xl 24 only where content is sparse.

9. **Remove selected-tab shadow** — `RailRootView` L194–196; hairline or white indicator only.

10. **Settings observability restyle** — `SettingsView` L173–185  
    - Mono label + regular value; hairline grid or single horizontal metric row; secondary “Open Actions” outline pill.

11. **Field focus ring** — white/hairline, not teal (`ConduitField` L228).

12. **Actions compose sparsity** — split compose into 2–3 cards (text / navigate / mail) or one card with stronger mono group labels.

13. **Super intro type** — weight 400 display; engine strip as mono status row not three elevated mini-cards.

14. **Approval CTAs on rail** — outline Reject + white-fill Approve pills instead of plain colored text.

### P2 — polish

15. Audit row icons → mute/ink; status color only for status text.  
16. Hermes toggles in Settings: move under Advanced or quieter grouping.  
17. Work Mode success capsule: keep semantic green, avoid competing with brand white.  
18. `statusColor` default → `fgSecondary` not `accent`.  
19. Reduce semibold density app-wide on these tabs (weight 400 body/buttons).  
20. Super busy “…” → ProgressView or mono “REFRESHING”.

---

## Fix list (implementation order)

### Phase A — tokens & primitives (unblocks all tabs)

| # | Change | File |
|---|--------|------|
| A1 | Redefine canvas / card / soft / hairline / ink / mute to DESIGN hexes; deprecate teal `accent` as brand | `ConduitTheme.swift` |
| A2 | `ConduitPrimaryButton` → white pill, near-black label | `ConduitTheme.swift` |
| A3 | `ConduitSecondaryButton` → outline hairline pill | `ConduitTheme.swift` |
| A4 | Optional: `ConduitGhostButton` / text-link style in ink (no teal) for Refresh links | `ConduitTheme.swift` |
| A5 | `ConduitCard`: radius 8, no shadow; hairline `#212327` | `ConduitTheme.swift` |
| A6 | Add `captionMono` / `sectionEyebrow` text styles (uppercase, tracked mono) | `ConduitTheme.swift` |
| A7 | Field focus → hairline/white; remove `accentSoft` as default soft fill helper or rename to `washWhite` | `ConduitTheme.swift` |

### Phase B — shell

| # | Change | File |
|---|--------|------|
| B1 | Header logo monochrome (white bolt or ink on canvas-soft); identity chip outline/mute | `RailRootView.swift` |
| B2 | Secondary tab selected = white indicator, not teal soft | `RailRootView.swift` |
| B3 | Approval banner: no orange fill; hairline band + pill actions | `RailRootView.swift` |
| B4 | Drop shadow on primary segment selection | `RailRootView.swift` |

### Phase C — Actions

| # | Change | File |
|---|--------|------|
| C1 | `smallAction` → outline or white micro-pill | `ActionsView.swift` |
| C2 | `ApprovalCard` monochrome + one semantic risk mono chip; Approve white pill | `ActionsView.swift` |
| C3 | Section eyebrows mono; audit icons mute | `ActionsView.swift` |
| C4 | Split or calm compose card density | `ActionsView.swift` |

### Phase D — Settings

| # | Change | File |
|---|--------|------|
| D1 | Identity selected state white/ink check | `SettingsView.swift` |
| D2 | Observability chips → mono muted metrics; outline Open Actions | `SettingsView.swift` |
| D3 | Save / Restart / New session → pill pair | `SettingsView.swift` |
| D4 | Section eyebrows mono | `SettingsView.swift` |

### Phase E — Super (Advanced)

| # | Change | File |
|---|--------|------|
| E1 | All accent text buttons → ink outline / ghost | `SuperView.swift` |
| E2 | Run agent white pill; install outline pill | `SuperView.swift` |
| E3 | Title weight 400; engine strip mono row | `SuperView.swift` |
| E4 | Keep demoted placement; optional nav label “Advanced” in accessibility only | `RailRootView.swift` / tab model |

---

## What already aligns (preserve)

- **Demoted Advanced:** Super is not a primary text tab; intro copy correctly defers daily work to Work/Chat (`RailRootView` L172–176, `SuperView` L145–151).  
- **Observability as summary:** Settings does not dump full audit — metrics + pointer to Actions (`SettingsView` L142–170).  
- **Hairline card primitive:** `ConduitCard` stroke border pattern is the right elevation model (no shadow on cards themselves).  
- **Technical mono moments:** session id, journal time range, Super log — keep and extend that voice to eyebrows.  
- **Approval pipeline separation:** banner + Actions approval cards is correct product architecture; only the **paint** is wrong.  
- **Sparse empty states:** “No actions yet” card is appropriately quiet.

---

## Risk notes

- Changing `accent` globally will retint Chat, Work, onboarding, Send button — **intentional** if xAI language is product-wide; scope a token migration (`brandPrimary` white vs `semanticWarning` orange) so status colors survive.  
- White primary pills on light mode (if kept) need inversion rules; DESIGN prefers **no light mode**.  
- Accessibility: white-on-`#0a0a0a` and 44pt hit targets already partially respected (`minHitTarget`); keep hit targets when shrinking visual padding of pills.

---

## Verdict

| Question | Answer |
|----------|--------|
| Is Advanced demoted? | **Yes** (structure). |
| Is Settings observability clean? | **Mostly** (IA); needs mono quiet chrome. |
| Does UI match xAI monochrome / white pills? | **No.** Teal brand + filled buttons dominate. |
| Overall score | **4.0 / 10** |
| Ship brand-align pass when | P0 Phase A + B + C1–C2 done |

---

## Appendix: key code anchors

```30:36:Sources/Conduit/Shell/ConduitTheme.swift
    static var accent: Color { Color(nsColor: .init(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.176, green: 0.831, blue: 0.749, alpha: 1) // #2DD4BF
            : NSColor(srgbRed: 0.051, green: 0.580, blue: 0.533, alpha: 1) // #0D9488
    }) }

    static var accentSoft: Color { accent.opacity(0.12) }
```

```165:167:Sources/Conduit/Shell/ConduitTheme.swift
            .foregroundStyle(isEnabled ? Color.white : ConduitTheme.fgTertiary)
            .background(isEnabled ? ConduitTheme.accent : ConduitTheme.bgMuted)
            .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous))
```

```189:191:Sources/Conduit/Shell/ConduitTheme.swift
                .foregroundStyle(ConduitTheme.fg)
                .background(ConduitTheme.bgMuted)
                .clipShape(RoundedRectangle(cornerRadius: ConduitTheme.radiusField, style: .continuous))
```

```96:99:Sources/Conduit/Shell/RailRootView.swift
        .padding(.horizontal, ConduitTheme.space3)
        .padding(.vertical, 10)
        .frame(minHeight: ConduitTheme.minHitTarget)
        .background(ConduitTheme.warning.opacity(0.12))
```

```199:206:Sources/Conduit/Shell/ActionsView.swift
    private func smallAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(ConduitTheme.accentSoft)
            .foregroundStyle(ConduitTheme.accent)
            .clipShape(Capsule())
```

```173:184:Sources/Conduit/Shell/SettingsView.swift
    private func metricChip(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(ConduitTheme.fgTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(ConduitTheme.bgMuted.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
```
