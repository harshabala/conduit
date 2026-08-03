# ADR-005: Obsidian memory

## Status
Accepted — **M4 scope; not in M1**

## Context
Durable memory is core product; M1 proves chat + providers first.

## Decision
- No vault writes in M1.
- Leave `Sources/Conduit` namespaces reserved per product spec.

## Consequences
- Continuity across days is not M1 success criteria.
