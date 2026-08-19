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


_ACTIVE_HERMES_PROCESSES: Dict[str, subprocess.Popen] = {}
_ACTIVE_HERMES_PROCESSES_LOCK = threading.Lock()


def _terminate_process(process: subprocess.Popen, *, grace_seconds: float = 2.0) -> None:
    """Stop a Hermes process without leaving a child behind."""
    if process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=grace_seconds)
    except subprocess.TimeoutExpired:
        process.kill()
        try:
            process.wait(timeout=grace_seconds)
        except subprocess.TimeoutExpired:
            pass


def cancel_hermes_run(run_id: Optional[str]) -> Dict[str, Any]:
    """Terminate a registered Hermes run, or safely report that it is gone."""
    key = run_id.strip() if isinstance(run_id, str) else ""
    if not key:
        return {"cancelled": False, "run_id": run_id, "message": "No active Hermes run."}

    with _ACTIVE_HERMES_PROCESSES_LOCK:
        process = _ACTIVE_HERMES_PROCESSES.pop(key, None)
    if process is None:
        return {"cancelled": False, "run_id": key, "message": "No active Hermes run."}

    try:
        _terminate_process(process)
    except Exception as exc:
        return {
            "cancelled": False,
            "run_id": key,
            "message": f"Could not stop Hermes run: {exc}",
        }
    return {"cancelled": True, "run_id": key}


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

    key = run_id.strip() if isinstance(run_id, str) else ""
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
            with _ACTIVE_HERMES_PROCESSES_LOCK:
                _ACTIVE_HERMES_PROCESSES[key] = process
        try:
            out, err = process.communicate(timeout=timeout)
            code = process.returncode
        except subprocess.TimeoutExpired as exc:
            out = getattr(exc, "output", "") or ""
            err = getattr(exc, "stderr", "") or ""
            _terminate_process(process)
            try:
                trailing_out, trailing_err = process.communicate(timeout=2)
                out += trailing_out or ""
                err += trailing_err or ""
            except subprocess.TimeoutExpired:
                out += ""
                err += "timeout"
            code = 124
    except FileNotFoundError:
        code, err = 127, "not found"
    except OSError as exc:
        code, err = 127, str(exc)
    finally:
        if process is not None and key:
            with _ACTIVE_HERMES_PROCESSES_LOCK:
                if _ACTIVE_HERMES_PROCESSES.get(key) is process:
                    _ACTIVE_HERMES_PROCESSES.pop(key, None)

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
