#!/usr/bin/env python3
"""Conduit super-engines: Hermes agent, CUA status, Dayflow DB bridge."""

from __future__ import annotations

import json
import os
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
    cancel_requested: bool = False
    terminal_status: Optional[str] = None
    detail: str = ""
    reserved: bool = False


def _terminate_process(
    process: subprocess.Popen,
    *,
    term_grace_seconds: float = 2.0,
    kill_grace_seconds: float = 2.0,
) -> str:
    """Stop a Hermes process and report only poll-confirmed outcomes."""
    if process.poll() is not None:
        return "already_exited"

    try:
        process.terminate()
    except Exception:
        return "already_exited" if process.poll() is not None else "termination_failed"

    try:
        process.wait(timeout=term_grace_seconds)
    except subprocess.TimeoutExpired:
        pass
    except Exception:
        return "already_exited" if process.poll() is not None else "termination_failed"
    if process.poll() is not None:
        return "confirmed_stopped"

    try:
        process.kill()
    except Exception:
        return "confirmed_stopped" if process.poll() is not None else "termination_failed"

    try:
        process.wait(timeout=kill_grace_seconds)
    except subprocess.TimeoutExpired:
        pass
    except Exception:
        return "confirmed_stopped" if process.poll() is not None else "termination_failed"
    return "confirmed_stopped" if process.poll() is not None else "termination_failed"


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
    ) -> None:
        self._condition = threading.Condition(threading.Lock())
        self._slots: Dict[str, HermesRunSlot] = {}
        self._term_grace_seconds = term_grace_seconds
        self._kill_grace_seconds = kill_grace_seconds

    def reserve(self, run_id: str) -> bool:
        key = run_id.strip()
        if not key:
            return False
        with self._condition:
            slot = self._slots.get(key)
            if slot is None:
                self._slots[key] = HermesRunSlot(reserved=True)
                return True
            if (
                slot.process is None
                and slot.cancel_requested
                and not slot.reserved
                and slot.terminal_status == "pending"
            ):
                slot.reserved = True
                slot.terminal_status = None
                return True
            if (
                slot.process is None
                and not slot.reserved
                and slot.terminal_status in {"confirmed_stopped", "already_exited"}
            ):
                self._slots[key] = HermesRunSlot(reserved=True)
                return True
            return False

    def register(self, run_id: str, process: subprocess.Popen) -> str:
        key = run_id.strip()
        with self._condition:
            slot = self._slots.get(key)
            if slot is None:
                slot = HermesRunSlot(reserved=True)
                self._slots[key] = slot
            if slot.process is not None:
                return "duplicate_run_id"
            if not slot.reserved and not slot.cancel_requested:
                return "duplicate_run_id"

            slot.process = process
            slot.reserved = True
            slot.terminal_status = None
            slot.detail = ""
            if not slot.cancel_requested:
                self._condition.notify_all()
                return "registered"

            status = self._terminate_locked(process)
            self._record_termination_locked(slot, status)
            self._condition.notify_all()
            return status

    def cancel(self, run_id: Optional[str]) -> Dict[str, Any]:
        key = run_id.strip() if isinstance(run_id, str) else ""
        if not key:
            return _cancellation_payload(run_id, "not_found")

        with self._condition:
            slot = self._slots.get(key)
            if slot is None:
                slot = HermesRunSlot(
                    cancel_requested=True,
                    terminal_status="pending",
                )
                self._slots[key] = slot
                self._condition.notify_all()
                return _cancellation_payload(key, "pending")

            slot.cancel_requested = True
            if slot.process is None:
                if slot.terminal_status in {"confirmed_stopped", "already_exited"}:
                    return _cancellation_payload(key, slot.terminal_status, slot.detail)
                slot.terminal_status = "pending"
                slot.detail = ""
                self._condition.notify_all()
                return _cancellation_payload(key, "pending")

            status = self._terminate_locked(slot.process)
            self._record_termination_locked(slot, status)
            self._condition.notify_all()
            return _cancellation_payload(key, status, slot.detail)

    def finish(self, run_id: str, process: subprocess.Popen) -> bool:
        """Release a process only after its exit is confirmed by poll()."""
        key = run_id.strip()
        with self._condition:
            slot = self._slots.get(key)
            if slot is None or slot.process is not process or process.poll() is None:
                return False
            slot.process = None
            slot.reserved = False
            if slot.terminal_status not in {"confirmed_stopped", "already_exited"}:
                slot.terminal_status = "already_exited"
                slot.detail = "Hermes had already exited."
            self._condition.notify_all()
            return True

    def abandon_reservation(self, run_id: str) -> None:
        """Release a pre-launch reservation when no process was created."""
        key = run_id.strip()
        with self._condition:
            slot = self._slots.get(key)
            if slot is None or slot.process is not None:
                return
            if slot.cancel_requested:
                slot.reserved = False
                slot.terminal_status = "already_exited"
                slot.detail = "Hermes never started."
            else:
                self._slots.pop(key, None)
            self._condition.notify_all()

    def _terminate_locked(self, process: subprocess.Popen) -> str:
        return _terminate_process(
            process,
            term_grace_seconds=self._term_grace_seconds,
            kill_grace_seconds=self._kill_grace_seconds,
        )

    @staticmethod
    def _record_termination_locked(slot: HermesRunSlot, status: str) -> None:
        slot.terminal_status = status
        if status == "termination_failed":
            slot.detail = "Hermes is still running after TERM and KILL. Retry stopping it."
            return
        slot.process = None
        slot.reserved = False
        slot.detail = (
            "Hermes stopped."
            if status == "confirmed_stopped"
            else "Hermes had already exited."
        )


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
    reserved = False
    if key:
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
        if reserved:
            _HERMES_RUN_REGISTRY.abandon_reservation(key)
        return {"ok": False, "error": "hermes_not_installed", "text": ""}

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
    try:
        process = subprocess.Popen(
            args,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=os.environ.copy(),
        )
        if key:
            registration = _HERMES_RUN_REGISTRY.register(key, process)
        else:
            registration = "registered"

        if registration == "termination_failed":
            code = 124
            err = "Hermes cancellation failed; process is still running."
        elif registration == "duplicate_run_id":
            _terminate_process(process)
            code = 125
            err = "duplicate_run_id"
        else:
            try:
                out, err = process.communicate(timeout=timeout)
                code = process.returncode
            except subprocess.TimeoutExpired as exc:
                out = getattr(exc, "output", "") or ""
                err = getattr(exc, "stderr", "") or ""
                termination = _terminate_process(process)
                if termination == "termination_failed":
                    err += "Hermes process survived TERM and KILL."
                else:
                    try:
                        trailing_out, trailing_err = process.communicate(timeout=2)
                        out += trailing_out or ""
                        err += trailing_err or ""
                    except subprocess.TimeoutExpired:
                        err += "timeout"
                code = 124
    except FileNotFoundError:
        code, err = 127, "not found"
    except OSError as exc:
        code, err = 127, str(exc)
    finally:
        if key and reserved:
            if process is None:
                _HERMES_RUN_REGISTRY.abandon_reservation(key)
            elif process.poll() is not None:
                _HERMES_RUN_REGISTRY.finish(key, process)

    # Quiet mode prints response + session_id lines
    lines = [ln for ln in (out or "").splitlines() if ln.strip()]
    # Drop session_id footer if present
    text_lines = [ln for ln in lines if not ln.startswith("session_id:")]
    text = "\n".join(text_lines).strip()
    if not text and err:
        text = err.strip()[:2000]
    return {
        "ok": code == 0 and bool(text),
        "code": code,
        "text": text,
        "stderr": (err or "")[:500],
        "engine": "hermes",
    }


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
