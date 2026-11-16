"""The sidecar's risk gate must match docs/contracts/risk-gate.json (Swift tests check the same file)."""

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import goals  # noqa: E402

FIXTURE = ROOT.parent / "docs" / "contracts" / "risk-gate.json"


class RiskGateParity(unittest.TestCase):
    def test_matches_shared_table(self):
        tiers = json.loads(FIXTURE.read_text())["tiers"]
        self.assertEqual(list(tiers), list(goals.RISKS))
        for risk, rule in tiers.items():
            # Blocked tiers never wait for approval in the engine; they fail. Approval-wait is non-blocked + approval.
            waits = rule["requires_approval"] and not rule["blocked"]
            self.assertEqual(risk in goals.APPROVAL_RISKS, waits, risk)
            self.assertEqual(risk in goals.BLOCKED_RISKS, rule["blocked"], risk)


if __name__ == "__main__":
    unittest.main()
