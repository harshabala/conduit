import io
import json
import sys
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

from server import Handler, redact, stream_openai, stream_upstream_sse  # noqa: E402
from super_engines import cancel_hermes_run, hermes_status  # noqa: E402


class _Response:
    def __init__(self, chunks):
        self._chunks = iter(chunks)

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False

    def readline(self):
        return next(self._chunks, b"")


class ServerTests(unittest.TestCase):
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

    def test_cancel_hermes_run_terminates_registered_process(self):
        process = mock.Mock()
        process.poll.return_value = None
        process.returncode = -15

        with mock.patch.dict("super_engines._ACTIVE_HERMES_PROCESSES", {"run-1": process}):
            result = cancel_hermes_run("run-1")

        self.assertTrue(result["cancelled"])
        process.terminate.assert_called_once_with()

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
