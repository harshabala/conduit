# ADR-004: Action risk and approval

## Status
Accepted — **no tool actions in M1**

## Context
Spec defines R0–R4. M1 is chat-only.

## Decision
- M1: assistant text only; no computer use, no file tools.
- Approval UI reserved; risk classifier ships with M3 (E4).

## Consequences
- Zero external-effect risk in M1.
- Protocol still defines `action.*` events for forward compatibility (unused).
