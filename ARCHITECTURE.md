# Architecture

Conduit is a native macOS menu-bar app (SwiftUI/AppKit, Swift Package) that talks to a local Python sidecar over loopback HTTP. See `docs/adr/` for decisions and `docs/contracts/runtime-protocol-v1.md` for the wire protocol.

```
Conduit.app (Swift)                         Sidecar (Python stdlib, 127.0.0.1)
  Shell/    SwiftUI rail, menu bar, panels    server.py        auth, validation, SSE proxy
  Core/     AppModel (state)                  super_engines.py Hermes / CUA / Dayflow adapters
  Services/ stores, pipeline, Keychain
  Bridges/  RuntimeManager -----spawn-----> process (token + nonce in env)
            SidecarHTTPClient --HTTP/SSE--> /health /v1/message /v1/super/*
  Platform/ AX, window tiling, executor
  ConduitCore (library) protocol DTOs, SSE parser, log redaction
```

## Data flow for a chat turn
1. `AppModel` builds a `MessageRequestDTO`; credentials are read from the Keychain at send time.
2. `SidecarHTTPClient` posts to `/v1/message` with `Authorization: Bearer <token>`.
3. The sidecar validates the request and streams the provider response back as SSE frames (`assistant.delta`, `assistant.completed`, `runtime.error`, `done`).
4. `RuntimeSSEParser` turns frames into events; the UI appends deltas.

## Runtime lifecycle
`RuntimeManager` mints a fresh token and nonce per launch, spawns the sidecar, and polls `/health` until the nonce matches. A health loop restarts the sidecar on failure. Stale sidecars from earlier runs are never trusted.

## Actions and safety
Planned actions get a risk class (R1 read-only, R2 reversible, R3 external, R4 high). R1 runs immediately; R2 and R3 wait for explicit approval; R4 is hard-blocked (`ActionPolicy`, `Models/ActionDomain.swift`). The executor additionally refuses `file:` and `javascript:` URL schemes and typing into secure fields.

## Persistence
JSON under `~/Library/Application Support/Conduit/` (atomic writes; unreadable files are set aside, not overwritten). API keys live in the Keychain only.
