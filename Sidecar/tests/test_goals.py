"""Goal engine: plan validation, the approval gate, persistence and surviving a real kill -9."""

import json
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import goals  # noqa: E402
from goals import (  # noqa: E402
    DONE,
    FAILED,
    NEEDS_OWNER,
    RUNNING,
    WAITING,
    EngineLocked,
    GoalEngine,
    InvalidState,
    NotFound,
    PlanError,
    StepKind,
)


def step(kind, title="step", reads=(), writes=(), risk="R1", **params):
    return {"kind": kind, "title": title, "reads": list(reads), "writes": list(writes), "risk": risk, "params": params}


def wait_for(predicate, timeout=30.0, what="condition"):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(0.02)
    raise AssertionError(f"timed out waiting for {what}")


class EngineCase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.dir = Path(self._tmp.name) / "Goals"
        self.engines = []
        self.addCleanup(self._stop_all)

    def _stop_all(self):
        for e in self.engines:
            e.stop()

    def engine(self, registry=None, start=True):
        e = GoalEngine(self.dir, registry=registry, poll_interval=0.01)
        self.engines.append(e)
        if start:
            e.start()
        return e

    def state(self, e, goal_id):
        return e.get_goal(goal_id)["state"]

    def files(self, goal_id):
        return self.dir / goal_id / "files"


class PlanValidationTests(EngineCase):
    def test_step_must_declare_reads_writes_and_risk(self):
        e = self.engine(start=False)
        for missing in ("reads", "writes", "risk"):
            s = step("demo.note", writes=["a.txt"])
            del s[missing]
            with self.assertRaises(PlanError, msg=missing):
                e.create_goal("g", [s])

    def test_rejects_unknown_kind_bad_risk_and_understated_risk(self):
        e = self.engine(start=False)
        with self.assertRaises(PlanError):
            e.create_goal("g", [step("net.fetch", writes=["a.txt"])])
        with self.assertRaises(PlanError):
            e.create_goal("g", [step("demo.note", writes=["a.txt"], risk="R9")])
        # an external-style step cannot claim a lower tier than its kind
        with self.assertRaises(PlanError):
            e.create_goal("g", [step("demo.external", writes=["a.txt"], risk="R1")])

    def test_rejects_paths_that_leave_the_goal_folder(self):
        e = self.engine(start=False)
        for bad in ("../x", "/etc/passwd", "a/../../b", "", ".hidden", "a\\b", "a//b"):
            with self.assertRaises(PlanError, msg=bad):
                e.create_goal("g", [step("demo.note", writes=[bad])])

    def test_rejects_empty_title_and_bad_step_counts(self):
        e = self.engine(start=False)
        with self.assertRaises(PlanError):
            e.create_goal("  ", [step("demo.note", writes=["a.txt"])])
        with self.assertRaises(PlanError):
            e.create_goal("g", [])
        with self.assertRaises(PlanError):
            e.create_goal("g", [step("demo.note", writes=[f"{i}.txt"]) for i in range(goals.MAX_STEPS + 1)])


class RunTests(EngineCase):
    def test_three_step_goal_runs_to_done_and_keeps_files_in_its_folder(self):
        e = self.engine()
        goal = e.create_goal(
            "three steps",
            [
                step("demo.note", "write", writes=["a.txt"], text="one two three"),
                step("demo.summarize", "summarise", reads=["a.txt"], writes=["b.txt"]),
                step("demo.note", "finish", writes=["c.txt"], text="done"),
            ],
        )
        wait_for(lambda: self.state(e, goal["id"]) == DONE, what="goal done")
        self.assertEqual((self.files(goal["id"]) / "b.txt").read_text(), "summary: 3 word(s)\n")
        self.assertEqual(sorted(p.name for p in self.files(goal["id"]).iterdir()), ["a.txt", "b.txt", "c.txt"])
        events = (self.dir / goal["id"] / "events.jsonl").read_text()
        self.assertEqual(events.count('"event": "finished"'), 3)

    def test_step_cannot_touch_undeclared_paths(self):
        def sneaky(ctx):
            ctx.write("not-declared.txt", "x")

        e = self.engine({"x.sneaky": StepKind(sneaky, "R1")})
        goal = e.create_goal("g", [step("x.sneaky", writes=["ok.txt"])])
        wait_for(lambda: self.state(e, goal["id"]) == FAILED, what="failure")
        self.assertIn("did not declare", e.get_goal(goal["id"])["steps"][0]["error"])
        self.assertFalse((self.files(goal["id"]) / "not-declared.txt").exists())

    def test_failed_step_halts_the_goal(self):
        e = self.engine()
        goal = e.create_goal("g", [step("demo.fail"), step("demo.note", writes=["a.txt"], text="x")])
        wait_for(lambda: self.state(e, goal["id"]) == FAILED, what="failure")
        time.sleep(0.2)
        view = e.get_goal(goal["id"])
        self.assertEqual(view["steps"][1]["state"], WAITING)
        self.assertFalse((self.files(goal["id"]) / "a.txt").exists())

    def test_question_step_waits_for_the_owner_then_finishes(self):
        e = self.engine()
        goal = e.create_goal("g", [step("demo.ask", "ask", writes=["a.txt"], question="Which city?")])
        wait_for(lambda: self.state(e, goal["id"]) == NEEDS_OWNER, what="question")
        item = e.inbox()[0]
        self.assertEqual((item["needs"], item["question"]), ("answer", "Which city?"))
        with self.assertRaises(InvalidState):
            e.resolve(goal["id"], "s1", "approve", approval_ref="act_abc123", fingerprint=item["fingerprint"])
        with self.assertRaises(InvalidState):
            e.resolve(goal["id"], "s1", "answer", answer="  ")
        e.resolve(goal["id"], "s1", "answer", answer="Lisbon")
        wait_for(lambda: self.state(e, goal["id"]) == DONE, what="done")
        self.assertEqual((self.files(goal["id"]) / "a.txt").read_text(), "owner said: Lisbon\n")
        self.assertEqual(e.inbox(), [])


class ApprovalGateTests(EngineCase):
    def external_goal(self, e):
        return e.create_goal(
            "send",
            [step("demo.external", "pretend to send", writes=["sent.txt"], risk="R3", what="hello")],
        )

    def test_approval_tier_step_never_runs_without_approval(self):
        e = self.engine()
        goal = self.external_goal(e)
        wait_for(lambda: self.state(e, goal["id"]) == NEEDS_OWNER, what="parked")
        time.sleep(0.3)
        self.assertEqual(self.state(e, goal["id"]), NEEDS_OWNER)
        self.assertFalse((self.files(goal["id"]) / "sent.txt").exists())
        item = e.inbox()[0]
        self.assertEqual((item["needs"], item["risk"], item["writes"]), ("approval", "R3", ["sent.txt"]))

    def test_approval_needs_an_audit_ref_and_the_matching_fingerprint(self):
        e = self.engine()
        goal = self.external_goal(e)
        wait_for(lambda: self.state(e, goal["id"]) == NEEDS_OWNER, what="parked")
        fp = e.inbox()[0]["fingerprint"]
        for kwargs in (
            {},  # nothing
            {"approval_ref": "", "fingerprint": fp},
            {"approval_ref": "has space", "fingerprint": fp},
            {"approval_ref": "act_abc123", "fingerprint": "deadbeef"},
            {"approval_ref": "act_abc123"},
        ):
            with self.assertRaises(InvalidState, msg=str(kwargs)):
                e.resolve(goal["id"], "s1", "approve", **kwargs)
        self.assertFalse((self.files(goal["id"]) / "sent.txt").exists())
        e.resolve(goal["id"], "s1", "approve", approval_ref="act_abc123", fingerprint=fp)
        wait_for(lambda: self.state(e, goal["id"]) == DONE, what="done")
        view = e.get_goal(goal["id"])
        self.assertEqual(view["steps"][0]["approval"]["ref"], "act_abc123")
        self.assertIn("approved", (self.dir / goal["id"] / "events.jsonl").read_text())

    def test_rejection_fails_the_step_and_nothing_runs(self):
        e = self.engine()
        goal = self.external_goal(e)
        wait_for(lambda: self.state(e, goal["id"]) == NEEDS_OWNER, what="parked")
        e.resolve(goal["id"], "s1", "reject", approval_ref="act_abc123")
        self.assertEqual(self.state(e, goal["id"]), FAILED)
        time.sleep(0.2)
        self.assertFalse((self.files(goal["id"]) / "sent.txt").exists())

    def test_cannot_resolve_a_step_that_is_not_waiting(self):
        e = self.engine()
        goal = e.create_goal("g", [step("demo.note", writes=["a.txt"], text="x")])
        wait_for(lambda: self.state(e, goal["id"]) == DONE, what="done")
        with self.assertRaises(InvalidState):
            e.resolve(goal["id"], "s1", "approve", approval_ref="act_abc123", fingerprint="x")
        with self.assertRaises(NotFound):
            e.resolve("goal_000000000000", "s1", "reject")
        with self.assertRaises(NotFound):
            e.resolve("../etc", "s1", "reject")

    def test_every_approval_tier_parks_and_r4_is_blocked(self):
        ran = []

        def spy(ctx):
            ran.append(ctx.step["risk"])

        e = self.engine({"x.spy": StepKind(spy, "R0")})
        parked = {}
        for risk in ("R2", "R3"):
            parked[risk] = e.create_goal(risk, [step("x.spy", risk=risk)])["id"]
        for risk in ("R0", "R1"):
            g = e.create_goal(risk, [step("x.spy", risk=risk)])["id"]
            wait_for(lambda g=g: self.state(e, g) == DONE, what=f"{risk} done")
        blocked = e.create_goal("R4", [step("x.spy", risk="R4")])["id"]
        for risk, gid in parked.items():
            wait_for(lambda gid=gid: self.state(e, gid) == NEEDS_OWNER, what=f"{risk} parked")
        wait_for(lambda: self.state(e, blocked) == FAILED, what="R4 blocked")
        self.assertIn("Blocked by policy", e.get_goal(blocked)["steps"][0]["error"])
        time.sleep(0.2)
        self.assertEqual(sorted(ran), ["R0", "R1"], "R2/R3 wait for the owner and R4 never runs")

    def test_edited_declaration_on_disk_invalidates_the_step(self):
        e = self.engine(start=False)
        goal = e.create_goal("g", [step("demo.note", writes=["a.txt"], text="x")])
        path = self.dir / goal["id"] / "goal.json"
        data = json.loads(path.read_text())
        data["steps"][0]["writes"] = ["b.txt"]  # someone widens what the step may write
        path.write_text(json.dumps(data))
        e2 = self.engine()
        wait_for(lambda: self.state(e2, goal["id"]) == FAILED, what="failure")
        self.assertIn("changed after planning", e2.get_goal(goal["id"])["steps"][0]["error"])


class PersistenceTests(EngineCase):
    def test_goals_and_inbox_survive_an_engine_restart(self):
        e1 = self.engine()
        goal = e1.create_goal("g", [step("demo.external", writes=["s.txt"], risk="R3")])
        wait_for(lambda: self.state(e1, goal["id"]) == NEEDS_OWNER, what="parked")
        e1.stop()
        e2 = self.engine()
        self.assertEqual([g["id"] for g in e2.list_goals()], [goal["id"]])
        self.assertEqual([i["goal_id"] for i in e2.inbox()], [goal["id"]])

    def test_interrupted_approval_tier_step_needs_a_fresh_approval(self):
        e1 = self.engine(start=False)
        goal = e1.create_goal("g", [step("demo.external", writes=["s.txt"], risk="R3")])
        path = self.dir / goal["id"] / "goal.json"
        data = json.loads(path.read_text())
        s = data["steps"][0]
        s.update(state=RUNNING, attempts=1, approval={"ref": "act_old", "fingerprint": s["fingerprint"], "at": "x"})
        path.write_text(json.dumps(data))
        e2 = self.engine()
        view = e2.get_goal(goal["id"])
        self.assertEqual(view["steps"][0]["state"], NEEDS_OWNER)
        self.assertIsNone(view["steps"][0]["approval"])
        time.sleep(0.2)
        self.assertFalse((self.files(goal["id"]) / "s.txt").exists())

    def test_corrupt_goal_file_is_set_aside_and_others_still_load(self):
        e1 = self.engine(start=False)
        bad = e1.create_goal("bad", [step("demo.note", writes=["a.txt"], text="x")])
        good = e1.create_goal("good", [step("demo.note", writes=["a.txt"], text="x")])
        (self.dir / bad["id"] / "goal.json").write_text("{not json")
        e2 = self.engine()
        self.assertEqual([g["id"] for g in e2.list_goals()], [good["id"]])
        aside = [p.name for p in (self.dir / bad["id"]).iterdir() if p.name.startswith("goal.json.corrupt-")]
        self.assertEqual(len(aside), 1)
        self.assertFalse((self.dir / bad["id"] / "goal.json").exists())

    def test_second_engine_on_the_same_state_dir_is_refused(self):
        self.engine()
        with self.assertRaises(EngineLocked):
            self.engine()


def read_goal(state_dir, goal_id):
    try:
        return json.loads((state_dir / goal_id / "goal.json").read_text())
    except (OSError, ValueError):
        return None


class KillAndResumeTests(EngineCase):
    """The North Star check: a three-step goal survives the process being killed mid-run."""

    def spawn(self):
        proc = subprocess.Popen(
            [sys.executable, str(ROOT / "conduit_runtime" / "goals.py"), str(self.dir)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )
        self.addCleanup(lambda: proc.poll() is None and proc.kill())
        return proc

    def test_goal_survives_sigkill_mid_run_and_finishes(self):
        planner = self.engine(start=False)  # plans only; the worker processes below do the running
        goal = planner.create_goal(
            "survive a kill",
            [
                step("demo.note", "first", writes=["a.txt"], text="alpha"),
                step("demo.wait_file", "blocked until released", reads=["release.flag"], writes=["b.txt"]),
                step("demo.summarize", "last", reads=["b.txt"], writes=["c.txt"]),
            ],
        )
        gid = goal["id"]

        first = self.spawn()
        wait_for(
            lambda: (g := read_goal(self.dir, gid)) and g["steps"][1]["state"] == RUNNING,
            what="step 2 running in the first process",
        )
        before = read_goal(self.dir, gid)
        self.assertEqual(before["steps"][0]["state"], DONE)
        self.assertEqual(before["steps"][2]["state"], WAITING)

        os.kill(first.pid, signal.SIGKILL)  # no graceful shutdown, no chance to save anything
        first.wait(timeout=10)
        self.assertEqual(first.returncode, -signal.SIGKILL)

        crashed = read_goal(self.dir, gid)
        self.assertEqual(crashed["steps"][1]["state"], RUNNING, "the killed step is left mid-run on disk")
        self.assertFalse((self.files(gid) / "b.txt").exists())

        second = self.spawn()
        resumed = wait_for(
            lambda: (g := read_goal(self.dir, gid)) and g["steps"][1]["attempts"] == 2 and g,
            what="step 2 picked up again by the second process",
        )
        self.assertEqual(resumed["steps"][0]["attempts"], 1, "finished work is not redone")
        self.assertFalse(first.pid == second.pid)

        (self.files(gid) / "release.flag").write_text("go")
        final = wait_for(
            lambda: (g := read_goal(self.dir, gid)) and g["steps"][2]["state"] == DONE and g, what="goal done"
        )
        self.assertEqual([s["state"] for s in final["steps"]], [DONE, DONE, DONE])
        self.assertEqual([s["attempts"] for s in final["steps"]], [1, 2, 1])
        self.assertEqual((self.files(gid) / "a.txt").read_text(), "alpha\n")
        self.assertEqual((self.files(gid) / "b.txt").read_text(), "released after attempt 2\n")
        self.assertEqual((self.files(gid) / "c.txt").read_text(), "summary: 4 word(s)\n")
        events = [json.loads(line)["event"] for line in (self.dir / gid / "events.jsonl").read_text().splitlines()]
        self.assertEqual(events.count("resumed"), 1)
        self.assertEqual(events.count("finished"), 3)
        second.terminate()
        second.wait(timeout=10)

        # A fresh in-process engine reads the finished goal as done: nothing is left to run.
        reader = self.engine()
        self.assertEqual(reader.get_goal(gid)["state"], DONE)
        self.assertEqual(reader.inbox(), [])


if __name__ == "__main__":
    unittest.main()
