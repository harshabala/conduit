# Distill WorkView cognitive load

**Date:** 2026-08-04  
**Target:** `Sources/Conduit/Shell/WorkView.swift`  
**Spec:** progressive disclosure — one primary job on Work tab open  
**Visual:** x.ai monochrome (`DESIGN.md` / `ConduitTheme`) — ink / outline / white pills, no teal  

---

## Goal

When the Work tab opens, the user should see **one primary job**:

1. **Active objective + plan** (always expanded), or  
2. **Empty state + create first objective** (create under disclosure)

Everything else is **progressive disclosure** (default collapsed).

---

## Before → after

| Surface | Before | After |
|---------|--------|--------|
| Layout | All cards always visible (context, work mode, create, objective, plan, recent) | Primary path first; secondary in `DisclosureGroup`s |
| Focus context | Always expanded `ConduitCard` | `DisclosureGroup("Focus context")` default **collapsed** |
| Work Mode | Always expanded | `DisclosureGroup("Work Mode layout")` default **collapsed** |
| New objective | Always expanded create card | Only when **no** active objective; `DisclosureGroup("New objective")` |
| All objectives | Always expanded list | `DisclosureGroup("All objectives")` when list non-empty; default **collapsed** |
| Plan step status | Silent multi-click cycle (easy to overshoot) | **Menu**: Pending / In progress / Done / Skipped / Blocked |
| Hit targets | Chips ~28pt vertical | Interactive chips / menus **≥ 44pt** (`ConduitTheme.minHitTarget`) |
| Nested cards | N/A | Single `ConduitCard` wraps each disclosure; **inner content is plain VStack** (no double card) |

---

## State (collapsed by default)

```swift
@State private var showContext = false
@State private var showWorkMode = false
@State private var showCreate = false
@State private var showRecent = false
```

---

## Body structure

```
ScrollView {
  VStack {
    if let obj = activeObjective {
      activeObjectiveCard(obj)   // always expanded
      planCard(obj)              // always expanded
    } else {
      emptyObjectives
      DisclosureGroup("New objective", isExpanded: $showCreate) { createContent }
    }
    DisclosureGroup("Focus context", isExpanded: $showContext) { contextContent }
    DisclosureGroup("Work Mode layout", isExpanded: $showWorkMode) { workModeContent }
    if !objectives.isEmpty {
      DisclosureGroup("All objectives", isExpanded: $showRecent) { recentListContent }
    }
  }
}
```

---

## Plan step cycle hardening

- Removed `cycleStep` sequential click-through.
- Status control is a **Menu** whose label is the current status SF Symbol.
- Options: Pending, In progress, Done, Skipped, Blocked → `appModel.updateStepStatus`.
- Accessibility: `Step status: \(label), change status`.
- Hit target: `minWidth` / `minHeight` 44pt + `contentShape`.

---

## Accessibility

| Control | Label / traits |
|---------|----------------|
| `workAppChip` | `"Work Mode target \(name)"`; `.isSelected` when active target |
| `exclusionToggle` | Existing include/exclude text as label; `.isButton` + `.isSelected` when excluded |
| Plan status menu | `"Step status: …, change status"` |
| Objective rows | Title label; `.isSelected` when active |
| Interactive chips / menus / add field | `minHeight` ≥ 44 |

---

## Visual constraints (unchanged)

- Work app chips: white fill when selected, outline capsule when not.
- Plan in-progress: ink icon + light white wash + outline stroke (not brand teal).
- Done: success green check only (semantic).
- Blocked: danger icon; skipped/pending: mute/body.

---

## Files

| Path | Change |
|------|--------|
| `Sources/Conduit/Shell/WorkView.swift` | Distill IA, menus, a11y, 44pt targets |
| `docs/product/DISTILL-work-2026-08-04.md` | This note |

---

## Out of scope

- Create objective while another is active (user switches via All objectives / abandon; create only on empty path).
- Chat / Actions / Settings surfaces.
- Theme token changes.
