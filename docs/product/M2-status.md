# M2 Status — Objective-based Work Mode

**Date:** 2026-08-03  
**Spec:** Product plan Milestone M2 · Epics E2 + E3

**Current status:** Delivered in the native alpha; the release checklist covers
the relaunch and Work Mode acceptance journey.

## Delivered

### E2 — Objective / plan / session
| Criterion | Status |
|-----------|--------|
| Create objective | Yes — Work tab |
| Resume objective | Yes — list + active card |
| Plan with steps | Yes — seed plan + cycle status + add step |
| Plan survives restart | Yes — `~/Library/Application Support/Conduit/objectives.json` |
| Session linked to objective | Yes — sessions.json + chat `objective_id` |
| End-of-session summary | Yes — on new session / complete / quit |
| Chat grounded in work context | Yes — preamble with objective + focus |

### E3 — Work Mode + context
| Criterion | Status |
|-----------|--------|
| Single-display tiling | Yes — Conduit left ~34%, app right |
| Switch work tile | Yes — Finder, Safari, Chrome, Notes, TextEdit, Mail, Outlook, Word, PowerPoint |
| Restore on exit / quit | Best-effort frame restore |
| Focused app detection | Yes — 1s poll + workspace activate |
| Condensed AX snapshot | Window title only |
| Context inspector | Work tab context card |
| Secure field detection | Flag only; no content |
| Per-app exclusion | Toggle on context card |
| Pause sensing | Toggle |
| Accessibility prompt | Button when not trusted |

## Not in M2
- Computer-use actions / approvals (M3)
- Screenshot fallback capture (deferred; title-only AX)
- Multi-display Work Mode
- LLM-authored plans (seed template only)
- Obsidian (M4)

## User journey
1. Work tab → create objective  
2. Grant Accessibility if prompted  
3. Work Mode → pick app (e.g. Notes)  
4. See context update when focusing apps  
5. Chat — replies include objective + app context  
6. Resume objective after quit  

## Data locations
- Objectives: `Application Support/Conduit/objectives.json`  
- Sessions: `Application Support/Conduit/sessions.json`  
