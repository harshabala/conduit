# Harden shell — production resilience & a11y

**Date:** 2026-08-04  
**Scope:** `Sources/Conduit/Shell/` (owned) + minimal `AppDelegate` wire for menu approvals  
**Goal:** VoiceOver-ready fields/buttons, menu bar without 1s timer thrash, recovery on onboarding error, chat streaming a11y + text overflow  

---

## Summary

Hardening pass for the product shell: accessibility labels/hints/values on shared field/button primitives, remove the menu-bar 1s rebuild timer in favor of `NSMenuDelegate` refresh-on-open, wire “Approvals pending” to open the Actions tab, surface **Restart runtime** on the onboarding ready step when status is error, and tighten Chat empty/streaming a11y and truncation.

`RiskClass` plain language was **not** added: it lives in `WorkDomain.swift` (out of ownership); no `plainDescription` exists and AppModel does not own the type.

---

## Files changed

| File | Change |
|------|--------|
| `Sources/Conduit/Shell/ConduitTheme.swift` | `ConduitField` a11y label/hint/value + 44pt min height; primary/secondary use `PressableScaleStyle` + traits |
| `Sources/Conduit/Shell/MenuBarController.swift` | Drop 1s `Timer`; `NSObject` + `NSMenuDelegate`; rebuild on open; `onOpenApprovals` |
| `Sources/Conduit/App/AppDelegate.swift` | Wire `onOpenApprovals` → show rail + `selectedTab = .actions` |
| `Sources/Conduit/Shell/OnboardingView.swift` | Ready step: runtime status a11y; **Restart runtime** when `.error` |
| `Sources/Conduit/Shell/ChatView.swift` | Streaming row “Assistant is thinking”; empty hint `lineLimit` + truncation |
| `docs/product/HARDEN-shell-2026-08-04.md` | This report |

---

## Checklist

### 1. ConduitField

| Requirement | Status |
|-------------|--------|
| `.accessibilityLabel(title)` | Done (field control, not decorative title) |
| `.accessibilityHint(help)` when help non-nil | Done via `ConduitFieldAccessibility` |
| `minHeight` 44 | Already `ConduitTheme.minHitTarget` (44) |
| `.accessibilityValue` for non-empty text | Done; secure fields report `"Entered"` (no secret echo) |
| Visual title / help not double-read by VO | Decorative title + help `.accessibilityHidden(true)` |

### 2. ConduitPrimaryButton / ConduitSecondaryButton

| Requirement | Status |
|-------------|--------|
| PressableScaleStyle or plain + traits | Both use `PressableScaleStyle` |
| Accessibility traits / labels | `.accessibilityLabel` + `.isButton`; primary reports “loading” while busy |
| Min hit target | Unchanged 44pt |

### 3. MenuBarController

| Before | After |
|--------|--------|
| `Timer.scheduledTimer(1.0)` → `rebuildMenu()` every second | **Removed** |
| New `NSMenu` assigned each rebuild | Single `menu` instance; `removeAllItems()` + repopulate |
| Approvals row disabled info only when `pending > 0` | Always show count; **enabled** when `pending > 0`; action `openApprovals` |
| No approvals navigation | `var onOpenApprovals: (() -> Void)?` |

Rebuild triggers:

1. Init (`rebuildMenu()`)
2. `menuNeedsUpdate(_:)`
3. `menuWillOpen(_:)`

Objective titles in the menu are truncated (~48 chars) to avoid huge menu items.

### 4. AppDelegate wire

```swift
menuBar?.onOpenApprovals = { [weak self] in
  self?.rail?.show()
  self?.appModel.selectedTab = .actions
}
```

Only extra touch to `AppDelegate.swift` beyond existing menu bar callbacks.

### 5. Onboarding ready step — recovery

When `appModel.status == .error`, ready step shows:

- `ConduitSecondaryButton(title: "Restart runtime")` → `runtime.restart()`
- Hint: “Stops and restarts the local Conduit runtime”

Status row combined accessibility label: `"Runtime status: …"`.

### 6. ChatView

| Item | Change |
|------|--------|
| Suggestion chips | Already labeled (`Use suggestion: …`) — left as-is |
| Empty state copy | Unchanged strings; **`.lineLimit(3)` + `.truncationMode(.tail)`** for long objective titles in hint |
| Streaming row | `.accessibilityElement(children: .combine)` + label **“Assistant is thinking”**; spinner hidden from VO |

### 7. RiskClass plain language

**Skipped.** `RiskClass` is in `WorkDomain.swift` (not owned). No `plainDescription` today; would require domain edit owned elsewhere.

### 8. Text overflow

- Chat empty hint: 3-line limit + tail truncation  
- Menu bar objective title: hard truncate with ellipsis  

---

## Resilience notes

- **CPU / power:** Eliminating the 1 Hz menu rebuild avoids continuous main-thread work and status-item reassignment while idle.
- **Freshness:** Menu content (status, approvals count, active objective) is current at open time via delegate callbacks.
- **Error recovery:** Users who land on onboarding ready with a failed runtime can restart without quitting the app.
- **Secrets:** Secure field accessibility value never exposes key material.

---

## Build

Attempted `swift build -c release` under Command Line Tools only (`xcode-select` → `/Library/Developer/CommandLineTools`). Build failed with environment errors (`SwiftUIMacros.StateMacro` plugin not found for `@State` across Shell, unrelated to this diff). Full Xcode toolchain not selected on this machine.

Re-verify with:

```bash
# Prefer full Xcode if installed
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
bash scripts/build.sh
# or
swift build -c release
```

---

## Manual QA

1. **Menu bar** — Open menu: status/objective/approvals reflect live model; no steady 1s CPU from timer.  
2. **Approvals** — With pending > 0, item enabled; click → rail shows Actions. With 0, item disabled.  
3. **VoiceOver** — Fields announce title (+ hint if present); secure fields value “Entered”; primary/secondary buttons named.  
4. **Onboarding ready** — Force runtime error → “Restart runtime” appears and recovers.  
5. **Chat** — Stream → VO “Assistant is thinking”; long objective title truncates in empty hint.  
