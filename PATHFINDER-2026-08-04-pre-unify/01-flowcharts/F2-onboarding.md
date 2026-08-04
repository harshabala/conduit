# F2 onboarding — Welcome → Connect → Ready

**Confidence:** high  
**Happy path:** first run → Welcome → Connect (key) → Ready → `completeOnboarding` → main rail

## Sources

| File | Role |
|------|------|
| `Shell/RailRootView.swift` | Gate onboarding vs main rail |
| `Shell/OnboardingView.swift` | 3-step UI + advance |
| `Core/AppModel.swift` | `OnboardingStep`, `saveSettings`, `completeOnboarding` |
| `Services/KeychainStore.swift` | Persist API keys |
| `App/AppDelegate.swift` | `loadPersisted` at launch |

## Findings

1. Gate: `!hasCompletedOnboarding` → `OnboardingView`.
2. Steps: `.welcome` → `.connect` → `.ready`.
3. Auto-complete if Keychain already has any identity key (`AppModel.swift:241-244`).
4. Connect saves keys via `saveSettings()`; Ready calls `completeOnboarding()` → tab `.work`.

## Mermaid

```mermaid
flowchart TD
  A0["applicationDidFinishLaunching<br/>AppDelegate.swift:12"]
  A1["loadPersisted<br/>AppModel.swift:227"]
  A2["Read onboarding flag + keys<br/>AppModel.swift:241-244"]
  A4{"completed or auto-complete?"}
  A6["Rail hosts RailRootView<br/>RailPanelController.swift:61-68"]
  A7{"hasCompletedOnboarding?<br/>RailRootView.swift:15-18"}
  MAIN["mainRail<br/>RailRootView.swift:31"]
  ONB["OnboardingView<br/>OnboardingView.swift:3"]

  A0 --> A1 --> A2 --> A4 --> A6 --> A7
  A7 -->|true| MAIN
  A7 -->|false| ONB

  ONB --> STEP{"onboardingStep<br/>OnboardingView.swift:17-24"}
  STEP -->|.welcome| W1["Continue → .connect<br/>OnboardingView.swift:377-378"]
  STEP -->|.connect| C1["identity + key fields<br/>OnboardingView.swift:106-159"]
  C1 --> C11["saveSettings<br/>AppModel.swift:274-300"]
  C11 --> C14["onboardingStep = .ready<br/>OnboardingView.swift:389"]
  STEP -->|.ready| R4["completeOnboarding<br/>AppModel.swift:303-316"]
  R4 --> R7["hasCompletedOnboarding=true + flag<br/>AppModel.swift:313-314"]
  R7 --> R8["selectedTab=.work<br/>AppModel.swift:315-316"]
  R8 --> MAIN
```

## External dependencies

- F8 Keychain/UserDefaults via `saveSettings`
- F5 runtime status display-only on Ready
- F1 rail shell for host panel

## Gaps

- Provider key not validated until first chat.
- Skip-without-key path exists (alt).
