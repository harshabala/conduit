"""Research, spreadsheet, recheck and CV-variant step kinds, and the 'Find PM roles' goal, on the fake provider."""

import io
import json
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path
from unittest import mock
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import cv_variants  # noqa: E402
import goal_steps  # noqa: E402
from goals import DONE, FAILED, NEEDS_OWNER, GoalEngine, PlanError  # noqa: E402
from providers import FakeListingProvider  # noqa: E402

CV = """Jane Doe
jane@example.com

SUMMARY
Product manager with 8 years in health technology.

EXPERIENCE
Led the roadmap for a clinical scheduling product used by 40 clinics.
Ran customer interviews and discovery every quarter.
Managed a team of 4 engineers.
Built SQL dashboards to track adoption.

EDUCATION
BSc Biology, University of Leeds

SKILLS
SQL, stakeholder management, agile delivery
"""

PROFILE = {
    "target_roles": ["Product Manager"],
    "locations": ["London", "Berlin", "Manchester", "Remote"],
    "base_cv": CV,
}


def wait_for(pred, timeout=30.0, what="condition"):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        v = pred()
        if v:
            return v
        time.sleep(0.02)
    raise AssertionError(f"timed out: {what}")


class Case(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name) / "Goals"
        self.provider = FakeListingProvider()
        self.engines = []
        self.addCleanup(lambda: [e.stop() for e in self.engines])

    def engine(self, providers=None):
        e = GoalEngine(self.dir, poll_interval=0.01, providers=providers)
        # default registry needs the default providers; swap in ours
        e.providers = providers or {"fake": self.provider}
        self.engines.append(e)
        e.start()
        return e

    def files(self, gid):
        return self.dir / gid / "files"

    def state(self, e, gid):
        return e.get_goal(gid)["state"]

    def plan_goal(self, e, profile=PROFILE):
        plan = goal_steps.plan_find_roles(profile)
        return e.create_goal(plan["title"], plan["steps"], plan["inputs"])


class ProviderTests(Case):
    def test_fixtures_hold_at_least_20_matching_listings_and_no_network_flag(self):
        self.assertFalse(self.provider.network)
        rows = self.provider.search_listings(PROFILE, 100)
        self.assertGreaterEqual(len(rows), 20)
        self.assertTrue(all("product" in r["title"].lower() for r in rows))
        self.assertTrue(all(r["link"].startswith("https://") for r in rows))


class RiskTierTests(Case):
    def step(self, kind, **kw):
        base = {
            "kind": kind,
            "title": "t",
            "reads": ["listings.json"],
            "writes": ["listings.json"],
            "risk": "R1",
            "params": {},
        }
        base.update(kw)
        return base

    def test_recheck_is_always_an_approval_tier_step(self):
        e = self.engine()
        with self.assertRaises(PlanError):
            e.create_goal("g", [self.step("research.recheck", risk="R1")])
        with self.assertRaises(PlanError):
            e.create_goal("g", [self.step("research.recheck", risk="R2")])
        e.create_goal("g", [self.step("research.recheck", risk="R3")])

    def test_networked_provider_forces_an_approval_tier_for_search(self):
        class Net(FakeListingProvider):
            network = True

        e = self.engine({"net": Net(), "fake": self.provider})
        s = self.step("research.listings", reads=["profile.json"], writes=["listings.json"], params={"provider": "net"})
        with self.assertRaises(PlanError):
            e.create_goal("g", [s])
        e.create_goal("g", [{**s, "risk": "R3"}])
        e.create_goal("g", [{**s, "params": {"provider": "fake"}}])  # fake needs no approval
        with self.assertRaises(PlanError):
            e.create_goal("g", [{**s, "params": {"provider": "nope"}}])

    def test_recheck_waits_for_approval_and_makes_no_provider_call_before_it(self):
        e = self.engine()
        g = e.create_goal(
            "g",
            [self.step("research.recheck", risk="R3")],
            inputs={"listings.json": json.dumps([{"link": "https://x.test/1", "status": "open"}])},
        )
        wait_for(lambda: self.state(e, g["id"]) == NEEDS_OWNER, what="parked")
        time.sleep(0.2)
        self.assertEqual(self.provider.check_calls, [])
        item = e.inbox()[0]
        e.resolve(g["id"], "s1", "approve", approval_ref="act_ok12345", fingerprint=item["fingerprint"])
        wait_for(lambda: self.state(e, g["id"]) == DONE, what="done")
        self.assertEqual(self.provider.check_calls, ["https://x.test/1"])


class ArtefactTests(Case):
    def test_xlsx_is_a_valid_workbook_with_all_columns_and_rows(self):
        rows = [{c: f"{c}-{i}" for c in goal_steps.COLUMNS} for i in range(3)]
        rows[0]["title"] = "A & <B>"
        z = zipfile.ZipFile(io.BytesIO(goal_steps.write_xlsx(rows)))
        self.assertIsNone(z.testzip())
        for name in z.namelist():
            ET.fromstring(z.read(name))  # every part is well-formed XML
        ns = {"m": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
        sheet = ET.fromstring(z.read("xl/worksheets/sheet1.xml"))
        table = [["".join(t.itertext()) for t in r.findall("m:c", ns)] for r in sheet.find("m:sheetData", ns)]
        self.assertEqual(table[0], goal_steps.COLUMNS)
        self.assertEqual(len(table), 4)
        self.assertEqual(table[1][0], "A & <B>")

    def test_csv_neutralises_formulas(self):
        out = goal_steps.write_csv([{"title": "=HYPERLINK(1)", "company": "ok"}])
        self.assertIn("'=HYPERLINK(1)", out)
        self.assertTrue(out.startswith("title,company,location,link,source,date_found,last_checked,status"))


class RecheckTests(Case):
    def test_marks_closed_and_dead_never_deletes_and_skips_settled_rows(self):
        e = self.engine()
        rows = [
            {"link": "https://x.test/open", "status": "open", "last_checked": "2020-01-01"},
            {"link": "https://x.test/closed", "status": "open", "last_checked": "2020-01-01"},
            {"link": "https://x.test/dead", "status": "open", "last_checked": "2020-01-01"},
            {"link": "https://x.test/already", "status": "closed", "last_checked": "2020-01-01"},
        ]
        self.provider.link_states = {
            "https://x.test/open": "open",
            "https://x.test/closed": "closed",
            "https://x.test/dead": "dead",
        }
        step = {
            "kind": "research.recheck",
            "title": "t",
            "reads": ["listings.json"],
            "writes": ["listings.json"],
            "risk": "R3",
            "params": {},
        }
        g = e.create_goal("g", [step], inputs={"listings.json": json.dumps(rows)})
        wait_for(lambda: self.state(e, g["id"]) == NEEDS_OWNER, what="parked")
        e.resolve(g["id"], "s1", "approve", approval_ref="act_ok12345", fingerprint=e.inbox()[0]["fingerprint"])
        wait_for(lambda: self.state(e, g["id"]) == DONE, what="done")
        out = json.loads((self.files(g["id"]) / "listings.json").read_text())
        self.assertEqual([r["status"] for r in out], ["open", "closed", "dead", "closed"])
        self.assertNotEqual(out[0]["last_checked"], "2020-01-01")
        self.assertEqual(out[3]["last_checked"], "2020-01-01")
        self.assertNotIn("https://x.test/already", self.provider.check_calls)


class CvVariantTests(unittest.TestCase):
    LISTING = {
        "title": "Product Manager",
        "description": "Run customer discovery, SQL analytics and stakeholder management.",
    }

    def test_only_reorders_existing_lines_and_reports_what_changed(self):
        plan = cv_variants.plan_variant(CV, self.LISTING)
        self.assertEqual(plan["unsupported"], [])
        self.assertEqual(
            sorted(x for x in plan["variant"].splitlines() if x.strip()),
            sorted(x for x in CV.splitlines() if x.strip()),
        )
        for kw in ("sql", "stakeholder", "discovery"):
            self.assertIn(kw, plan["keywords_present"])
        self.assertIn("base-cv", plan["diff"])
        self.assertIn("Keywords from the listing already in your CV", plan["note"])
        self.assertIn("Not in your CV, so not added", plan["note"])

    def test_missing_keywords_are_reported_not_added(self):
        plan = cv_variants.plan_variant(
            CV, {"title": "Product Manager", "description": "Kubernetes Terraform experience"}
        )
        self.assertIn("kubernetes", plan["keywords_missing"])
        self.assertNotIn("kubernetes", plan["variant"].lower())

    def test_unsupported_claims_check_refuses_invented_lines(self):
        fake = CV + "Led a 200-person organisation at Google.\n"
        self.assertEqual(cv_variants.find_unsupported(fake, CV), ["Led a 200-person organisation at Google."])
        reworded = CV.replace("Managed a team of 4 engineers.", "Managed a team of 40 engineers.")
        self.assertEqual(cv_variants.find_unsupported(reworded, CV), ["Managed a team of 40 engineers."])
        self.assertEqual(cv_variants.find_unsupported(CV.upper().lower(), CV), [])  # case and spacing only

    def test_step_fails_rather_than_writing_an_unsupported_variant(self):
        with tempfile.TemporaryDirectory() as tmp:
            e = GoalEngine(Path(tmp) / "G", poll_interval=0.01, providers={"fake": FakeListingProvider()})
            e.start()
            try:
                bad = {"variant": "x\n", "diff": "", "note": "", "unsupported": ["invented"]}
                step = {
                    "kind": "cv.variants",
                    "title": "t",
                    "reads": ["base-cv.txt", "listings.json"],
                    "writes": ["cv/"],
                    "risk": "R1",
                    "params": {},
                }
                rows = json.dumps([{"company": "A", "title": "PM", "link": "https://a.test/1", "status": "open"}])
                with mock.patch.object(goal_steps, "plan_variant", return_value=bad):
                    g = e.create_goal("g", [step], inputs={"base-cv.txt": CV, "listings.json": rows})
                    wait_for(lambda: e.get_goal(g["id"])["state"] == FAILED, what="refusal")
                self.assertIn("refused", e.get_goal(g["id"])["steps"][0]["error"])
                self.assertFalse((Path(tmp) / "G" / g["id"] / "files" / "cv").exists())
            finally:
                e.stop()


class FindRolesEndToEnd(Case):
    def test_runs_end_to_end_and_ends_in_a_review_inbox_item(self):
        e = self.engine()
        g = self.plan_goal(e)
        self.assertEqual(
            [s["kind"] for s in g["steps"]],
            ["research.listings", "artefact.spreadsheet", "cv.variants", "owner.review"],
        )
        wait_for(lambda: self.state(e, g["id"]) == NEEDS_OWNER, what="review item")
        f = self.files(g["id"])
        rows = json.loads((f / "listings.json").read_text())
        self.assertEqual(len(rows), 20)
        self.assertTrue(all(r["status"] == "open" and r["source"] == "fake" for r in rows))
        z = zipfile.ZipFile(f / "listings.xlsx")
        self.assertIsNone(z.testzip())
        self.assertEqual(len(list((f / "cv").glob("*.txt"))) - len(list((f / "cv").glob("*.note.txt"))), 20)
        self.assertEqual(len(list((f / "cv").glob("*.diff"))), 20)
        self.assertEqual(len(json.loads((f / "cv" / "index.json").read_text())), 20)
        item = e.inbox()[0]
        self.assertEqual(
            (item["needs"], item["question"]),
            ("answer", "Review 20 listings and 20 CV variants (open the goal folder), then reply."),
        )
        self.assertEqual(self.provider.check_calls, [])
        e.resolve(g["id"], "s4", "answer", answer="looks good")
        wait_for(lambda: self.state(e, g["id"]) == DONE, what="done")
        self.assertEqual(e.inbox(), [])

    def test_incomplete_profile_asks_the_owner_first_then_proceeds(self):
        e = self.engine()
        g = self.plan_goal(e, {})
        kinds = [s["kind"] for s in g["steps"]]
        self.assertEqual(kinds[:4], ["owner.ask"] * 3 + ["profile.merge"])
        for question_part, answer in (
            ("roles", "Product Manager"),
            ("work", "London, Berlin, Manchester, Remote"),
            ("CV", CV),
        ):
            wait_for(lambda: e.inbox(), what="question")
            item = e.inbox()[0]
            self.assertIn(question_part, item["question"])
            e.resolve(g["id"], item["step_id"], "answer", answer=answer)
        wait_for(lambda: e.inbox() and "Review" in e.inbox()[0]["question"], what="review item")
        self.assertEqual(len(json.loads((self.files(g["id"]) / "listings.json").read_text())), 20)
        self.assertEqual(
            json.loads((self.files(g["id"]) / "profile.json").read_text())["target_roles"], ["Product Manager"]
        )


if __name__ == "__main__":
    unittest.main()
