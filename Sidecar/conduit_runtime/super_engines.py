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

_PROCESS_LOCK = threading.Lock()
_ACTIVE_RUN_PROCESSES: Dict[str, subprocess.Popen] = {}
_CANCELLED_RUNS: set[str] = set()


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


def cua_driver_bin() -> Optional[str]:
    return resolve_bin("cua-driver")


def _run_key(value: str) -> str:
    return "".join(ch if ch.isalnum() or ch in "_-" else "_" for ch in str(value)[:120])


def _terminate_process(process: subprocess.Popen) -> None:
    try:
        os.killpg(os.getpgid(process.pid), signal.SIGTERM)
    except (OSError, ProcessLookupError):
        try:
            process.terminate()
        except OSError:
            pass
    try:
        process.wait(timeout=2)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(os.getpgid(process.pid), signal.SIGKILL)
        except (OSError, ProcessLookupError):
            try:
                process.kill()
            except OSError:
                pass
        try:
            process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            pass


def run_cmd(
    args: List[str],
    timeout: int = 120,
    cancel_key: Optional[str] = None,
) -> Tuple[int, str, str]:
    if cancel_key:
        key = _run_key(cancel_key)
        with _PROCESS_LOCK:
            if key in _CANCELLED_RUNS:
                _CANCELLED_RUNS.discard(key)
                return 130, "", "cancelled"
        process = subprocess.Popen(
            args,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=os.environ.copy(),
            start_new_session=True,
        )
        with _PROCESS_LOCK:
            _ACTIVE_RUN_PROCESSES[key] = process
            already_cancelled = key in _CANCELLED_RUNS
        try:
            if already_cancelled:
                _terminate_process(process)
                stdout, stderr = process.communicate()
                return 130, stdout or "", "cancelled"
            deadline = time.monotonic() + timeout
            while process.poll() is None:
                with _PROCESS_LOCK:
                    cancelled = key in _CANCELLED_RUNS
                if cancelled:
                    _terminate_process(process)
                    stdout, stderr = process.communicate()
                    return 130, stdout or "", "cancelled"
                if time.monotonic() >= deadline:
                    _terminate_process(process)
                    stdout, stderr = process.communicate()
                    return 124, stdout or "", "timeout"
                time.sleep(0.05)
            stdout, stderr = process.communicate()
            with _PROCESS_LOCK:
                cancelled = key in _CANCELLED_RUNS
            if cancelled:
                return 130, stdout or "", "cancelled"
            return process.returncode or 0, stdout or "", stderr or ""
        finally:
            with _PROCESS_LOCK:
                _ACTIVE_RUN_PROCESSES.pop(key, None)
                _CANCELLED_RUNS.discard(key)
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


def cancel_cua_run(run_id: str) -> bool:
    key = _run_key(run_id)
    with _PROCESS_LOCK:
        _CANCELLED_RUNS.add(key)
        process = _ACTIVE_RUN_PROCESSES.get(key)
    if process is not None:
        _terminate_process(process)
        return True
    return False


def hermes_status() -> Dict[str, Any]:
    path = hermes_bin()
    if not path:
        return {"installed": False, "path": None, "version": None}
    code, out, err = run_cmd([path, "version"], timeout=20)
    text = (out or err).strip().splitlines()
    return {
        "installed": code == 0 or bool(out or err),
        "path": path,
        "version": text[0] if text else "unknown",
        "detail": (out or err)[:500],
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
    hermes = hermes_bin()
    if not hermes:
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

    code, out, err = run_cmd(
        args,
        timeout=timeout,
        cancel_key=run_id if computer_use else None,
    )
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
