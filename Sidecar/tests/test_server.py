import io
import sys
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

from server import emit_agent_event, redact, stream_openai, stream_upstream_sse  # noqa: E402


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

    def test_agent_event_is_redacted_and_does_not_include_prompt(self):
        out = io.BytesIO()

        emit_agent_event(
            out,
            phase="started",
            run_id="cu_1",
            session_id="ses_1",
            summary="Started api_key=sk-secret-value-123",
        )

        body = out.getvalue().decode()
        self.assertIn('"agent.event"', body)
        self.assertIn('"run_id": "cu_1"', body)
        self.assertNotIn("sk-secret-value-123", body)
        self.assertNotIn("prompt", body.lower())


if __name__ == "__main__":
    unittest.main()
