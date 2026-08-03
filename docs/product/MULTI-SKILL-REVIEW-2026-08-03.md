# Conduit multi-skill review (parallel subagents)

**Date:** 2026-08-03  
**Scope:** Shell UI + AppModel + Platform + Sidecar Super  
**Agents:** Apple Design · Emil craft · Frontend guidelines · Impeccable · UI wiki/brand · Clean code · Security · Code review · Motion/taste

---

## Scoreboard

| Skill / lens | Score / verdict | Headline |
|--------------|-----------------|----------|
| Apple Design | **6.0 / 10** | Good tokens; missing real materials; Super breaks purpose |
| Emil craft | Strong foundation | Press + no rail entrance correct; stream scroll over-animates |
| Frontend guidelines | **Not checklist-green** | Fail focus rings, reduced motion coverage, form a11y, chat recovery |
| Impeccable | **13/20** audit health | IA wrong (Super first); Stop control lies |
| UI wiki + brand | Motion pass; spacing/radius partial | Fitts targets; pure black shadow; brand fg uses system colors |
| Clean code | Structural debt | AppModel god object; dual Hermes flags |
| Security | **Critical overall** | Unauthenticated localhost sidecar + port squatting |
| Code review (PR) | **Do not ship Super+CU as “safe”** | CU bypasses M3 approvals |
| Motion + taste | Motion **7.0** · Taste **6.2** | Super density / dual CTA / hard-coded paths |

---

## Cross-cutting must-fix (consensus)

1. **Sidecar auth + never trust foreign port** (Security CRIT)  
2. **Hermes computer-use must not bypass R2/R3 approvals** (Security + Code review)  
3. **Send shows Stop but is disabled while streaming** (Apple / Impeccable)  
4. **Hermes always “configured” in onboarding** (Impeccable)  
5. **Remove hard-coded `/Users/harshabalakrishnan/...` paths** (Code review / Taste)  
6. **Focus-visible rings + reduced-motion on press/scroll** (Frontend / Emil / Brand)  
7. **Demote Super out of primary tab order** (Apple / Impeccable / Taste)

---

## What all agents agreed is good

- Design tokens + teal brand (not AI purple)
- Press scale 0.97 on primary chrome
- Unanimated rail open/close (high frequency)
- Onboarding progressive disclosure
- Chat empty state + suggestion chips
- Secure-field privacy on focus/insert
- Allowlisted ActionExecutor + approval cards for native actions
- Keychain for API keys (not UserDefaults)

---

## Full agent outputs

See subagent transcripts in session; summaries retained above. Deep findings live with each skill pass.
