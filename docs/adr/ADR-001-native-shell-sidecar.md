# ADR-001: Native shell + replaceable sidecar

## Status
Accepted — M1

## Context
Conduit needs a macOS UX (menu bar, rail) and multi-provider agent orchestration. Rebuilding a full agent runtime in Swift is high risk; depending on Hermes internals couples the UI to a moving codebase.

## Decision
- **Native Swift** owns UI, Keychain, local settings, process lifecycle, policy surfaces.
- **Local sidecar** owns provider HTTP, streaming, retries.
- Communication via **versioned Conduit protocol** over localhost HTTP (not Hermes Python types).

## Consequences
- Sidecar can be swapped (Hermes adapter later) without rewriting SwiftUI.
- Two processes to supervise (app + sidecar).
- Network to 127.0.0.1 only for runtime; cloud only for model providers.
