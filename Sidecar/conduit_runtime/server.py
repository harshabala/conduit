#!/usr/bin/env python3
"""Conduit runtime sidecar — protocol v1.0 (stdlib only)."""

from __future__ import annotations

import argparse
import json
import re
import ssl
import sys
import threading
import time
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
HERMES_CANCELLATION_STATUSES = {
    "confirmed_stopped",
    "already_exited",
    "pending",
    "termination_failed",
    "not_found",
}


def provider_cancellation_payload(
    run_id: Optional[str],
    status: str,
    detail: str = "",
) -> Dict[str, Any]:
    messages = {
        "confirmed_stopped": "Provider stream stopped.",
        "already_exited": "Provider stream had already exited.",
        "pending": "Provider cancellation is still pending.",
        "not_found": "No provider run ID was found.",
    }
    confirmed = status in {"confirmed_stopped", "already_exited"}
    return {
        "run_id": run_id,
        "status": status,
        "confirmed": confirmed,
        "retryable": status == "pending",
        "message": detail or messages[status],
    }


class ProviderRunRegistry:
    """Tracks upstream provider streams so cancellation cannot race a retry."""

    def __init__(
        self,
        *,
        wait_timeout_seconds: float = 5.0,
        finished_ttl_seconds: float = 300.0,
        max_finished_runs: int = 256,
    ) -> None:
        self._condition = threading.Condition(threading.Lock())
        self._runs: Dict[str, Dict[str, Any]] = {}
        self._wait_timeout_seconds = max(0.0, wait_timeout_seconds)
        self._finished_ttl_seconds = max(0.0, finished_ttl_seconds)
        self._max_finished_runs = max(1, max_finished_runs)

    def _prune_finished_locked(self) -> None:
        now = time.monotonic()
        finished = [
            (key, slot)
            for key, slot in self._runs.items()
            if slot["finished"]
            and now - slot["finished_at"] >= self._finished_ttl_seconds
        ]
        for key, _slot in finished:
            self._runs.pop(key, None)

        finished = [
            (key, slot)
            for key, slot in self._runs.items()
            if slot["finished"]
        ]
        if len(finished) > self._max_finished_runs:
            finished.sort(key=lambda item: item[1]["finished_at"])
            for key, _slot in finished[: len(finished) - self._max_finished_runs]:
                self._runs.pop(key, None)

    def reserve(self, run_id: Any) -> bool:
        if not valid_run_id(run_id):
            return False
        key = run_id.strip()
        with self._condition:
            self._prune_finished_locked()
            slot = self._runs.get(key)
            if slot is not None and not slot["finished"]:
                return False
            if slot is not None and slot["cancel_requested"]:
                return False
            self._runs[key] = {
                "response": None,
                "cancel_requested": False,
                "finished": False,
                "natural_completion": False,
                "finished_at": 0.0,
            }
            return True

    def attach_response(self, run_id: str, response: Any) -> None:
        key = run_id.strip()
        with self._condition:
            slot = self._runs.get(key)
            if slot is None or slot["finished"]:
                return
            else:
                slot["response"] = response

    def finish(self, run_id: Optional[str], *, natural_completion: bool = False) -> None:
        if not valid_run_id(run_id):
            return
        with self._condition:
            self._prune_finished_locked()
            slot = self._runs.get(run_id.strip())
            if slot is None:
                return
            slot["finished"] = True
            slot["natural_completion"] = slot["natural_completion"] or natural_completion
            slot["response"] = None
            slot["finished_at"] = time.monotonic()
            self._condition.notify_all()

    def is_cancel_requested(self, run_id: Optional[str]) -> bool:
        if not valid_run_id(run_id):
            return False
        with self._condition:
            slot = self._runs.get(run_id.strip())
            return bool(slot and slot["cancel_requested"])

    def cancel(self, run_id: Any) -> Dict[str, Any]:
        if not valid_run_id(run_id):
            return provider_cancellation_payload(run_id, "not_found")
        key = run_id.strip()
        with self._condition:
            self._prune_finished_locked()
            slot = self._runs.get(key)
            if slot is None:
                return provider_cancellation_payload(key, "not_found")
            if slot["finished"]:
                if slot["natural_completion"]:
                    return provider_cancellation_payload(key, "already_exited")
                return provider_cancellation_payload(
                    key,
                    "pending",
                    "Provider cancellation could not be confirmed.",
                )
            slot["cancel_requested"] = True

        deadline = time.monotonic() + self._wait_timeout_seconds
        with self._condition:
            while not slot["finished"]:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return provider_cancellation_payload(key, "pending")
                self._condition.wait(timeout=remaining)
            if slot["natural_completion"]:
                return provider_cancellation_payload(key, "already_exited")
            return provider_cancellation_payload(
                key,
                "pending",
                "Provider cancellation could not be confirmed.",
            )


_PROVIDER_RUN_REGISTRY = ProviderRunRegistry()


def invalid_run_id_payload(run_id: Any) -> Dict[str, Any]:
    return {
        "ok": False,
        "error": "invalid_run_id",
        "run_id": run_id,
        "message": "A non-empty run_id is required.",
    }


def valid_run_id(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip())


# Super engines (Hermes / CUA / Dayflow)
try:
    from super_engines import (
        cua_status,
        dayflow_timeline,
        hermes_chat,
        hermes_status,
        cancel_hermes_run,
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
            cancel_hermes_run,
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
        cancel_hermes_run = None  # type: ignore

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
    is_terminal=None,
    run_id: Optional[str] = None,
) -> str:
    """Shared upstream SSE control flow: read lines, emit deltas, complete or error.

    Providers differ only via request construction and `extract_delta(obj) -> Optional[str]`
    (or iterable of delta strings). OpenAI adapters pass stop_on_done=True for [DONE].
    """
    full: List[str] = []
    terminal_observed = False
    try:
        with http_json("POST", url, headers, body) as resp:
            if run_id:
                _PROVIDER_RUN_REGISTRY.attach_response(run_id, resp)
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
                        terminal_observed = True
                        break
                    try:
                        obj = json.loads(data)
                    except json.JSONDecodeError as exc:
                        raise ValueError("Malformed upstream SSE JSON") from exc
                    if not isinstance(obj, dict):
                        raise ValueError("Malformed upstream SSE JSON object")
                    if is_terminal is not None and is_terminal(obj):
                        terminal_observed = True
                    extracted = extract_delta(obj)
                    if extracted is None:
                        if terminal_observed and is_terminal is not None:
                            break
                        continue
                    if run_id and _PROVIDER_RUN_REGISTRY.is_cancel_requested(run_id):
                        if terminal_observed and is_terminal is not None:
                            break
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
                    if terminal_observed and is_terminal is not None:
                        break
    except urllib.error.HTTPError as e:
        err = e.read().decode("utf-8", errors="replace")
        if run_id and _PROVIDER_RUN_REGISTRY.is_cancel_requested(run_id):
            pending = provider_cancellation_payload(
                run_id,
                "pending",
                "Provider cancellation could not be confirmed.",
            )
            wfile.write(
                sse(
                    "runtime.error",
                    {"code": "provider_stop_pending", "message": pending["message"], **pending},
                )
            )
        else:
            wfile.write(sse("runtime.error", {"code": f"http_{e.code}", "message": redact(err)[:500]}))
        wfile.write(sse("done"))
        return ""
    except Exception as e:
        if run_id and _PROVIDER_RUN_REGISTRY.is_cancel_requested(run_id):
            pending = provider_cancellation_payload(
                run_id,
                "pending",
                "Provider cancellation could not be confirmed.",
            )
            wfile.write(
                sse(
                    "runtime.error",
                    {"code": "provider_stop_pending", "message": pending["message"], **pending},
                )
            )
        else:
            code = "malformed_stream" if isinstance(e, ValueError) else "upstream"
            wfile.write(sse("runtime.error", {"code": code, "message": redact(str(e))}))
        wfile.write(sse("done"))
        return ""
    finally:
        _PROVIDER_RUN_REGISTRY.finish(run_id, natural_completion=terminal_observed)

    text = "".join(full)
    if run_id and _PROVIDER_RUN_REGISTRY.is_cancel_requested(run_id):
        result = provider_cancellation_payload(
            run_id,
            "already_exited",
            "Provider finished before it could be stopped.",
        )
        wfile.write(
            sse(
                "runtime.error",
                {"code": "provider_completed_during_stop", "message": result["message"], **result},
            )
        )
        wfile.write(sse("done"))
        wfile.flush()
        return ""

    if not terminal_observed:
        wfile.write(
            sse(
                "runtime.error",
                {
                    "code": "incomplete_stream",
                    "message": "Provider stream ended before completion.",
                },
            )
        )
        wfile.write(sse("done"))
        wfile.flush()
        return ""

    wfile.write(sse("assistant.completed", {"text": text}))
    wfile.write(sse("done"))
    wfile.flush()
    return text


def stream_openai(
    messages: List[dict],
    creds: dict,
    wfile,
    *,
    run_id: Optional[str] = None,
) -> str:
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

    return stream_upstream_sse(
        wfile,
        url,
        headers,
        body,
        extract_delta,
        stop_on_done=True,
        run_id=run_id,
    )


def stream_gemini(
    messages: List[dict],
    creds: dict,
    wfile,
    *,
    run_id: Optional[str] = None,
) -> str:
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

    def is_terminal(obj: dict) -> bool:
        candidates = obj.get("candidates") or []
        return bool(candidates and candidates[0].get("finishReason"))

    return stream_upstream_sse(
        wfile,
        url,
        headers,
        body,
        extract_delta,
        is_terminal=is_terminal,
        run_id=run_id,
    )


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

        if path == "/v1/cancel":
            run_id = req.get("run_id")
            if not valid_run_id(run_id):
                self._send_json(400, invalid_run_id_payload(run_id))
                return
            self._send_json(200, _PROVIDER_RUN_REGISTRY.cancel(run_id))
            return

        if path == "/v1/super/hermes/cancel" and cancel_hermes_run:
            run_id = req.get("run_id")
            result = cancel_hermes_run(run_id)
            if result.get("status") not in HERMES_CANCELLATION_STATUSES:
                log("Hermes cancellation returned a status outside the typed contract")
                result = {
                    "run_id": run_id,
                    "status": "termination_failed",
                    "confirmed": False,
                    "retryable": True,
                    "message": "Hermes cancellation state could not be verified. Retry stopping it.",
                }
                self._send_json(500, result)
                return
            self._send_json(200, result)
            return

        if path == "/v1/super/hermes/chat":
            run_id = req.get("run_id")
            if not valid_run_id(run_id):
                self._send_json(400, invalid_run_id_payload(run_id))
                return
            if not hermes_chat:
                self._send_json(
                    503,
                    {"ok": False, "error": "hermes_unavailable", "run_id": run_id},
                )
                return
            prompt = req.get("prompt") or req.get("query") or ""
            result = hermes_chat(
                prompt,
                model=req.get("model"),
                toolsets=req.get("toolsets"),
                computer_use=bool(req.get("computer_use")),
                timeout=int(req.get("timeout") or 180),
                run_id=run_id,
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
        run_id = req.get("run_id")
        is_hermes = identity == "hermes" or engine == "hermes"

        if not valid_run_id(run_id):
            self._send_json(400, invalid_run_id_payload(run_id))
            return
        provider_reserved = False
        if not is_hermes:
            if not _PROVIDER_RUN_REGISTRY.reserve(run_id):
                self._send_json(
                    409,
                    {
                        "ok": False,
                        "error": "duplicate_run_id",
                        "run_id": run_id,
                        "message": "A provider run with this ID is still active.",
                    },
                )
                return
            provider_reserved = True

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        try:
            # Hermes agent path (forked harness)
            if is_hermes:
                if not hermes_chat:
                    self.wfile.write(sse("runtime.error", {"code": "no_hermes", "message": "Hermes engine unavailable"}))
                    self.wfile.write(sse("done"))
                else:
                    # Flatten last user message + optional context
                    user_bits = [m.get("content", "") for m in messages if m.get("role") == "user"]
                    prompt = "\n\n".join(user_bits[-6:]) if user_bits else "Hello"
                    result = hermes_chat(
                        prompt,
                        computer_use=computer_use,
                        run_id=run_id,
                    )
                    text = result.get("text") or result.get("error") or "No response"
                    # Fake stream for UI
                    emit_text_as_deltas(self.wfile, text, chunk=80)
                    if result.get("ok"):
                        self.wfile.write(sse("assistant.completed", {"text": text}))
                    else:
                        termination = result.get("termination")
                        error_payload = {
                            "code": str(result.get("error") or "hermes_failed"),
                            "message": redact(
                                str(
                                    result.get("message")
                                    or result.get("stderr")
                                    or (termination or {}).get("message")
                                    or result.get("error")
                                    or text
                                    or "hermes error"
                                )
                            ),
                        }
                        if isinstance(termination, dict):
                            for field in ("run_id", "status", "confirmed", "retryable"):
                                if field in termination:
                                    error_payload[field] = termination[field]
                        self.wfile.write(
                            sse(
                                "runtime.error",
                                error_payload,
                            )
                        )
                    self.wfile.write(sse("done"))
            elif identity == "deep_work":
                stream_gemini(messages, creds, self.wfile, run_id=run_id)
            else:
                stream_openai(messages, creds, self.wfile, run_id=run_id)
        except Exception:
            log(traceback.format_exc())
            try:
                self.wfile.write(sse("runtime.error", {"code": "internal", "message": "Sidecar internal error"}))
                self.wfile.write(sse("done"))
            except Exception:
                pass
        finally:
            if provider_reserved:
                _PROVIDER_RUN_REGISTRY.finish(run_id)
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
