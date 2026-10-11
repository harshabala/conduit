# F8 settings-credentials — save API key / identity / toggles

**Confidence:** high (0.92)  
**Happy path:** Settings edit → `saveSettings` → UserDefaults + Keychain → optional runtime restart

## Sources

| Path | Role |
|------|------|
| `Shell/SettingsView.swift` | Settings UI |
| `Core/AppModel.swift` | `saveSettings`, `loadPersisted`, `identityConfigured` |
| `Services/KeychainStore.swift` | Keychain CRUD |
| `Bridges/RuntimeManager.swift` | Consume credentials on send; restart |

## Findings

1. Settings edits are in-memory until explicit Save (SuperView auto-saves toggles).
2. Non-empty keys → Keychain set; empty → delete. Service `ai.conduit.app`.
3. Identity/models/port/Hermes toggles → UserDefaults.
4. Chat send uses **in-memory** fields, not re-read Keychain.
5. Hermes omits provider keys on wire.

## Mermaid

```mermaid
flowchart TD
  A2["loadPersisted<br/>AppModel.swift:227-239"]
  A4["KeychainStore.get openai+gemini<br/>KeychainStore.swift:52-68"]
  A9["SettingsView<br/>SettingsView.swift:4-108"]
  E1["Edit identity / keys / toggles / port<br/>SettingsView.swift:14-53"]
  S1["Save settings button<br/>SettingsView.swift:71-72"]
  S3["saveSettings<br/>AppModel.swift:274"]

  A2 --> A4 --> A9 --> E1 --> S1 --> S3

  P1["UserDefaults identity/models/port/toggles<br/>AppModel.swift:275-281"]
  P5{"openai key empty?"}
  P7["KeychainStore.set/delete openai<br/>AppModel.swift:283-287"]
  P8{"gemini key empty?"}
  P10["KeychainStore.set/delete gemini<br/>AppModel.swift:288-293"]
  P16["statusDetail Settings saved<br/>AppModel.swift:294-296"]

  S3 --> P1 --> P5 --> P7 --> P8 --> P10 --> P16

  S2["Restart runtime optional<br/>SettingsView.swift:75-77"]
  R1["runtime.restart<br/>RuntimeManager.swift:72-74"]
  S2 --> S3
  S2 --> R1

  D1["sendCurrentDraft uses memory credentials<br/>RuntimeManager.swift:156-170"]
  P16 -.-> D1
```

## External dependencies

- Security.framework Keychain
- F5 request-scoped credential injection
- F2/F7 also call `saveSettings`

## Gaps

- SuperView auto-save vs Settings explicit Save inconsistency.
- Hermes always "configured" without local key check.
