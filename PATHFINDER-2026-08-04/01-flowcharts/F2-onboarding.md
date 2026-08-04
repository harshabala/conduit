# F2 onboarding — Welcome → Connect → Ready → complete (Chat when ready)

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["loadPersisted · CredentialsStore.loadInto<br/>AppModel.swift:224 · CredentialsStore.swift:16"] --> B{"completed or keys auto-complete?<br/>CredentialsStore.swift:30-34"}
  B -->|no| C["OnboardingView gate<br/>RailRootView.swift:15-18"]
  C --> D["welcome → connect → ready<br/>OnboardingView.swift:17-24"]
  D --> E["saveSettings / completeOnboarding<br/>AppModel.swift:272 · 281"]
  E --> F{"anyIdentity ready?<br/>AppModel.swift:294-305"}
  F -->|yes| G["selectedTab=.chat"]
  F -->|no| H["selectedTab=.work"]
  G --> I["mainRail"]
  H --> I
  B -->|yes| I
```

## External deps
F8 CredentialsStore · F1 rail · F5 status on Ready display-only
