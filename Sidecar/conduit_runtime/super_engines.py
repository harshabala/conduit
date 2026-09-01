#!/usr/bin/env python3
"""Conduit super-engines: Hermes agent, CUA status, Dayflow DB bridge."""

from __future__ import annotations

import json
import os
import signal
import shutil
import sqlite3
import subprocess
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple


def which(cmd: str) -> Optional[str]:
    return shutil.which(cmd)


def _extra_bin_dirs() -> List[Path]:
    """Search order for bundled / user-local agent binaries."""
    dirs: List[Path] = []
    # Explicit env (set by Conduit.app RuntimeManager)
    for key in ("CONDUIT_BIN_DIR", "CONDUIT_RESOURCES_BIN"):
        raw = os.environ.get(key)
        if raw:
            dirs.append(Path(raw))
    # Alongside this module: …/Resources/Sidecar/… or …/bin
    here = Path(__file__).resolve()
    for p in (
        here.parents[2] / "bin",  # Resources/bin when packaged
        here.parents[1] / "bin",
        Path.home() / ".local" / "bin",
        Path.home() / ".cargo" / "bin",
        Path("/opt/homebrew/bin"),
        Path("/usr/local/bin"),
    ):
        dirs.append(p)
    # de-dupe preserve order
    seen = set()
    out: List[Path] = []
    for d in dirs:
        s = str(d)
        if s not in seen:
            seen.add(s)
            out.append(d)
    return out


def ensure_path() -> None:
    """Prepend known bin dirs so which() finds bundled cua-driver / hermes."""
    parts = [str(d) for d in _extra_bin_dirs() if d.is_dir()]
    cur = os.environ.get("PATH", "")
    os.environ["PATH"] = os.pathsep.join(parts + ([cur] if cur else []))


ensure_path()


def resolve_bin(name: str) -> Optional[str]:
    found = which(name)
    if found:
        return found
    for d in _extra_bin_dirs():
        candidate = d / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    return None


def hermes_bin() -> Optional[str]:
    return resolve_bin("hermes")


@dataclass
class HermesRunSlot:
    process: Optional[subprocess.Popen] = None
    process_group_id: Optional[int] = None
    cancel_requested: bool = False
    terminal_status: Optional[str] = None
    detail: str = ""
    reserved: bool = False
    termination_in_progress: bool = False
    created_at: float = 0.0
    updated_at: float = 0.0
    terminal_at: Optional[float] = None


def _process_group_exists(process_group_id: int) -> bool:
    try:
        os.killpg(process_group_id, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def _owned_group_stopped(
    process: subprocess.Popen,
    process_group_id: int,
) -> bool:
    return process.poll() is not None and not _process_group_exists(process_group_id)


def _wait_for_owned_group(
    process: subprocess.Popen,
    process_group_id: int,
    timeout: float,
) -> bool:
    deadline = time.monotonic() + max(0.0, timeout)
    if process.poll() is None:
        try:
            process.wait(timeout=max(0.0, timeout))
        except subprocess.TimeoutExpired:
            pass
        except Exception:
            return _owned_group_stopped(process, process_group_id)
    while not _owned_group_stopped(process, process_group_id):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return False
        time.sleep(min(0.01, remaining))
    return True


def _terminate_process(
    process: subprocess.Popen,
    *,
    process_group_id: int,
    term_grace_seconds: float = 2.0,
    kill_grace_seconds: float = 2.0,
) -> str:
    """Stop an explicitly owned Hermes process group."""
    if process_group_id != process.pid:
        return "termination_failed"
    if _owned_group_stopped(process, process_group_id):
        return "already_exited"

    try:
        os.killpg(process_group_id, signal.SIGTERM)
    except ProcessLookupError:
        if _owned_group_stopped(process, process_group_id):
            return "already_exited"
    except Exception:
        pass
    if _wait_for_owned_group(process, process_group_id, term_grace_seconds):
        return "confirmed_stopped"

    try:
        os.killpg(process_group_id, signal.SIGKILL)
    except ProcessLookupError:
        if _owned_group_stopped(process, process_group_id):
            return "confirmed_stopped"
    except Exception:
        pass
    return (
        "confirmed_stopped"
        if _wait_for_owned_group(process, process_group_id, kill_grace_seconds)
        else "termination_failed"
    )


def _cancellation_payload(
    run_id: Optional[str],
    status: str,
    detail: str = "",
) -> Dict[str, Any]:
    messages = {
        "confirmed_stopped": "Hermes stopped.",
        "already_exited": "Hermes had already exited.",
        "pending": "Hermes cancellation is pending process registration.",
        "termination_failed": "Hermes is still running after TERM and KILL. Retry stopping it.",
        "not_found": "No Hermes run ID was provided.",
    }
    confirmed = status in {"confirmed_stopped", "already_exited"}
    return {
        "run_id": run_id,
        "status": status,
        "confirmed": confirmed,
        "retryable": status in {"pending", "termination_failed"},
        "message": detail or messages[status],
    }


class HermesRunRegistry:
    """Owns Hermes run reservations, processes, and durable cancellation intent."""

    def __init__(
        self,
        *,
        term_grace_seconds: float = 2.0,
        kill_grace_seconds: float = 2.0,
        tombstone_ttl_seconds: float = 600.0,
        max_tombstones: int = 2048,
        clock=time.monotonic,
    ) -> None:
        self._condition = threading.Condition(threading.Lock())
        self._slots: Dict[str, HermesRunSlot] = {}
        self._term_grace_seconds = term_grace_seconds
        self._kill_grace_seconds = kill_grace_seconds
        self._tombstone_ttl_seconds = max(0.0, tombstone_ttl_seconds)
        self._max_tombstones = max(0, max_tombstones)
        self._clock = clock

    def reserve(self, run_id: str) -> bool:
        key = run_id.strip()
        if not key:
            return False
        with self._condition:
            self._prune_locked()
            slot = self._slots.get(key)
            if slot is None:
                self._slots[key] = self._new_slot(reserved=True)
                return True
            if (
                slot.process is None
                and slot.cancel_requested
                and not slot.reserved
                and slot.terminal_status == "pending"
            ):
                slot.reserved = True
                slot.terminal_status = None
                slot.terminal_at = None
                slot.updated_at = self._clock()
                return True
            if (
                slot.process is None
                and not slot.reserved
                and slot.terminal_status in {"confirmed_stopped", "already_exited"}
            ):
                self._slots[key] = self._new_slot(reserved=True)
                return True
            return False

    def register(
        self,
        run_id: str,
        process: subprocess.Popen,
        process_group_id: int,
    ) -> str:
        key = run_id.strip()
        with self._condition:
            self._prune_locked()
            slot = self._slots.get(key)
            if slot is None or not slot.reserved:
                return "unreserved_run_id"
            if slot.process is not None:
                return "duplicate_run_id"
            if process_group_id != process.pid:
                return "invalid_process_group"

            slot.process = process
            slot.process_group_id = process_group_id
            slot.terminal_status = None
            slot.terminal_at = None
            slot.detail = ""
            slot.updated_at = self._clock()
            if not slot.cancel_requested:
                self._condition.notify_all()
                return "registered"
            slot.termination_in_progress = True

        status = self._terminate(process, process_group_id)
        self._complete_termination(key, slot, process, status)
        return status

    def cancel(self, run_id: Optional[str]) -> Dict[str, Any]:
        key = run_id.strip() if isinstance(run_id, str) else ""
        if not key:
            return _cancellation_payload(run_id, "not_found")

        with self._condition:
            self._prune_locked()
            slot = self._slots.get(key)
            if slot is None:
                now = self._clock()
                slot = self._new_slot(
                    cancel_requested=True,
                    terminal_status="pending",
                    terminal_at=now,
                )
                self._slots[key] = slot
                self._prune_locked()
                self._condition.notify_all()
                return _cancellation_payload(key, "pending")

            slot.cancel_requested = True
            slot.updated_at = self._clock()
            if slot.process is None:
                if slot.terminal_status in {"confirmed_stopped", "already_exited"}:
                    return _cancellation_payload(key, slot.terminal_status, slot.detail)
                slot.terminal_status = "pending"
                slot.terminal_at = self._clock()
                slot.detail = ""
                self._prune_locked()
                self._condition.notify_all()
                return _cancellation_payload(key, "pending")

            if slot.termination_in_progress:
                while slot.termination_in_progress:
                    self._condition.wait()
                status = slot.terminal_status or "termination_failed"
                return _cancellation_payload(key, status, slot.detail)

            slot.termination_in_progress = True
            process = slot.process
            process_group_id = slot.process_group_id
            if process_group_id is None:
                slot.termination_in_progress = False
                return _cancellation_payload(key, "termination_failed")

        status = self._terminate(process, process_group_id)
        detail = self._complete_termination(key, slot, process, status)
        return _cancellation_payload(key, status, detail)

    def finish(self, run_id: str, process: subprocess.Popen) -> bool:
        """Release a process only after its parent and process group exit."""
        key = run_id.strip()
        with self._condition:
            slot = self._slots.get(key)
            if (
                slot is None
                or slot.process is not process
                or slot.termination_in_progress
                or slot.process_group_id is None
                or not _owned_group_stopped(process, slot.process_group_id)
            ):
                return False
            slot.process = None
            slot.process_group_id = None
            slot.reserved = False
            if slot.terminal_status not in {"confirmed_stopped", "already_exited"}:
                slot.terminal_status = "already_exited"
                slot.detail = "Hermes had already exited."
            now = self._clock()
            slot.updated_at = now
            slot.terminal_at = now
            self._prune_locked()
            self._condition.notify_all()
            return True

    def abandon_reservation(self, run_id: str) -> None:
        """Release a pre-launch reservation when no process was created."""
        key = run_id.strip()
        with self._condition:
            slot = self._slots.get(key)
            if slot is None or slot.process is not None or slot.termination_in_progress:
                return
            if slot.cancel_requested:
                slot.reserved = False
                slot.terminal_status = "already_exited"
                slot.detail = "Hermes never started."
                now = self._clock()
                slot.updated_at = now
                slot.terminal_at = now
            else:
                self._slots.pop(key, None)
            self._prune_locked()
            self._condition.notify_all()

    def fail_before_launch(self, run_id: str, detail: str) -> Dict[str, Any]:
        """Confirm that a reserved run ended before any process was created."""
        key = run_id.strip()
        with self._condition:
            self._prune_locked()
            slot = self._slots.get(key)
            if (
                slot is None
                or not slot.reserved
                or slot.process is not None
                or slot.termination_in_progress
            ):
                return _cancellation_payload(
                    key,
                    "termination_failed",
                    "Hermes pre-launch state could not be confirmed.",
                )

            now = self._clock()
            slot.process_group_id = None
            slot.reserved = False
            slot.terminal_status = "already_exited"
            slot.detail = detail or "Hermes never started."
            slot.updated_at = now
            slot.terminal_at = now
            self._prune_locked()
            self._condition.notify_all()
            return _cancellation_payload(key, "already_exited", slot.detail)

    def _terminate(self, process: subprocess.Popen, process_group_id: int) -> str:
        return _terminate_process(
            process,
            process_group_id=process_group_id,
            term_grace_seconds=self._term_grace_seconds,
            kill_grace_seconds=self._kill_grace_seconds,
        )

    def _complete_termination(
        self,
        run_id: str,
        expected_slot: HermesRunSlot,
        process: subprocess.Popen,
        status: str,
    ) -> str:
        with self._condition:
            slot = self._slots.get(run_id)
            if slot is not expected_slot or slot.process is not process:
                return "Hermes cancellation state changed unexpectedly."
            slot.termination_in_progress = False
            slot.terminal_status = status
            now = self._clock()
            slot.updated_at = now
            slot.terminal_at = now
            if status == "termination_failed":
                slot.detail = (
                    "Hermes is still running after TERM and KILL. Retry stopping it."
                )
            else:
                slot.process = None
                slot.process_group_id = None
                slot.reserved = False
                slot.detail = (
                    "Hermes stopped."
                    if status == "confirmed_stopped"
                    else "Hermes had already exited."
                )
            self._prune_locked()
            self._condition.notify_all()
            return slot.detail

    def _new_slot(self, **kwargs) -> HermesRunSlot:
        now = self._clock()
        return HermesRunSlot(created_at=now, updated_at=now, **kwargs)

    def _prune_locked(self) -> None:
        now = self._clock()

        def removable(slot: HermesRunSlot) -> bool:
            return (
                slot.process is None
                and not slot.reserved
                and not slot.termination_in_progress
                and slot.terminal_status
                in {"pending", "confirmed_stopped", "already_exited"}
            )

        for key, slot in list(self._slots.items()):
            reference = slot.terminal_at or slot.updated_at
            if removable(slot) and now - reference >= self._tombstone_ttl_seconds:
                self._slots.pop(key, None)

        tombstones = sorted(
            (
                (key, slot)
                for key, slot in self._slots.items()
                if removable(slot)
            ),
            key=lambda item: item[1].terminal_at or item[1].updated_at,
        )
        excess = len(tombstones) - self._max_tombstones
        for key, _slot in tombstones[: max(0, excess)]:
            self._slots.pop(key, None)


_HERMES_RUN_REGISTRY = HermesRunRegistry()


def cancel_hermes_run(run_id: Optional[str]) -> Dict[str, Any]:
    return _HERMES_RUN_REGISTRY.cancel(run_id)


def cua_driver_bin() -> Optional[str]:
    return resolve_bin("cua-driver")


def run_cmd(args: List[str], timeout: int = 120) -> Tuple[int, str, str]:
    try:
        env = os.environ.copy()
        p = subprocess.run(
            args,
            capture_output=True,
            text=True,
            timeout=timeout,
            env=env,
        )
        return p.returncode, p.stdout or "", p.stderr or ""
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"
    except FileNotFoundError:
        return 127, "", "not found"


def hermes_status() -> Dict[str, Any]:
    path = hermes_bin()
    if not path:
        return {"installed": False, "path": None, "version": None}
    code, out, err = run_cmd([path, "version"], timeout=20)
    version = next(
        (line.strip() for line in (out or "").splitlines() if line.strip()),
        None,
    )
    if version is None:
        version = next(
            (line.strip() for line in (err or "").splitlines() if line.strip()),
            None,
        )
    detail = (out or err).strip()[:500]
    if code != 0 or not version:
        return {
            "installed": False,
            "path": None,
            "version": None,
            "detail": detail or "Hermes version could not be verified.",
        }
    return {
        "installed": True,
        "path": path,
        "version": version,
        "detail": detail,
    }


def cua_status() -> Dict[str, Any]:
    path = cua_driver_bin()
    hermes = hermes_bin()
    detail = ""
    source = None
    if path:
        # Classify source for Super UI
        if "/Contents/Resources/bin/" in path or path.endswith("/Resources/bin/cua-driver"):
            source = "bundled"
        elif "/.local/bin/" in path:
            source = "user_local"
        else:
            source = "path"
    if hermes:
        code, out, err = run_cmd([hermes, "computer-use", "status"], timeout=30)
        detail = (out or err).strip()[:800]
    return {
        "installed": path is not None,
        "path": path,
        "source": source,
        "hermes_status": detail,
        "note": (
            "CUA driver ready"
            if path
            else "Not found. Ship via dist Resources/bin or run install once."
        ),
    }


def install_cua_via_hermes() -> Dict[str, Any]:
    # Prefer no-op if already present (bundled or user install)
    existing = cua_driver_bin()
    if existing:
        return {
            "ok": True,
            "message": f"cua-driver already available at {existing}",
            "cua_after": cua_status(),
        }
    hermes = hermes_bin()
    if not hermes:
        return {
            "ok": False,
            "message": (
                "Hermes not installed and cua-driver not bundled. "
                "Rebuild Conduit with cua-driver on PATH, or install Hermes + computer-use."
            ),
        }
    code, out, err = run_cmd([hermes, "computer-use", "install"], timeout=600)
    return {
        "ok": code == 0,
        "code": code,
        "stdout": (out or "")[:2000],
        "stderr": (err or "")[:2000],
        "cua_after": cua_status(),
    }


def _subprocess_text(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, (bytes, bytearray)):
        return bytes(value).decode("utf-8", errors="replace")
    return str(value)


def hermes_chat(
    prompt: str,
    *,
    model: Optional[str] = None,
    toolsets: Optional[str] = None,
    computer_use: bool = False,
    timeout: int = 180,
    run_id: Optional[str] = None,
) -> Dict[str, Any]:
    key = run_id.strip() if isinstance(run_id, str) else ""
    if not key:
        return {
            "ok": False,
            "error": "invalid_run_id",
            "message": "A non-empty run_id is required.",
            "text": "",
            "engine": "hermes",
        }

    reserved = _HERMES_RUN_REGISTRY.reserve(key)
    if not reserved:
        return {
            "ok": False,
            "error": "duplicate_run_id",
            "text": "",
            "engine": "hermes",
        }

    hermes = hermes_bin()
    if not hermes:
        detail = "Hermes is not installed."
        termination_result = _HERMES_RUN_REGISTRY.fail_before_launch(key, detail)
        return {
            "ok": False,
            "code": 127,
            "error": "hermes_not_installed",
            "text": detail,
            "stderr": detail,
            "engine": "hermes",
            "termination": termination_result,
        }

    args = [hermes, "chat", "-Q", "-q", prompt]
    if model:
        args.extend(["-m", model])
    ts = toolsets
    if computer_use:
        # enable computer_use toolset when requested
        ts = (ts + ",computer_use") if ts else "computer_use"
    if ts:
        args.extend(["-t", ts])

    process: Optional[subprocess.Popen] = None
    code = 127
    out = ""
    err = ""
    error_code: Optional[str] = None
    primary_failure: Optional[Tuple[int, str, str]] = None
    failure_message: Optional[str] = None
    termination_result: Optional[Dict[str, Any]] = None
    registry_registered = False
    try:
        process = subprocess.Popen(
            args,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=os.environ.copy(),
            start_new_session=True,
        )
        registration = _HERMES_RUN_REGISTRY.register(key, process, process.pid)
        registry_registered = registration in {
            "registered",
            "termination_failed",
            "confirmed_stopped",
            "already_exited",
        }

        if registration == "termination_failed":
            primary_failure = (
                130,
                "cancelled",
                "Hermes was cancelled before execution began.",
            )
            code = 124
            error_code = "termination_failed"
            termination_result = _cancellation_payload(key, registration)
            err = "Hermes cancellation failed; process is still running."
        elif registration in {"confirmed_stopped", "already_exited"}:
            code = 130
            error_code = "cancelled"
            termination_result = _cancellation_payload(key, registration)
            err = "Hermes was cancelled before execution began."
        elif registration in {
            "duplicate_run_id",
            "unreserved_run_id",
            "invalid_process_group",
        }:
            direct_cleanup = _terminate_process(
                process,
                process_group_id=process.pid,
            )
            if direct_cleanup == "termination_failed":
                termination_result = _cancellation_payload(key, direct_cleanup)
            _HERMES_RUN_REGISTRY.abandon_reservation(key)
            code = 125
            error_code = registration
            err = registration
        else:
            try:
                captured_out, captured_err = process.communicate(timeout=timeout)
                out = _subprocess_text(captured_out)
                err = _subprocess_text(captured_err)
                code = process.returncode
            except subprocess.TimeoutExpired as exc:
                out = _subprocess_text(getattr(exc, "output", None))
                err = _subprocess_text(getattr(exc, "stderr", None))
                primary_failure = (
                    124,
                    "timeout",
                    "Hermes execution timed out.",
                )
                termination_result = _HERMES_RUN_REGISTRY.cancel(key)
                if termination_result["status"] == "termination_failed":
                    error_code = "termination_failed"
                    err += "Hermes process survived TERM and KILL."
                else:
                    error_code = "timeout"
                    try:
                        complete_out, complete_err = process.communicate(timeout=2)
                        out = _subprocess_text(complete_out)
                        err = _subprocess_text(complete_err)
                    except subprocess.TimeoutExpired as follow_up:
                        out = _subprocess_text(getattr(follow_up, "output", None))
                        err = _subprocess_text(getattr(follow_up, "stderr", None))
                code = 124
    except OSError as exc:
        code = 127
        err = f"Hermes failed to start: {str(exc) or 'launch failed'}"
        if process is None:
            error_code = "hermes_launch_failed"
            termination_result = _HERMES_RUN_REGISTRY.fail_before_launch(key, err)
    finally:
        if process is None:
            if termination_result is None:
                _HERMES_RUN_REGISTRY.abandon_reservation(key)
        elif registry_registered:
            finished = _HERMES_RUN_REGISTRY.finish(key, process)
            if finished and termination_result and not termination_result["confirmed"]:
                cleanup_detail = (
                    primary_failure[2]
                    if primary_failure is not None
                    else (err or out or "").strip()[:500]
                )
                termination_result = _cancellation_payload(
                    key,
                    "already_exited",
                    cleanup_detail,
                )
            elif finished and termination_result is None and code != 0:
                execution_error = (err or out or "").strip()[:500]
                termination_result = _cancellation_payload(
                    key,
                    "already_exited",
                    execution_error or f"Hermes exited with code {code}.",
                )
                error_code = error_code or "hermes_failed"
            elif not finished and termination_result is None:
                termination_result = _HERMES_RUN_REGISTRY.cancel(key)
        else:
            _HERMES_RUN_REGISTRY.abandon_reservation(key)

        if (
            primary_failure is not None
            and termination_result is not None
            and termination_result["confirmed"]
        ):
            code, error_code, failure_message = primary_failure
            termination_result = _cancellation_payload(
                key,
                termination_result["status"],
                failure_message,
            )
            if termination_result["status"] == "already_exited" or not err.strip():
                err = failure_message

        if termination_result and not termination_result["confirmed"]:
            error_code = "termination_failed"
            if code == 0:
                code = 125
            cleanup_message = str(termination_result.get("message") or "").strip()
            if cleanup_message and cleanup_message not in err:
                err = f"{err} {cleanup_message}".strip()

    # Quiet mode prints response + session_id lines
    lines = [ln for ln in (out or "").splitlines() if ln.strip()]
    # Drop session_id footer if present
    text_lines = [ln for ln in lines if not ln.startswith("session_id:")]
    text = "\n".join(text_lines).strip()
    if not text and err:
        text = err.strip()[:2000]
    result = {
        "ok": code == 0 and bool(text),
        "code": code,
        "text": text,
        "stderr": (err or "")[:500],
        "engine": "hermes",
    }
    if error_code:
        result["error"] = error_code
    if failure_message:
        result["message"] = failure_message
    if termination_result:
        result["termination"] = termination_result
    return result


def dayflow_db_path() -> Path:
    return Path.home() / "Library/Application Support/Dayflow/chunks.sqlite"


def dayflow_timeline(limit: int = 40) -> Dict[str, Any]:
    db = dayflow_db_path()
    if not db.exists():
        return {
            "ok": False,
            "path": str(db),
            "message": "Dayflow database not found. Launch Dayflow (vendor/Dayflow) once, or use Conduit Journal.",
            "cards": [],
        }
    try:
        conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        conn.row_factory = sqlite3.Row
        cur = conn.cursor()
        # Prefer timeline_cards
        try:
            rows = cur.execute(
                """
                SELECT id, day, start, end, title, summary, category, start_ts, end_ts
                FROM timeline_cards
                ORDER BY COALESCE(start_ts, 0) DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            cards = [dict(r) for r in rows]
        except sqlite3.Error:
            cards = []
        # Journal entries if any
        journals = []
        try:
            jrows = cur.execute(
                """
                SELECT * FROM journal_entries
                ORDER BY rowid DESC LIMIT 20
                """
            ).fetchall()
            journals = [dict(r) for r in jrows]
        except sqlite3.Error:
            pass
        conn.close()
        return {
            "ok": True,
            "path": str(db),
            "cards": cards,
            "journals": journals,
            "engine": "dayflow",
        }
    except Exception as e:
        return {"ok": False, "path": str(db), "message": str(e), "cards": []}


def super_status() -> Dict[str, Any]:
    root = Path(__file__).resolve().parents[2]
    vendor = root / "vendor"
    return {
        "protocol_version": "1.0",
        "super": True,
        "hermes": hermes_status(),
        "cua": cua_status(),
        "dayflow": {
            "db_exists": dayflow_db_path().exists(),
            "db_path": str(dayflow_db_path()),
            "vendor_path": str(vendor / "Dayflow"),
        },
        "vendor": {
            "hermes_agent": str(vendor / "hermes-agent"),
            "dayflow": str(vendor / "Dayflow"),
            "cua": str(vendor / "cua"),
            "forks": {
                "hermes": "https://github.com/harshabala/hermes-agent",
                "dayflow": "https://github.com/harshabala/Dayflow",
                "cua": "https://github.com/harshabala/cua",
            },
        },
        "ts": int(time.time()),
    }
