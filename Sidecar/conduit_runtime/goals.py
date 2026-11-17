"""Conduit goal engine: durable, resumable plans that run in the background (stdlib only).

A goal is a list of steps. Every step declares, before it can run, what it reads, what it
writes and its risk tier (R0-R4, the same tiers as the app's ``ActionPolicy``):

* R0/R1 run on their own.
* R2/R3 never run until the owner approves *that step*. The engine parks the step as
  ``needs_owner``; the app turns it into an action in its own approval policy and audit trail
  and calls ``resolve`` with that action's id. The engine cannot approve anything itself.
* R4 is hard-blocked and never runs.

State lives in plain files under the state dir, one folder per goal::

    <state>/<goal id>/goal.json     engine state, rewritten atomically after every transition
    <state>/<goal id>/events.jsonl  append-only log of what happened
    <state>/<goal id>/files/        everything the goal makes (the owner can open it)

After a crash or quit, ``start()`` reloads every goal and resumes: a step that was ``running``
goes back to ``waiting`` (steps must be safe to repeat), except approval-tier steps, which go
back to ``needs_owner`` so a half-done external action is never repeated without a fresh yes.
"""

from __future__ import annotations

import fcntl
import hashlib
import json
import os
import re
import sys
import threading
import time
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

SCHEMA_VERSION = 1

RISKS = ("R0", "R1", "R2", "R3", "R4")
APPROVAL_RISKS = frozenset({"R2", "R3"})  # mirrors ActionPolicy.requiresImmediateApproval minus the blocked tier
BLOCKED_RISKS = frozenset({"R4"})  # mirrors ActionPolicy.isHardBlocked

WAITING, RUNNING, NEEDS_OWNER, DONE, FAILED = "waiting", "running", "needs_owner", "done", "failed"
STATES = (WAITING, RUNNING, NEEDS_OWNER, DONE, FAILED)

MAX_STEPS = 20
MAX_PATHS = 10
MAX_PARAMS_BYTES = 10_000
MAX_ANSWER_CHARS = 10_000
MAX_INPUT_CHARS = 200_000
_GOAL_ID = re.compile(r"^goal_[0-9a-f]{12}$")
_STEP_ID = re.compile(r"^s[0-9]{1,2}$")
_APPROVAL_REF = re.compile(r"^[A-Za-z0-9_\-]{3,64}$")
_PATH_PART = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._ \-]{0,79}$")


class GoalError(Exception):
    """Base class; ``code`` is the stable machine-readable reason."""

    code = "goal_error"

    def __init__(self, message: str):
        super().__init__(message)
        self.message = message


class PlanError(GoalError):
    code = "invalid_plan"


class NotFound(GoalError):
    code = "not_found"


class InvalidState(GoalError):
    code = "invalid_state"


class EngineLocked(GoalError):
    code = "engine_locked"


def now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def safe_relative_path(raw: Any, allow_dir: bool = False) -> str:
    """A path inside a goal's ``files/`` folder: relative, no ``..``, no hidden or odd parts.

    With ``allow_dir`` a trailing ``/`` declares a folder scope (anything under it).
    """
    if not isinstance(raw, str) or not raw or len(raw) > 200:
        raise PlanError("paths must be non-empty strings")
    if raw.startswith("/") or "\\" in raw or "\x00" in raw:
        raise PlanError(f"path not allowed: {raw!r}")
    if raw.endswith("/") and allow_dir:
        return safe_relative_path(raw[:-1]) + "/"
    parts = raw.split("/")
    for part in parts:
        if part in ("", ".", "..") or not _PATH_PART.match(part):
            raise PlanError(f"path not allowed: {raw!r}")
    return "/".join(parts)


def step_fingerprint(step: Dict[str, Any]) -> str:
    """Hash of what the owner is approving: the step's kind, declared reads/writes/risk, params."""
    canon = {
        "kind": step["kind"],
        "reads": step["reads"],
        "writes": step["writes"],
        "risk": step["risk"],
        "params": step["params"],
    }
    return hashlib.sha256(json.dumps(canon, sort_keys=True, separators=(",", ":")).encode()).hexdigest()[:16]


# ---------------------------------------------------------------------------------------------
# Step kinds
# ---------------------------------------------------------------------------------------------


class StepContext:
    """What a running step may touch: only the paths it declared, only inside ``files/``."""

    def __init__(
        self,
        files_dir: Path,
        step: Dict[str, Any],
        attempt: int,
        providers: Optional[Dict[str, Any]] = None,
        today: Optional[str] = None,
    ):
        self._files = files_dir
        self._providers = providers or {}
        self.today = today or time.strftime("%Y-%m-%d", time.gmtime())
        self.step = step
        self.attempt = attempt
        self.params: Dict[str, Any] = step["params"]
        self.answer: Optional[str] = step.get("answer")

    def provider(self, name: str) -> Any:
        if name not in self._providers:
            raise KeyError(f"unknown provider {name!r}")
        return self._providers[name]

    def _resolve(self, rel: str, declared: List[str], verb: str) -> Path:
        rel = safe_relative_path(rel)
        if not any(rel == d or (d.endswith("/") and rel.startswith(d)) for d in declared):
            raise PermissionError(f"step did not declare that it {verb} {rel!r}")
        path = (self._files / rel).resolve()
        base = self._files.resolve()
        if path != base and base not in path.parents:
            raise PermissionError("path escapes the goal folder")
        return path

    def read(self, rel: str) -> str:
        return self._resolve(rel, self.step["reads"], "reads").read_text(encoding="utf-8")

    def exists(self, rel: str) -> bool:
        return self._resolve(rel, self.step["reads"], "reads").exists()

    def write(self, rel: str, text: str) -> None:
        path = self._resolve(rel, self.step["writes"], "writes")
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(path.name + ".tmp")
        tmp.write_text(text, encoding="utf-8")
        os.replace(tmp, path)


@dataclass(frozen=True)
class StepKind:
    run: Callable[[StepContext], Optional[str]]
    min_risk: str = "R0"
    asks_owner: bool = False  # needs a typed answer from the owner before it runs
    # Risk floor that depends on the step's params and the available providers (e.g. network use).
    min_risk_for: Optional[Callable[[Dict[str, Any], Dict[str, Any]], str]] = None
    # Text shown to the owner in the inbox, computed from the goal's files when the step parks.
    describe: Optional[Callable[[Path, Dict[str, Any]], Optional[str]]] = None


def _demo_note(ctx: StepContext) -> str:
    ctx.write(ctx.step["writes"][0], str(ctx.params.get("text", "")) + "\n")
    return "wrote note"


def _demo_summarize(ctx: StepContext) -> str:
    text = ctx.read(ctx.step["reads"][0])
    ctx.write(ctx.step["writes"][0], f"summary: {len(text.split())} word(s)\n")
    return "summarised"


def _demo_ask(ctx: StepContext) -> str:
    ctx.write(ctx.step["writes"][0], f"owner said: {ctx.answer}\n")
    return "recorded answer"


def _demo_external(ctx: StepContext) -> str:
    # Stands in for an action that would leave the machine. It only writes a marker file.
    ctx.write(ctx.step["writes"][0], "would have sent: " + str(ctx.params.get("what", "")) + "\n")
    return "marker written (nothing was sent)"


def _demo_fail(ctx: StepContext) -> str:
    raise RuntimeError("demo failure")


def _demo_wait_file(ctx: StepContext) -> str:
    """Blocks (up to ``timeout`` seconds) until the declared read file exists. For restart tests."""
    rel = ctx.step["reads"][0]
    deadline = time.monotonic() + float(ctx.params.get("timeout", 60))
    while not ctx.exists(rel):
        if time.monotonic() > deadline:
            raise TimeoutError("file never appeared")
        time.sleep(0.02)
    ctx.write(ctx.step["writes"][0], f"released after attempt {ctx.attempt}\n")
    return "released"


# Harmless built-ins: no network, no real actions. Real step kinds arrive with later workstreams
# and must be registered here with an honest ``min_risk``.
DEMO_KINDS: Dict[str, StepKind] = {
    "demo.note": StepKind(_demo_note, "R1"),
    "demo.summarize": StepKind(_demo_summarize, "R1"),
    "demo.ask": StepKind(_demo_ask, "R0", asks_owner=True),
    "demo.external": StepKind(_demo_external, "R3"),
    "demo.fail": StepKind(_demo_fail, "R1"),
    "demo.wait_file": StepKind(_demo_wait_file, "R1"),
}


# ---------------------------------------------------------------------------------------------
# Engine
# ---------------------------------------------------------------------------------------------


class GoalEngine:
    def __init__(
        self,
        state_dir: str | os.PathLike,
        registry: Optional[Dict[str, StepKind]] = None,
        poll_interval: float = 0.05,
        providers: Optional[Dict[str, Any]] = None,
    ):
        self.root = Path(state_dir)
        if registry is None:
            try:
                from goal_steps import STEP_KINDS, default_providers
            except ImportError:
                from conduit_runtime.goal_steps import STEP_KINDS, default_providers  # type: ignore
            registry = {**DEMO_KINDS, **STEP_KINDS}
            providers = default_providers() if providers is None else providers
        self.registry = dict(registry)
        self.providers = dict(providers or {})
        self.poll_interval = poll_interval
        self._lock = threading.RLock()
        self._wake = threading.Event()
        self._stop = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self._lock_fd: Optional[int] = None
        self._goals: Dict[str, Dict[str, Any]] = {}

    # -- lifecycle ---------------------------------------------------------------------------

    def start(self) -> None:
        """Take the state-dir lock, reload goals from disk, resume interrupted steps, start the worker."""
        if self._thread and self._thread.is_alive():
            return
        self.root.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd = os.open(self.root / "engine.lock", os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(fd)
            raise EngineLocked("another engine already owns this state directory") from None
        self._lock_fd = fd
        self._stop.clear()
        with self._lock:
            self._load_all()
            self._resume_interrupted()
        self._thread = threading.Thread(target=self._loop, name="goal-engine", daemon=True)
        self._thread.start()

    def stop(self, timeout: float = 5.0) -> None:
        """Graceful stop; a step already running finishes first. Releases the state-dir lock."""
        self._stop.set()
        self._wake.set()
        if self._thread:
            self._thread.join(timeout)
        if self._lock_fd is not None:
            try:
                fcntl.flock(self._lock_fd, fcntl.LOCK_UN)
            finally:
                os.close(self._lock_fd)
                self._lock_fd = None

    # -- persistence -------------------------------------------------------------------------

    def _goal_dir(self, goal_id: str) -> Path:
        if not _GOAL_ID.match(goal_id):
            raise NotFound("unknown goal")
        return self.root / goal_id

    def _save(self, goal: Dict[str, Any]) -> None:
        gdir = self._goal_dir(goal["id"])
        gdir.mkdir(parents=True, exist_ok=True, mode=0o700)
        (gdir / "files").mkdir(exist_ok=True, mode=0o700)
        goal["updated_at"] = now_iso()
        tmp = gdir / "goal.json.tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(goal, fh, indent=2, sort_keys=True)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, gdir / "goal.json")

    def _event(self, goal_id: str, kind: str, **fields: Any) -> None:
        line = json.dumps({"at": now_iso(), "event": kind, **fields}, sort_keys=True)
        with open(self._goal_dir(goal_id) / "events.jsonl", "a", encoding="utf-8") as fh:
            fh.write(line + "\n")
            fh.flush()
            os.fsync(fh.fileno())

    def _load_all(self) -> None:
        self._goals = {}
        for entry in sorted(self.root.iterdir()) if self.root.exists() else []:
            if not entry.is_dir() or not _GOAL_ID.match(entry.name):
                continue
            path = entry / "goal.json"
            if not path.exists():
                continue
            try:
                goal = json.loads(path.read_text(encoding="utf-8"))
                self._validate_loaded(goal, entry.name)
            except (OSError, ValueError, KeyError, TypeError):
                aside = entry / f"goal.json.corrupt-{int(time.time())}"
                try:
                    os.replace(path, aside)
                except OSError:
                    pass
                print(f"goal {entry.name}: goal.json unreadable; kept as {aside.name}", file=sys.stderr, flush=True)
                continue
            self._goals[goal["id"]] = goal

    @staticmethod
    def _validate_loaded(goal: Dict[str, Any], dirname: str) -> None:
        if goal["id"] != dirname or not isinstance(goal["steps"], list) or not goal["steps"]:
            raise ValueError("bad goal")
        for step in goal["steps"]:
            if step["state"] not in STATES or step["risk"] not in RISKS or not _STEP_ID.match(step["id"]):
                raise ValueError("bad step")
            for key in ("kind", "title", "reads", "writes", "params"):
                step[key]  # noqa: B018 - presence check; KeyError means corrupt

    def _resume_interrupted(self) -> None:
        for goal in self._goals.values():
            changed = False
            for step in goal["steps"]:
                if step["state"] != RUNNING:
                    continue
                if step["risk"] in APPROVAL_RISKS:
                    # Possibly half-done external action: never repeat it without a fresh yes.
                    step["state"] = NEEDS_OWNER
                    step["needs"] = "approval"
                    step["approval"] = None
                    step["note"] = "Interrupted by a restart; confirm before it runs again."
                    self._event(goal["id"], "resumed_needs_approval", step=step["id"])
                else:
                    step["state"] = WAITING
                    self._event(goal["id"], "resumed", step=step["id"], attempts=step["attempts"])
                changed = True
            if changed:
                self._save(goal)

    # -- planning ----------------------------------------------------------------------------

    def create_goal(self, title: Any, steps: Any, inputs: Optional[Dict[str, str]] = None) -> Dict[str, Any]:
        """``inputs`` maps relative file names to text written into the goal's files/ (profile, CV)."""
        if not isinstance(title, str) or not title.strip() or len(title) > 200:
            raise PlanError("title must be 1-200 characters")
        if not isinstance(steps, list) or not 1 <= len(steps) <= MAX_STEPS:
            raise PlanError(f"a goal needs 1-{MAX_STEPS} steps")
        built = [self._build_step(i + 1, raw) for i, raw in enumerate(steps)]
        goal = {
            "schema": SCHEMA_VERSION,
            "id": "goal_" + uuid.uuid4().hex[:12],
            "title": title.strip(),
            "created_at": now_iso(),
            "updated_at": now_iso(),
            "steps": built,
        }
        written = {}
        for name, text in (inputs or {}).items():
            if not isinstance(text, str) or len(text) > MAX_INPUT_CHARS:
                raise PlanError("inputs must be text of at most 200000 characters")
            written[safe_relative_path(name)] = text
        with self._lock:
            self._save(goal)
            for name, text in written.items():
                target = self._goal_dir(goal["id"]) / "files" / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(text, encoding="utf-8")
            self._event(goal["id"], "created", title=goal["title"], steps=len(built))
            self._goals[goal["id"]] = goal
        self._wake.set()
        return self._view(goal)

    def _build_step(self, number: int, raw: Any) -> Dict[str, Any]:
        if not isinstance(raw, dict):
            raise PlanError("each step must be an object")
        kind = raw.get("kind")
        spec = self.registry.get(kind) if isinstance(kind, str) else None
        if spec is None:
            raise PlanError(f"unknown step kind: {kind!r}")
        title = raw.get("title")
        if not isinstance(title, str) or not title.strip() or len(title) > 200:
            raise PlanError("step title must be 1-200 characters")
        # The declaration is mandatory: no declaration, no step.
        for key in ("reads", "writes", "risk"):
            if key not in raw:
                raise PlanError(f"step {number} must declare {key}")
        risk = raw["risk"]
        if risk not in RISKS:
            raise PlanError(f"step {number}: risk must be one of {', '.join(RISKS)}")
        floor = spec.min_risk
        if spec.min_risk_for is not None:
            raw_params = raw.get("params", {})
            dyn = spec.min_risk_for(raw_params if isinstance(raw_params, dict) else {}, self.providers)
            floor = max(floor, dyn, key=RISKS.index)
        if RISKS.index(risk) < RISKS.index(floor):
            raise PlanError(f"step {number}: {kind} is at least {floor}; it cannot declare {risk}")
        reads = self._paths(raw["reads"], "reads", number)
        writes = self._paths(raw["writes"], "writes", number, allow_dir=True)
        params = raw.get("params", {})
        if not isinstance(params, dict) or len(json.dumps(params)) > MAX_PARAMS_BYTES:
            raise PlanError("params must be a small object")
        step = {
            "id": f"s{number}",
            "title": title.strip(),
            "kind": kind,
            "reads": reads,
            "writes": writes,
            "risk": risk,
            "params": params,
            "state": WAITING,
            "needs": None,
            "approval": None,
            "answer": None,
            "attempts": 0,
            "result": None,
            "error": None,
            "note": None,
        }
        step["fingerprint"] = step_fingerprint(step)
        return step

    @staticmethod
    def _paths(raw: Any, name: str, number: int, allow_dir: bool = False) -> List[str]:
        if not isinstance(raw, list) or len(raw) > MAX_PATHS:
            raise PlanError(f"step {number}: {name} must be a list of up to {MAX_PATHS} paths")
        return [safe_relative_path(p, allow_dir) for p in raw]

    # -- views -------------------------------------------------------------------------------

    @staticmethod
    def goal_state(goal: Dict[str, Any]) -> str:
        steps = goal["steps"]
        if any(s["state"] == FAILED for s in steps):
            return FAILED
        if all(s["state"] == DONE for s in steps):
            return DONE
        current = next(s for s in steps if s["state"] != DONE)
        return current["state"]

    def _view(self, goal: Dict[str, Any]) -> Dict[str, Any]:
        out = json.loads(json.dumps(goal))
        out["state"] = self.goal_state(goal)
        return out

    def get_goal(self, goal_id: str) -> Dict[str, Any]:
        with self._lock:
            goal = self._goals.get(goal_id)
            if goal is None:
                raise NotFound("unknown goal")
            return self._view(goal)

    def list_goals(self) -> List[Dict[str, Any]]:
        with self._lock:
            return [self._view(g) for g in sorted(self._goals.values(), key=lambda g: g["created_at"])]

    def inbox(self) -> List[Dict[str, Any]]:
        """Everything waiting on the owner, derived from state so it survives restarts."""
        items = []
        with self._lock:
            for goal in sorted(self._goals.values(), key=lambda g: g["created_at"]):
                for step in goal["steps"]:
                    if step["state"] != NEEDS_OWNER:
                        continue
                    items.append(
                        {
                            "id": f"{goal['id']}:{step['id']}",
                            "goal_id": goal["id"],
                            "goal_title": goal["title"],
                            "step_id": step["id"],
                            "step_title": step["title"],
                            "needs": step["needs"],
                            "risk": step["risk"],
                            "reads": step["reads"],
                            "writes": step["writes"],
                            "fingerprint": step["fingerprint"],
                            "question": self._question(goal, step),
                            "note": step["note"],
                        }
                    )
        return items

    def _question(self, goal: Dict[str, Any], step: Dict[str, Any]) -> Optional[str]:
        if step["needs"] != "answer":
            return None
        spec = self.registry.get(step["kind"])
        if spec and spec.describe:
            try:
                text = spec.describe(self._goal_dir(goal["id"]) / "files", step)
            except Exception:
                text = None
            if text:
                return text
        return step["params"].get("question")

    # -- owner decisions ---------------------------------------------------------------------

    def resolve(
        self,
        goal_id: str,
        step_id: str,
        decision: Any,
        *,
        approval_ref: Any = None,
        fingerprint: Any = None,
        answer: Any = None,
    ) -> Dict[str, Any]:
        """Apply an owner decision to a step that is waiting on them.

        ``approve`` needs ``approval_ref`` (the id of the action the app approved in its own
        policy and audit trail) and the step's ``fingerprint``; ``answer`` needs text.
        """
        with self._lock:
            goal = self._goals.get(goal_id) if _GOAL_ID.match(goal_id or "") else None
            if goal is None:
                raise NotFound("unknown goal")
            step = next((s for s in goal["steps"] if s["id"] == step_id), None)
            if step is None:
                raise NotFound("unknown step")
            if step["state"] != NEEDS_OWNER:
                raise InvalidState("that step is not waiting on the owner")

            if decision == "approve":
                if step["needs"] != "approval":
                    raise InvalidState("that step needs an answer, not an approval")
                if not isinstance(approval_ref, str) or not _APPROVAL_REF.match(approval_ref):
                    raise InvalidState("approval needs the id of the approved action")
                if fingerprint != step["fingerprint"]:
                    raise InvalidState("the step changed since it was proposed; review it again")
                step["approval"] = {"ref": approval_ref, "fingerprint": step["fingerprint"], "at": now_iso()}
                step["state"], step["needs"], step["note"] = WAITING, None, None
                self._event(goal_id, "approved", step=step_id, approval_ref=approval_ref)
            elif decision == "reject":
                step["state"], step["needs"] = FAILED, None
                step["error"] = "Rejected by the owner"
                ref = approval_ref if isinstance(approval_ref, str) and _APPROVAL_REF.match(approval_ref) else None
                self._event(goal_id, "rejected", step=step_id, approval_ref=ref)
            elif decision == "answer":
                if step["needs"] != "answer":
                    raise InvalidState("that step needs an approval, not an answer")
                if not isinstance(answer, str) or not answer.strip() or len(answer) > MAX_ANSWER_CHARS:
                    raise InvalidState("answer must be 1-10000 characters")
                step["answer"] = answer.strip()
                step["state"], step["needs"] = WAITING, None
                self._event(goal_id, "answered", step=step_id)
            else:
                raise InvalidState("decision must be approve, reject or answer")
            self._save(goal)
            view = self._view(goal)
        self._wake.set()
        return view

    # -- worker ------------------------------------------------------------------------------

    def _loop(self) -> None:
        while not self._stop.is_set():
            try:
                progressed = self._tick()
            except Exception as exc:  # the worker must never die silently
                print(f"goal engine tick failed: {type(exc).__name__}: {exc}", file=sys.stderr, flush=True)
                progressed = False
            if not progressed:
                self._wake.wait(self.poll_interval)
                self._wake.clear()

    def _tick(self) -> bool:
        """Advance at most one step. Returns True if something changed."""
        with self._lock:
            for goal in list(self._goals.values()):
                step = next((s for s in goal["steps"] if s["state"] != DONE), None)
                if step is None or step["state"] != WAITING:
                    continue
                if self._gate(goal, step):
                    return True
                spec = self.registry[step["kind"]]
                step["state"] = RUNNING
                step["attempts"] += 1
                attempt = step["attempts"]
                self._save(goal)
                self._event(goal["id"], "started", step=step["id"], attempt=attempt)
                snapshot = json.loads(json.dumps(step))
                files_dir = self._goal_dir(goal["id"]) / "files"
                break
            else:
                return False
        # Run outside the lock so the HTTP side stays responsive.
        try:
            result = spec.run(StepContext(files_dir, snapshot, attempt, self.providers))
            error = None
        except Exception as exc:
            result, error = None, f"{type(exc).__name__}: {exc}"
        with self._lock:
            if error is None:
                step["state"], step["result"], step["error"] = DONE, result, None
                self._event(goal["id"], "finished", step=step["id"])
            else:
                step["state"], step["error"] = FAILED, error[:500]
                self._event(goal["id"], "failed", step=step["id"], error=error[:500])
            self._save(goal)
        return True

    def _gate(self, goal: Dict[str, Any], step: Dict[str, Any]) -> bool:
        """Policy gate before a waiting step may run. True if it was parked or failed instead."""
        spec = self.registry.get(step["kind"])
        if spec is None:
            step["state"], step["error"] = FAILED, f"unknown step kind: {step['kind']}"
        elif step_fingerprint(step) != step.get("fingerprint"):
            step["state"], step["error"] = FAILED, "step declaration changed after planning"
        elif step["risk"] in BLOCKED_RISKS:
            step["state"], step["error"] = FAILED, "Blocked by policy (R4)"
        elif step["risk"] in APPROVAL_RISKS and not self._approval_valid(step):
            step["state"], step["needs"] = NEEDS_OWNER, "approval"
            step["note"] = step["note"] or "Needs your approval before it runs."
        elif spec.asks_owner and not step["answer"]:
            step["state"], step["needs"] = NEEDS_OWNER, "answer"
        else:
            return False
        self._event(goal["id"], step["state"], step=step["id"], needs=step.get("needs"), error=step["error"])
        self._save(goal)
        return True

    @staticmethod
    def _approval_valid(step: Dict[str, Any]) -> bool:
        approval = step.get("approval")
        return bool(approval) and approval.get("fingerprint") == step["fingerprint"] and bool(approval.get("ref"))


def run_worker(state_dir: str) -> None:
    """Run an engine until killed. Used by the restart test to get a real process to SIGKILL."""
    engine = GoalEngine(state_dir)
    engine.start()
    while True:
        time.sleep(0.2)


if __name__ == "__main__":
    run_worker(sys.argv[1])
