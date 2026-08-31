import io
import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import super_engines  # noqa: E402
from server import Handler, redact, stream_openai, stream_upstream_sse  # noqa: E402
from super_engines import cancel_hermes_run, hermes_chat, hermes_status  # noqa: E402


class _Response:
    def __init__(self, chunks):
        self._chunks = iter(chunks)

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def readline(self):
        return next(self._chunks, b"")


class _ScriptedProcess:
    def __init__(self, wait_outcomes):
        self._wait_outcomes = iter(wait_outcomes)
        self.returncode = None
        self.terminate_calls = 0
        self.kill_calls = 0

    def poll(self):
        return self.returncode

    def terminate(self):
        self.terminate_calls += 1

    def kill(self):
        self.kill_calls += 1

    def wait(self, timeout):
        outcome = next(self._wait_outcomes, "timeout")
        if outcome == "timeout":
            raise subprocess.TimeoutExpired("hermes", timeout)
        self.returncode = -9 if self.kill_calls else -15
        return self.returncode


class ServerTests(unittest.TestCase):
    def make_registry(self):
        registry_type = getattr(super_engines, "HermesRunRegistry", None)
        self.assertIsNotNone(
            registry_type,
            "HermesRunRegistry must own reservation and cancellation state",
        )
        return registry_type(term_grace_seconds=0.001, kill_grace_seconds=0.001)

    def test_redact_hides_api_key_assignment(self):
        self.assertEqual(
            redact('api_key="sk-secret-value-123"'),
            "[REDACTED]",
        )

    def test_openai_missing_key_emits_error_and_done(self):
        out = io.BytesIO()

        stream_openai([{"role": "user", "content": "hi"}], {}, out)

        body = out.getvalue().decode()
        self.assertIn('"code": "missing_key"', body)
        self.assertIn('"type": "done"', body)

    def test_sse_helper_emits_delta_completed_and_done(self):
        out = io.BytesIO()
        response = _Response(
            [b'data: {"choices":[{"delta":{"content":"Hi"}}]}\n\n']
        )

        with mock.patch("server.http_json", return_value=response):
            stream_upstream_sse(
                out,
                "https://example.invalid",
                {},
                {},
                lambda obj: (obj.get("choices") or [{}])[0]
                .get("delta", {})
                .get("content"),
                stop_on_done=True,
            )

        body = out.getvalue().decode()
        self.assertIn('"assistant.delta"', body)
        self.assertIn('"assistant.completed"', body)
        self.assertIn('"done"', body)

    @mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes")
    @mock.patch("super_engines.run_cmd", return_value=(1, "hermes 1.2.3", "version failed"))
    def test_failed_hermes_version_output_is_unavailable(self, _run_cmd, _hermes_bin):
        status = hermes_status()

        self.assertFalse(status["installed"])
        self.assertIsNone(status["path"])
        self.assertIsNone(status["version"])

    def test_cancellation_before_registration_is_not_lost(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["exit"])

        pending = registry.cancel("run-race")
        self.assertEqual(pending["status"], "pending")
        self.assertFalse(pending["confirmed"])
        self.assertTrue(registry.reserve("run-race"))

        status = registry.register("run-race", process)

        self.assertEqual(status, "confirmed_stopped")
        self.assertEqual(process.terminate_calls, 1)

    def test_term_survivor_that_exits_after_kill_is_confirmed(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["timeout", "exit"])
        self.assertTrue(registry.reserve("run-kill"))
        self.assertEqual(registry.register("run-kill", process), "registered")

        result = registry.cancel("run-kill")

        self.assertEqual(result["status"], "confirmed_stopped")
        self.assertTrue(result["confirmed"])
        self.assertEqual(process.terminate_calls, 1)
        self.assertEqual(process.kill_calls, 1)

    def test_process_surviving_both_waits_remains_registered(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["timeout", "timeout"])
        self.assertTrue(registry.reserve("run-survivor"))
        self.assertEqual(registry.register("run-survivor", process), "registered")

        result = registry.cancel("run-survivor")

        self.assertEqual(result["status"], "termination_failed")
        self.assertFalse(result["confirmed"])
        self.assertTrue(result["retryable"])
        self.assertFalse(registry.reserve("run-survivor"))

    def test_retry_after_termination_failure(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["timeout", "timeout", "exit"])
        self.assertTrue(registry.reserve("run-retry"))
        self.assertEqual(registry.register("run-retry", process), "registered")
        self.assertEqual(registry.cancel("run-retry")["status"], "termination_failed")

        retried = registry.cancel("run-retry")

        self.assertEqual(retried["status"], "confirmed_stopped")
        self.assertTrue(retried["confirmed"])
        self.assertEqual(process.terminate_calls, 2)

    def test_duplicate_run_ids_are_rejected(self):
        registry = self.make_registry()

        self.assertTrue(registry.reserve("run-duplicate"))
        self.assertFalse(registry.reserve("run-duplicate"))

    def test_hermes_chat_rejects_duplicate_before_process_launch(self):
        registry = self.make_registry()
        self.assertTrue(registry.reserve("run-duplicate"))

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen") as popen,
            mock.patch.object(
                super_engines,
                "_HERMES_RUN_REGISTRY",
                registry,
                create=True,
            ),
        ):
            result = hermes_chat("hello", run_id="run-duplicate")

        self.assertEqual(result["error"], "duplicate_run_id")
        popen.assert_not_called()

    def test_cancel_hermes_run_returns_typed_not_found_payload(self):
        result = cancel_hermes_run(None)

        self.assertIn("status", result)
        self.assertEqual(result["status"], "not_found")
        self.assertFalse(result["confirmed"])
        self.assertFalse(result["retryable"])
        self.assertTrue(result["message"])

    def test_cancel_route_rejects_status_outside_typed_contract(self):
        raw = json.dumps({"run_id": "run-invalid"}).encode()
        handler = Handler.__new__(Handler)
        handler.path = "/v1/super/hermes/cancel"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()

        with (
            mock.patch.object(Handler, "_require_auth", return_value=True),
            mock.patch.object(Handler, "send_response") as send_response,
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch("server.log"),
            mock.patch(
                "server.cancel_hermes_run",
                return_value={"run_id": "run-invalid", "status": "legacy_success"},
            ),
        ):
            handler.do_POST()

        send_response.assert_called_once_with(500)
        result = json.loads(handler.wfile.getvalue())
        self.assertEqual(result["status"], "termination_failed")
        self.assertFalse(result["confirmed"])
        self.assertTrue(result["retryable"])

    def test_message_route_passes_run_id_to_hermes(self):
        raw = json.dumps(
            {
                "identity_id": "hermes",
                "engine": "hermes",
                "computer_use": True,
                "run_id": "chat-run-1",
                "messages": [{"role": "user", "content": "hello"}],
            }
        ).encode()
        handler = Handler.__new__(Handler)
        handler.path = "/v1/message"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()
        handler.close_connection = False

        with (
            mock.patch.object(Handler, "_require_auth", return_value=True),
            mock.patch.object(Handler, "send_response"),
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch(
                "server.hermes_chat",
                return_value={"ok": True, "text": "done"},
            ) as chat,
        ):
            handler.do_POST()

        chat.assert_called_once_with(
            "hello",
            computer_use=True,
            run_id="chat-run-1",
        )


if __name__ == "__main__":
    unittest.main()
