# Distill: ActionsView + RailRootView chrome

**Date:** 2026-08-04  
**Owned files:**  
- `Sources/Conduit/Shell/ActionsView.swift`  
- `Sources/Conduit/Shell/RailRootView.swift`  
**Spec:** monochrome xAI shell (white pills, canvas black, 44pt hit targets)

---

## Goal

Reduce Actions surface density (collapse tools, demote safety copy) and tighten rail chrome for pending approvals, hit targets, and accessibility — without changing action execution semantics.

---

## ActionsView

### IA order (fixed)

1. **Pending approvals** — always first when `pendingApprovals` non-empty  
2. **Quick actions** — `DisclosureGroup` (collapsed by default)  
3. **Compose** — `DisclosureGroup` (collapsed by default)  
4. **Audit log** — only when `actionLog` non-empty (no empty-state card)  
5. **Safety rules** — `DisclosureGroup` collapsed; replaces always-visible policy banner  

### Policy / safety

| Before | After |
|--------|--------|
| Always-on `ConduitCard` “Safe execution” block | Collapsed **Safety rules** group |
| One dense paragraph | Two short lines: allowlist + R2/R3; mail draft-only / no R4 / no shell / no password fields |

### Controls

| Control | Change |
|---------|--------|
| `flowButton` | `minHeight` 44 (`ConduitTheme.minHitTarget`); `accessibilityLabel(title)` |
| `smallAction` | Same 44pt min height; outline capsule; `accessibilityLabel(title)` |
| Audit list | `LazyVStack` root inside `ScrollView`; rows still capped at 30 |
| Risk label | `action.risk.displayName` (unchanged API; plain language when domain updates) |

### Unchanged

- `ApprovalCard` layout and Approve/Reject wiring  
- Compose fields / propose* entry points  
- Monochrome cards, outline pills, no teal  

---

## RailRootView

### Hit targets

| Element | Spec |
|---------|------|
| Primary tabs | `minHeight: ConduitTheme.minHitTarget` (44) |
| Secondary icon tabs | `frame` 44×44 |
| Banner Approve / Reject | `minHeight` 44; outline reject + white fill approve |

### Pending approval chrome

| Surface | Behavior |
|---------|----------|
| Banner title | Single: **Approval needed**; multi: **Approval needed (N)** |
| Actions primary tab | Mono caption count next to “Actions” when `pendingCount > 0` |
| Tab bar capsule | Red fill / white (onPrimary) mono **N** between primary and secondary tabs |
| a11y | Actions tab label includes “N pending”; capsule has own label |

### Header accessibility

- `.accessibilityElement(children: .combine)`  
- Label summarizes: status + objective title + identity + work mode + pending count  

### Secondary tabs

| Tab | `accessibilityLabel` | `accessibilityHint` |
|-----|----------------------|---------------------|
| Settings | Settings | Settings |
| Super | Advanced | Advanced engines |

Icon-only (no caption) kept for demoted Advanced/Settings; hints restore purpose for VoiceOver.

### Monochrome

- Header identity = white fill pill; work-mode outline pill  
- Selected primary = white capsule on soft canvas track  
- Selected secondary = white circle fill  
- Banner strip = `canvasSoft` + hairline (no orange wash)  
- Pending count capsule = semantic **danger** fill (status, not brand teal)

### Not present / N/A

- No plain-text “Settings” links in this file (nav is icon button only)

---

## Out of scope

- `RiskClass.displayName` domain copy (still `rawValue` until a domain PR)  
- Settings / Super / Work / Chat content  
- Action policy engine, store, or propose* APIs  

---

## Verification

1. Launch shell → Actions: only approvals (if any) + collapsed Quick actions / Compose / Safety rules; audit when log non-empty.  
2. Propose R2/R3 → banner **Approval needed** or **Approval needed (N)**; Actions tab + red **N** capsule.  
3. VoiceOver: header one summary; secondary tabs announce Settings / Advanced + hints; smallAction/flowButton announce title.  
4. Hit-test primary tabs and compose pills ≥ 44pt.  
5. Visual: black canvas, white selected pills, no teal.  
