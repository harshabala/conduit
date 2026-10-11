# F8 settings-credentials — Keychain + HermesEngineControls

**Confidence:** high

## Mermaid
```mermaid
flowchart TD
  A["CredentialsStore.loadInto<br/>CredentialsStore.swift:16"] --> B["SettingsView"]
  B --> C["HermesEngineControls auto-persist<br/>HermesEngineControls.swift"]
  C --> D["setUseHermesEngine / setHermesComputerUse"]
  B --> E["Save settings → CredentialsStore.save<br/>Keychain set/delete"]
  B --> F["Restart runtime → save + restart"]
  G["Chat uses in-memory credentials"]
```

## External deps
F5 consume credentials · F7 Super shared Hermes controls · Keychain
