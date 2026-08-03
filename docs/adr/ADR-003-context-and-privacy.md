# ADR-003: Context and privacy (M1 baseline)

## Status
Accepted — M1

## Context
Full AX sensing is M2+. M1 must still protect secrets.

## Decision
- M1: no Accessibility capture, no screenshots.
- API keys only in Keychain; never logged.
- Sidecar receives keys in-process from env set by app (or request-scoped headers) — **not** written to disk by sidecar.
- Diagnostic logs redact `sk-`, `AIza`, and `Bearer` patterns.

## Consequences
- Grounded app-context help is M2+.
- Simpler TCC story for M1 first launch.
