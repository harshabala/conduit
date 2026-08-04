# F6 actions-executor — propose → approve → execute → evidence

**Confidence:** high (0.92)  
**Happy path:** propose (R1 auto / R2–R3 await) → approve → `ActionExecutor` → evidence + audit

## Sources

| Path | Role |
|------|------|
| `Shell/ActionsView.swift` | Propose UI + approval cards |
| `Core/AppModel.swift` | propose/approve/reject/execute |
| `Models/ActionDomain.swift` | kinds, policy, factory |
| `Platform/ActionExecutor.swift` | Allowlisted native run |
| `Services/ActionStore.swift` | `action_audit.json` |
| `Shell/RailRootView.swift` | Pending approval banner |

## Findings

1. R1 (openApp, copy) → auto-approve + execute.
2. R2/R3 → `.awaitingApproval` → UI approve → execute (except CU).
3. CU consent: title contains "computer use" → set one-shot flag, **no** ActionExecutor.
4. Evidence on action + optional plan step attach; last 200 audit rows.

## Mermaid

```mermaid
flowchart TD
  AV["ActionsView proposers<br/>ActionsView.swift:78-138"]
  PROPOSE["proposeAction hub<br/>AppModel.swift:552-589"]
  FP["ActionExecutor.fingerprint<br/>ActionExecutor.swift:183-195"]
  FACTORY["ConduitAction.propose<br/>ActionDomain.swift:114-146"]
  LOG_INS["actionLog.insert + persist<br/>AppModel.swift:571-572"]

  AV --> PROPOSE --> FP --> FACTORY --> LOG_INS

  POST{"status branch<br/>AppModel.swift:574-588"}
  LOG_INS --> POST
  POST -->|.approved R1| AUTO_EX["Task executeAction<br/>AppModel.swift:580-581"]
  POST -->|.awaitingApproval R2/R3| AWAIT["Approval needed<br/>AppModel.swift:582-587"]
  POST -->|.blocked R4| ERR["status=.error<br/>AppModel.swift:574-577"]

  AWAIT --> APPROVE["approveAction<br/>AppModel.swift:591-628"]
  APPROVE --> CU_CHK{"title contains computer use?<br/>AppModel.swift:595"}
  CU_CHK -->|yes| CU_OK["flag + evidence; tab Chat<br/>AppModel.swift:596-605"]
  CU_CHK -->|no| MARK["status=.approved → execute<br/>AppModel.swift:624-627"]

  AUTO_EX --> EXEC["executeAction<br/>AppModel.swift:644-685"]
  MARK --> EXEC
  EXEC --> RUN["ActionExecutor.run switch<br/>ActionExecutor.swift:32-48"]
  RUN --> SUCC["status=.succeeded + evidence<br/>AppModel.swift:659-668"]
  RUN --> FAIL["status=.failed + fallback<br/>AppModel.swift:671-682"]
  SUCC --> ATTACH["attachEvidenceToPlan<br/>AppModel.swift:687-696"]
  SUCC --> STORE["ActionStore.save<br/>ActionStore.swift:33-38"]
  FAIL --> STORE

  RM_CU["RuntimeManager / SuperView CU gate<br/>RuntimeManager.swift:109-115<br/>SuperView.swift:87-91"]
  CU_PROP["proposeComputerUseApproval R3<br/>AppModel.swift:335-355"]
  RM_CU --> CU_PROP --> LOG_INS
```

## External dependencies

- AppKit / Accessibility for insert & open
- F7/F5 share CU one-shot flag
- F3 plan step evidence attach

## Gaps

- R0/R4 unused by live ActionKind defaults.
- CU identified by title string match.
- Fingerprint recheck only for insertText.
