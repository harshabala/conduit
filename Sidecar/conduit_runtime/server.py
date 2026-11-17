#!/usr/bin/env python3
"""Conduit runtime sidecar — protocol v1.0 (stdlib only)."""

from __future__ import annotations

import argparse
import hmac
import ipaddress
import json
import os
import re
import ssl
import sys
import threading
import time
import traceback
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, List, Optional

PROTOCOL_VERSION = "1.0"
SIDECAR_VERSION = "0.1.0"

# Set via env CONDUIT_SIDECAR_TOKEN; empty = deny all non-health (dev override: CONDUIT_ALLOW_INSECURE=1)
AUTH_TOKEN = os.environ.get("CONDUIT_SIDECAR_TOKEN", "")
ALLOW_INSECURE = os.environ.get("CONDUIT_ALLOW_INSECURE", "") == "1"
# Process identity for anti-hijack: app mints CONDUIT_SIDECAR_NONCE at spawn; health echoes it
SIDECAR_NONCE = os.environ.get("CONDUIT_SIDECAR_NONCE", "")

# Request bodies carry chat history plus credentials; cap them so a local client cannot exhaust memory.
MAX_BODY_BYTES = 4 * 1024 * 1024
HERMES_TIMEOUT_RANGE = (1, 900)
_SAFE_TOKEN = re.compile(r"^[A-Za-z0-9_.:/\-]{1,100}$")
_SAFE_TOOLSETS = re.compile(r"^[A-Za-z0-9_,\-]{1,200}$")


# Super engines (Hermes / CUA / Dayflow)
try:
    from super_engines import (
        cua_status,
        dayflow_timeline,
        hermes_chat,
        hermes_status,
        install_cua_via_hermes,
        super_status,
    )
except ImportError:
    # when imported as package path
    try:
        from conduit_runtime.super_engines import (  # type: ignore
            cua_status,
            dayflow_timeline,
            hermes_chat,
            hermes_status,
            install_cua_via_hermes,
            super_status,
        )
    except ImportError:
        super_status = None  # type: ignore
        hermes_chat = None  # type: ignore
        hermes_status = None  # type: ignore
        cua_status = None  # type: ignore
        dayflow_timeline = None  # type: ignore
        install_cua_via_hermes = None  # type: ignore

# Goal engine (durable background goals). Created in main() when --state-dir is given.
try:
    import goal_steps as goal_steps_mod
    import goals as goals_mod
except ImportError:
    from conduit_runtime import goal_steps as goal_steps_mod  # type: ignore
    from conduit_runtime import goals as goals_mod  # type: ignore

GOAL_ENGINE: Optional[goals_mod.GoalEngine] = None
_GOAL_PATH = re.compile(r"^/v1/goals/(goal_[0-9a-f]{12})(?:/steps/(s[0-9]{1,2})/resolve)?$")

# Engine probes spawn `hermes` subprocesses (seconds each). The app polls /health every
# few seconds, so health never probes; status and provider routes share a short cache.
SUPER_STATUS_TTL = 30.0
_super_cache_lock = threading.Lock()
_super_cache: Dict[str, Any] = {"at": None, "value": None}


def cached_super_status(now=time.monotonic) -> Optional[Dict[str, Any]]:
    if not super_status:
        return None
    with _super_cache_lock:
        at = _super_cache["at"]
        if at is None or now() - at >= SUPER_STATUS_TTL:
            _super_cache["value"] = super_status()
            _super_cache["at"] = now()
        return _super_cache["value"]


def invalidate_super_status() -> None:
    with _super_cache_lock:
        _super_cache["at"] = None
        _super_cache["value"] = None


SECRET_PATTERNS = [
    re.compile(r"sk-[A-Za-z0-9_\-]{10,}"),
    re.compile(r"AIza[0-9A-Za-z_\-]{10,}"),
    re.compile(r"(?i)bearer\s+[A-Za-z0-9\-._~+/]+=*"),
    # Parity with ConduitLog.redact (LogRedactor.swift pattern 4)
    re.compile(r"(?i)api[_-]?key[\"']?\s*[:=]\s*[\"']?[^\"'\s,]+[\"']?"),
]


def redact(text: str) -> str:
    out = text
    for pat in SECRET_PATTERNS:
        out = pat.sub("[REDACTED]", out)
    return out


def log(msg: str) -> None:
    print(redact(msg), file=sys.stderr, flush=True)


def sse(event_type: str, payload: Optional[Dict[str, Any]] = None) -> bytes:
    body = {"type": event_type, "payload": payload or {}}
    return f"data: {json.dumps(body, ensure_ascii=False)}\n\n".encode()


def http_json(method: str, url: str, headers: Dict[str, str], body: Optional[dict] = None, stream: bool = False):
    data = None if body is None else json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=data, method=method)
    for k, v in headers.items():
        req.add_header(k, v)
    ctx = ssl.create_default_context()
    return urllib.request.urlopen(req, context=ctx, timeout=120)


def emit_text_as_deltas(wfile, text: str, chunk: int = 80) -> None:
    """Emit fixed-size assistant.delta frames (Hermes fake stream)."""
    if chunk <= 0:
        chunk = 80
    for i in range(0, len(text), chunk):
        wfile.write(sse("assistant.delta", {"text": text[i : i + chunk]}))
        wfile.flush()


def stream_upstream_sse(
    wfile,
    url: str,
    headers: Dict[str, str],
    body: dict,
    extract_delta,
    *,
    stop_on_done: bool = False,
) -> str:
    """Shared upstream SSE control flow: read lines, emit deltas, complete or error.

    Providers differ only via request construction and `extract_delta(obj) -> Optional[str]`
    (or iterable of delta strings). OpenAI adapters pass stop_on_done=True for [DONE].
    """
    full: List[str] = []
    try:
        with http_json("POST", url, headers, body) as resp:
            while True:
                raw = resp.readline()
                if not raw:
                    break
                line = raw.decode("utf-8", errors="replace").strip()
                if not line or line.startswith(":"):
                    continue
                if line.startswith("data:"):
                    data = line[5:].strip()
                    if not data:
                        continue
                    if stop_on_done and data == "[DONE]":
                        break
                    try:
                        obj = json.loads(data)
                    except json.JSONDecodeError:
                        continue
                    extracted = extract_delta(obj)
                    if extracted is None:
                        continue
                    if isinstance(extracted, str):
                        deltas = [extracted] if extracted else []
                    else:
                        deltas = list(extracted)
                    for delta in deltas:
                        if not delta:
                            continue
                        full.append(delta)
                        wfile.write(sse("assistant.delta", {"text": delta}))
                        wfile.flush()
    except urllib.error.HTTPError as e:
        err = e.read().decode("utf-8", errors="replace")
        wfile.write(sse("runtime.error", {"code": f"http_{e.code}", "message": redact(err)[:500]}))
        wfile.write(sse("done"))
        return ""
    except Exception as e:
        wfile.write(sse("runtime.error", {"code": "upstream", "message": redact(str(e))}))
        wfile.write(sse("done"))
        return ""

    text = "".join(full)
    wfile.write(sse("assistant.completed", {"text": text}))
    wfile.write(sse("done"))
    wfile.flush()
    return text


def stream_openai(messages: List[dict], creds: dict, wfile) -> str:
    api_key = creds.get("openai_api_key") or ""
    base = (creds.get("openai_base_url") or "https://api.openai.com/v1").rstrip("/")
    model = creds.get("openai_model") or "gpt-4o-mini"
    if not api_key:
        wfile.write(
            sse("runtime.error", {"code": "missing_key", "message": "OpenAI-compatible API key not configured"})
        )
        wfile.write(sse("done"))
        return ""

    url = f"{base}/chat/completions"
    body = {
        "model": model,
        "messages": messages,
        "stream": True,
    }
    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {api_key}",
        "Accept": "text/event-stream",
    }

    def extract_delta(obj: dict) -> Optional[str]:
        choices = obj.get("choices") or []
        if not choices:
            return None
        return (choices[0].get("delta") or {}).get("content")

    return stream_upstream_sse(wfile, url, headers, body, extract_delta, stop_on_done=True)


def stream_gemini(messages: List[dict], creds: dict, wfile) -> str:
    api_key = creds.get("gemini_api_key") or ""
    model = creds.get("gemini_model") or "gemini-2.0-flash"
    if not _SAFE_TOKEN.match(model):
        wfile.write(sse("runtime.error", {"code": "bad_request", "message": "Invalid Gemini model name"}))
        wfile.write(sse("done"))
        return ""
    if not api_key:
        wfile.write(sse("runtime.error", {"code": "missing_key", "message": "Gemini API key not configured"}))
        wfile.write(sse("done"))
        return ""

    # Convert chat turns to Gemini contents
    contents = []
    for m in messages:
        role = m.get("role")
        text = m.get("content") or ""
        if role == "assistant":
            contents.append({"role": "model", "parts": [{"text": text}]})
        elif role == "user":
            contents.append({"role": "user", "parts": [{"text": text}]})

    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:streamGenerateContent?alt=sse"
    body = {
        "contents": contents,
        "generationConfig": {"temperature": 0.4},
    }
    headers = {
        "Content-Type": "application/json",
        "Accept": "text/event-stream",
        # Key travels in a header, never in the URL (URLs end up in logs and error text).
        "x-goog-api-key": api_key,
    }

    def extract_delta(obj: dict):
        cands = obj.get("candidates") or []
        if not cands:
            return None
        parts = ((cands[0].get("content") or {}).get("parts")) or []
        return [part.get("text") for part in parts if part.get("text")]

    return stream_upstream_sse(wfile, url, headers, body, extract_delta)


def validate_hermes_params(req: dict) -> Optional[Dict[str, Any]]:
    """Return sanitized kwargs for hermes_chat, or None when the request is malformed."""
    prompt = req.get("prompt") or req.get("query") or ""
    if not isinstance(prompt, str) or len(prompt) > 200_000:
        return None
    model = req.get("model")
    if model is not None and not (isinstance(model, str) and _SAFE_TOKEN.match(model)):
        return None
    toolsets = req.get("toolsets")
    if toolsets is not None and not (isinstance(toolsets, str) and _SAFE_TOOLSETS.match(toolsets)):
        return None
    raw_timeout = req.get("timeout") or 180
    if isinstance(raw_timeout, bool) or not isinstance(raw_timeout, (int, float)):
        return None
    low, high = HERMES_TIMEOUT_RANGE
    timeout = int(raw_timeout)
    if not low <= timeout <= high:
        return None
    return {
        "prompt": prompt,
        "model": model,
        "toolsets": toolsets,
        "computer_use": bool(req.get("computer_use")),
        "timeout": timeout,
    }


def is_loopback_host(host: str) -> bool:
    if host == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


class Handler(BaseHTTPRequestHandler):
    server_version = f"ConduitRuntime/{SIDECAR_VERSION}"

    def log_message(self, fmt: str, *args) -> None:
        log(f"{self.address_string()} - {redact(fmt % args)}")

    def _send_json(self, code: int, obj: dict) -> None:
        data = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _authorized(self) -> bool:
        if ALLOW_INSECURE and not AUTH_TOKEN:
            return True
        if not AUTH_TOKEN:
            return False
        expected = AUTH_TOKEN.encode("utf-8")
        auth = (self.headers.get("Authorization") or "").encode("utf-8")
        if hmac.compare_digest(auth, b"Bearer " + expected):
            return True
        alt = (self.headers.get("X-Conduit-Token") or "").encode("utf-8")
        return hmac.compare_digest(alt, expected)

    def _require_auth(self) -> bool:
        if self._authorized():
            return True
        self._send_json(401, {"error": "unauthorized"})
        return False

    def _goals_get(self, path: str) -> None:
        if GOAL_ENGINE is None:
            self._send_json(503, {"error": "goals_unavailable"})
            return
        if path == "/v1/goals":
            self._send_json(200, {"goals": GOAL_ENGINE.list_goals()})
        elif path == "/v1/goals/inbox":
            self._send_json(200, {"items": GOAL_ENGINE.inbox()})
        else:
            m = _GOAL_PATH.match(path)
            if not m or m.group(2):
                self._send_json(404, {"error": "not_found"})
                return
            try:
                self._send_json(200, GOAL_ENGINE.get_goal(m.group(1)))
            except goals_mod.GoalError as e:
                self._send_json(404, {"error": e.code})

    def _goals_post(self, path: str, req: dict) -> None:
        if GOAL_ENGINE is None:
            self._send_json(503, {"error": "goals_unavailable"})
            return
        try:
            if path == "/v1/goals" and req.get("template") == "find_roles":
                profile = req.get("profile")
                if not isinstance(profile, dict):
                    raise goals_mod.PlanError("profile must be an object")
                plan = goal_steps_mod.plan_find_roles(profile)
                self._send_json(200, GOAL_ENGINE.create_goal(plan["title"], plan["steps"], plan["inputs"]))
                return
            if path == "/v1/goals":
                self._send_json(200, GOAL_ENGINE.create_goal(req.get("title"), req.get("steps")))
                return
            m = _GOAL_PATH.match(path)
            if not m or not m.group(2):
                self._send_json(404, {"error": "not_found"})
                return
            view = GOAL_ENGINE.resolve(
                m.group(1),
                m.group(2),
                req.get("decision"),
                approval_ref=req.get("approval_ref"),
                fingerprint=req.get("fingerprint"),
                answer=req.get("answer"),
            )
            self._send_json(200, view)
        except goals_mod.NotFound as e:
            self._send_json(404, {"error": e.code})
        except goals_mod.InvalidState as e:
            self._send_json(409, {"error": e.code, "message": e.message})
        except goals_mod.GoalError as e:
            self._send_json(400, {"error": e.code, "message": e.message})

    def do_OPTIONS(self) -> None:
        # Native app only — no browser CORS
        self.send_response(204)
        self.end_headers()

    def do_GET(self) -> None:
        if not self._require_auth():
            return
        path = self.path.split("?", 1)[0]
        if path in ("/health", "/v1/health"):
            payload = {
                "protocol_version": PROTOCOL_VERSION,
                "status": "ok",
                "sidecar_version": SIDECAR_VERSION,
                "providers": ["openai_compatible", "gemini", "hermes"],
            }
            if SIDECAR_NONCE:
                payload["nonce"] = SIDECAR_NONCE
            self._send_json(200, payload)
            return
        if path == "/v1/goals" or path.startswith("/v1/goals/"):
            self._goals_get(path)
            return
        if path == "/v1/providers":
            try:
                engines = cached_super_status() or {}
            except Exception as e:
                log(f"super status probe failed: {e}")
                engines = {}
            hermes_installed = bool((engines.get("hermes") or {}).get("installed"))
            self._send_json(
                200,
                {
                    "identities": [
                        {
                            "id": "work_fast",
                            "name": "Work Fast",
                            "provider": "openai_compatible",
                            "model": "gpt-4o-mini",
                            "configured": False,
                        },
                        {
                            "id": "deep_work",
                            "name": "Deep Work",
                            "provider": "gemini",
                            "model": "gemini-2.0-flash",
                            "configured": False,
                        },
                        {
                            "id": "hermes",
                            "name": "Hermes Agent",
                            "provider": "hermes",
                            "model": "hermes-default",
                            "configured": hermes_installed,
                        },
                    ]
                },
            )
            return
        if path == "/v1/super/status" and super_status:
            query = urllib.parse.parse_qs(self.path.partition("?")[2])
            if query.get("refresh") == ["1"]:
                invalidate_super_status()
            self._send_json(200, cached_super_status())
            return
        if path.startswith("/v1/super/dayflow") and dayflow_timeline:
            self._send_json(200, dayflow_timeline(limit=50))
            return
        if path == "/v1/super/cua" and cua_status:
            self._send_json(200, cua_status())
            return
        if path == "/v1/super/hermes" and hermes_status:
            self._send_json(200, hermes_status())
            return
        self._send_json(404, {"error": "not_found"})

    def do_POST(self) -> None:
        if not self._require_auth():
            return
        path = self.path.split("?", 1)[0]
        try:
            length = int(self.headers.get("Content-Length") or "0")
        except ValueError:
            self._send_json(400, {"error": "invalid_content_length"})
            return
        if length < 0:
            self._send_json(400, {"error": "invalid_content_length"})
            return
        if length > MAX_BODY_BYTES:
            self._send_json(413, {"error": "payload_too_large"})
            self.close_connection = True
            return
        raw = self.rfile.read(length) if length else b"{}"
        try:
            req = json.loads(raw.decode("utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._send_json(400, {"error": "invalid_json"})
            return
        if not isinstance(req, dict):
            self._send_json(400, {"error": "invalid_json"})
            return

        if path == "/v1/goals" or path.startswith("/v1/goals/"):
            self._goals_post(path, req)
            return

        if path == "/v1/super/cua/install" and install_cua_via_hermes:
            result = install_cua_via_hermes()
            invalidate_super_status()
            self._send_json(200, result)
            return

        if path == "/v1/super/hermes/chat" and hermes_chat:
            params = validate_hermes_params(req)
            if params is None:
                self._send_json(400, {"error": "invalid_parameters"})
                return
            result = hermes_chat(**params)
            self._send_json(200 if result.get("ok") else 502, result)
            return

        if path != "/v1/message":
            self._send_json(404, {"error": "not_found"})
            return

        identity = req.get("identity_id") or "work_fast"
        messages = req.get("messages") or []
        creds = req.get("credentials") or {}
        engine = (req.get("engine") or "").lower()
        computer_use = bool(req.get("computer_use"))

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        try:
            # Hermes agent path (forked harness)
            if identity == "hermes" or engine == "hermes":
                if not hermes_chat:
                    self.wfile.write(
                        sse("runtime.error", {"code": "no_hermes", "message": "Hermes engine unavailable"})
                    )
                    self.wfile.write(sse("done"))
                else:
                    # Flatten last user message + optional context
                    user_bits = [m.get("content", "") for m in messages if m.get("role") == "user"]
                    prompt = "\n\n".join(user_bits[-6:]) if user_bits else "Hello"
                    result = hermes_chat(prompt, computer_use=computer_use)
                    text = result.get("text") or result.get("error") or "No response"
                    # Fake stream for UI
                    emit_text_as_deltas(self.wfile, text, chunk=80)
                    if result.get("ok"):
                        self.wfile.write(sse("assistant.completed", {"text": text}))
                    else:
                        self.wfile.write(
                            sse(
                                "runtime.error",
                                {
                                    "code": "hermes_failed",
                                    "message": redact(
                                        str(result.get("stderr") or result.get("error") or text or "hermes error")
                                    ),
                                },
                            )
                        )
                    self.wfile.write(sse("done"))
            elif identity == "deep_work":
                stream_gemini(messages, creds, self.wfile)
            else:
                stream_openai(messages, creds, self.wfile)
        except Exception:
            log(traceback.format_exc())
            try:
                self.wfile.write(sse("runtime.error", {"code": "internal", "message": "Sidecar internal error"}))
                self.wfile.write(sse("done"))
            except Exception:
                pass
        try:
            self.wfile.flush()
        except Exception:
            pass


def parent_gone(original_ppid: int, getppid=os.getppid) -> bool:
    """True once the spawning app has exited and this process was reparented."""
    return getppid() != original_ppid


def watch_parent(original_ppid: int, interval: float = 1.0) -> None:
    """Exit when the app that spawned us dies (crash, SIGKILL), so no orphan holds the port."""

    def loop() -> None:
        while True:
            time.sleep(interval)
            if parent_gone(original_ppid):
                log("parent app exited; sidecar shutting down")
                os._exit(0)

    threading.Thread(target=loop, name="parent-watch", daemon=True).start()


def main() -> None:
    parser = argparse.ArgumentParser(description="Conduit runtime sidecar")
    parser.add_argument("--port", type=int, default=8742)
    parser.add_argument("--host", default="127.0.0.1", help="Loopback addresses only")
    parser.add_argument("--state-dir", help="Absolute folder for goal state and files; enables the goal engine")
    parser.add_argument("--exit-with-parent", action="store_true", help="Exit when the spawning app process goes away")
    args = parser.parse_args()
    if not is_loopback_host(args.host):
        # The sidecar proxies provider credentials; it must never listen beyond this machine.
        parser.error("--host must be a loopback address (127.0.0.1, ::1 or localhost)")
    if not 0 <= args.port <= 65535:
        parser.error("--port must be between 0 (ephemeral) and 65535")
    if args.state_dir:
        if not os.path.isabs(args.state_dir):
            parser.error("--state-dir must be an absolute path")
        global GOAL_ENGINE
        GOAL_ENGINE = goals_mod.GoalEngine(args.state_dir)
        GOAL_ENGINE.start()
    if args.exit_with_parent:
        watch_parent(os.getppid())
    httpd = ThreadingHTTPServer((args.host, args.port), Handler)
    log(f"Conduit runtime {SIDECAR_VERSION} on http://{args.host}:{args.port}")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


if __name__ == "__main__":
    main()
