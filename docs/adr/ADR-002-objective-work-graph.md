# ADR-002: Objective work graph (deferred UI, reserved model)

## Status
Accepted in principle — **domain types stubbed in M1; full UI in M2**

## Context
Product thesis: objectives over chats. M1 is conversational shell only.

## Decision
- M1 ships chat linked to a default session id; objective UI postponed to M2.
- Protocol includes `session_id` / optional `objective_id` so M2 does not break the wire format.

## Consequences
- Users may treat M1 as chat; messaging must still say “work companion shell”.
- No multi-objective in M1.
