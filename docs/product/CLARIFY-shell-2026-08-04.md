# Clarify shell language — 2026-08-04

Calm, precise user-facing copy. Risk classes keep R0–R4 for storage; UI shows plain titles. No vendor-first names (Hermes, CUA, Dayflow) in pills, toggles, or banners when a product term works.

## RiskClass (`WorkDomain.swift`)

| Code | `plainTitle` | `plainDetail` |
|------|--------------|---------------|
| R0 | Observe only | Reads context only. Nothing is changed. |
| R1 | Prepare locally | Prepares something on this Mac. Easy to undo or ignore. |
| R2 | Reversible action | May change another app or file. Usually reversible. |
| R3 | Needs your approval | Touches mail, the web, or another system. You approve first. |
| R4 | Blocked by policy | Not allowed in Conduit. Policy blocks this class of action. |

- `displayName` → `"\(rawValue) · \(plainTitle)"` (e.g. `R2 · Reversible action`)
- Shared banner: `RiskClass.policyBannerText`
- Storage / Codable: still R0–R4 `rawValue`

## Actions

- Policy banner uses `RiskClass.policyBannerText` (no R2/R3 jargon):
  > Conduit only runs allowlisted actions. Anything that changes another app or leaves this Mac asks for approval first. Email is draft-only - you send.
- Approval pill: `plainTitle` (not raw code alone)
- Approval card adds Risk line from `plainDetail`
- Mail button: “Prepare mail draft (needs approval)”
- Blocked action error: “Blocked by policy”

## Super (Advanced)

| Before | After |
|--------|--------|
| Hermes (pills / logs) | Agent |
| CUA / Computer | Computer use |
| Dayflow-first copy | Day journal |
| Use agent harness for Chat | Route Chat through full agent |
| Install cua-driver via Hermes… | Installing computer-use driver… |
| [Hermes] chat prefix | [Agent] |

Intro remains: optional engines; daily work stays on Work and Chat. “Install computer-use driver” kept as-is.

## Settings

| Before | After |
|--------|--------|
| Prefer Hermes harness for chat | Use agent for Chat (Advanced) |
| Hermes computer-use toolset (CUA) | Allow computer use with agent |
| Metric chip “R3” | Approval |
| Privacy em-dash sentence | Two short sentences (no em-dash) |

## Voice

- Calm and precise; no hype
- Prefer hyphen or period over em-dash in user-facing prose
- Internal API names (`installCUA`, `hermesChat`, property keys) unchanged

## Follow-ups (out of this pass)

- `IdentityID` still displays “Hermes Agent” in AppModel (identity catalog, not Super/Settings toggles)
- RuntimeManager status strings still say “Hermes…” while a request is in flight
- Work plan step rows already use `riskClass.displayName` and will pick up the new composite automatically
