# M3 Status — Safe execution

**Date:** 2026-08-03  
**Spec:** Milestone M3 · Epic E4

**Current status:** Delivered in the native alpha; computer-use consent remains
one-shot and risk-gated, while arbitrary autonomous clicking is out of scope.

## Delivered

| Exit criterion | Status |
|----------------|--------|
| ≥5 allowlisted actions | **7**: open app, open URL, reveal Finder, TextEdit doc, insert text (Notes/TextEdit), prepare mailto, copy clipboard |
| R3 needs immediate approval | Yes — prepareMailto is R3; R2 also queues |
| R4 blocked | Yes — hard block in policy |
| Changed target invalidates approval | Yes — insert-text fingerprint vs front app |
| Evidence on plan step | Yes — attached to current step when objective active |
| Failure → manual instruction | Yes — evidence includes fallback |
| Approval UI | Actions tab + rail banner + menu pending count |
| Audit log | `Application Support/Conduit/action_audit.json` |

## Not in M3
- Full cua-driver computer-use (native AX/AppKit instead)
- Arbitrary UI clicking
- Autonomous send-email (draft only)
- Shell execution

## How to try
1. **Actions** tab  
2. **Open Notes** (R1 — runs immediately)  
3. Enter text → **TextEdit doc** (R2 — approve)  
4. **Prepare mail draft** (R3 — approve; you still send)  
5. Check audit log + plan evidence if objective active  

## Risk matrix (implemented)

| Risk | Behaviour |
|------|-----------|
| R0/R1 | Auto-run + log |
| R2 | Awaiting approval |
| R3 | Awaiting approval (banner) |
| R4 | Blocked |
