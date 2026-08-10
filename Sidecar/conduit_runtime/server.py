#!/usr/bin/env python3
"""Conduit runtime sidecar — protocol v1.0 (stdlib only)."""

from __future__ import annotations

import argparse
import json
import re
import ssl
import sys
import traceback
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, Iterable, List, Optional

PROTOCOL_VERSION = "1.0"
SIDECAR_VERSION = "0.2.1-secure"

# Set via env CONDUIT_SIDECAR_TOKEN; empty = deny all non-health (dev override: CONDUIT_ALLOW_INSECURE=1)
AUTH_TOKEN = __import__("os").environ.get("CONDUIT_SIDECAR_TOKEN", "")
ALLOW_INSECURE = __import__("os").environ.get("CONDUIT_ALLOW_INSECURE", "") == "1"
# Process identity for anti-hijack: app mints CONDUIT_SIDECAR_NONCE at spawn; health echoes it
SIDECAR_NONCE = __import__("os").environ.get("CONDUIT_SIDECAR_NONCE", "")


# Super engines (Hermes / CUA / Dayflow)
try:
    from super_engines import (
        cua_status,
        dayflow_timeline,
        hermes_chat,
        hermes_status,
        install_cua_via_hermes,
        cancel_cua_run,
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
            cancel_cua_run,
            super_status,
        )
    except ImportError:
        super_status = None  # type: ignore
        hermes_chat = None  # type: ignore
        hermes_status = None  # type: ignore
        cua_status = None  # type: ignore
        dayflow_timeline = None  # type: ignore
        install_cua_via_hermes = None  # type: ignore
        cancel_cua_run = None  # type: ignore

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
    return f"data: {json.dumps(body, ensure_ascii=False)}\n\n".encode("utf-8")


def _safe_token(value: Any, limit: int = 120) -> str:
    text = str(value or "")[:limit]
    return re.sub(r"[^A-Za-z0-9_-]", "_", text)


def emit_agent_event(
    wfile,
    *,
    phase: str,
    run_id: str,
    session_id: str,
    objective_id: Optional[str] = None,
    summary: str,
    revocation_reason: Optional[str] = None,
) -> None:
    """Emit only a redacted computer-use lifecycle projection.

    Raw prompts, screenshots, credentials, and target window titles never cross
    this event boundary. The native side binds approval to its own prompt hash.
    """
    payload: Dict[str, Any] = {
        "phase": _safe_token(phase, 32),
        "run_id": _safe_token(run_id),
        "session_id": _safe_token(session_id),
        "summary": redact(summary)[:500],
    }
    if objective_id:
        payload["objective_id"] = _safe_token(objective_id)
    if revocation_reason:
        payload["revocation_reason"] = _safe_token(revocation_reason, 64)
    wfile.write(sse("agent.event", payload))
    wfile.flush()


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
        wfile.write(sse("runtime.error", {"code": "missing_key", "message": "OpenAI-compatible API key not configured"}))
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

    url = (
        f"https://generativelanguage.googleapis.com/v1beta/models/"
        f"{model}:streamGenerateContent?alt=sse&key={api_key}"
    )
    body = {
        "contents": contents,
        "generationConfig": {"temperature": 0.4},
    }
    headers = {
        "Content-Type": "application/json",
        "Accept": "text/event-stream",
    }

    def extract_delta(obj: dict):
        cands = obj.get("candidates") or []
        if not cands:
            return None
        parts = ((cands[0].get("content") or {}).get("parts")) or []
        return [part.get("text") for part in parts if part.get("text")]

    return stream_upstream_sse(wfile, url, headers, body, extract_delta)


class Handler(BaseHTTPRequestHandler):
    server_version = f"ConduitRuntime/{SIDECAR_VERSION}"

    def log_message(self, fmt: str, *args) -> None:
        log("%s - %s" % (self.address_string(), redact(fmt % args)))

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
        auth = self.headers.get("Authorization") or ""
        if auth == f"Bearer {AUTH_TOKEN}":
            return True
        if self.headers.get("X-Conduit-Token") == AUTH_TOKEN:
            return True
        return False

    def _require_auth(self) -> bool:
        if self._authorized():
            return True
        self._send_json(401, {"error": "unauthorized"})
        return False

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
            if super_status:
                try:
                    payload["super"] = super_status()
                except Exception as e:
                    payload["super_error"] = str(e)
            self._send_json(200, payload)
            return
        if path == "/v1/providers":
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
                            "configured": bool(hermes_status and hermes_status().get("installed")),
                        },
                    ]
                },
            )
            return
        if path == "/v1/super/status" and super_status:
            self._send_json(200, super_status())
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
        length = int(self.headers.get("Content-Length") or "0")
        raw = self.rfile.read(length) if length else b"{}"
        try:
            req = json.loads(raw.decode("utf-8"))
        except json.JSONDecodeError:
            self._send_json(400, {"error": "invalid_json"})
            return

        if path == "/v1/super/cua/install" and install_cua_via_hermes:
            self._send_json(200, install_cua_via_hermes())
            return

        if path == "/v1/agent/cancel":
            run_id = str(req.get("run_id") or "")
            cancelled = bool(cancel_cua_run and run_id and cancel_cua_run(run_id))
            self._send_json(200, {"ok": True, "cancelled": cancelled})
            return

        if path == "/v1/super/hermes/chat" and hermes_chat:
            prompt = req.get("prompt") or req.get("query") or ""
            result = hermes_chat(
                prompt,
                model=req.get("model"),
                toolsets=req.get("toolsets"),
                computer_use=bool(req.get("computer_use")),
                timeout=int(req.get("timeout") or 180),
            )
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
        run_id = req.get("run_id") or ""
        session_id = req.get("session_id") or ""
        objective_id = req.get("objective_id")

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        try:
            if computer_use and run_id:
                emit_agent_event(
                    self.wfile,
                    phase="started",
                    run_id=run_id,
                    session_id=session_id,
                    objective_id=objective_id,
                    summary="Computer use run started",
                )
            # Hermes agent path (forked harness)
            if identity == "hermes" or engine == "hermes":
                if not hermes_chat:
                    if computer_use and run_id:
                        emit_agent_event(
                            self.wfile,
                            phase="failed",
                            run_id=run_id,
                            session_id=session_id,
                            objective_id=objective_id,
                            summary="Hermes computer-use engine unavailable",
                            revocation_reason="permission_unavailable",
                        )
                    self.wfile.write(sse("runtime.error", {"code": "no_hermes", "message": "Hermes engine unavailable"}))
                    self.wfile.write(sse("done"))
                else:
                    # Flatten last user message + optional context
                    user_bits = [m.get("content", "") for m in messages if m.get("role") == "user"]
                    prompt = "\n\n".join(user_bits[-6:]) if user_bits else "Hello"
                    result = hermes_chat(
                        prompt,
                        computer_use=computer_use,
                        run_id=run_id if computer_use else None,
                    )
                    text = result.get("text") or result.get("error") or "No response"
                    if computer_use and run_id:
                        was_cancelled = result.get("stderr") == "cancelled"
                        emit_agent_event(
                            self.wfile,
                            phase=(
                                "cancelled"
                                if was_cancelled
                                else ("completed" if result.get("ok") else "failed")
                            ),
                            run_id=run_id,
                            session_id=session_id,
                            objective_id=objective_id,
                            summary=(
                                "Computer use run cancelled"
                                if was_cancelled
                                else (
                                    "Computer use run completed"
                                    if result.get("ok")
                                    else "Computer use run failed"
                                )
                            ),
                            revocation_reason=(
                                "user_stopped"
                                if was_cancelled
                                else (None if result.get("ok") else "permission_unavailable")
                            ),
                        )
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
                                    "message": redact(str(result.get("stderr") or result.get("error") or text or "hermes error")),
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
                if computer_use and run_id:
                    emit_agent_event(
                        self.wfile,
                        phase="failed",
                        run_id=run_id,
                        session_id=session_id,
                        objective_id=objective_id,
                        summary="Computer use run failed",
                        revocation_reason="permission_unavailable",
                    )
                self.wfile.write(sse("runtime.error", {"code": "internal", "message": "Sidecar internal error"}))
                self.wfile.write(sse("done"))
            except Exception:
                pass
        try:
            self.wfile.flush()
        except Exception:
            pass


def main() -> None:
    parser = argparse.ArgumentParser(description="Conduit runtime sidecar")
    parser.add_argument("--port", type=int, default=8742)
    parser.add_argument("--host", default="127.0.0.1")
    args = parser.parse_args()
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
