"""Characterize _stream_upstream [DONE] handling (OpenAI vs Gemini)."""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import server  # noqa: E402


class FakeResp:
    def __init__(self, lines: list[bytes]):
        self._lines = list(lines)

    def readline(self) -> bytes:
        if not self._lines:
            return b""
        return self._lines.pop(0)

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class FakeWfile:
    def __init__(self):
        self.chunks: list[bytes] = []

    def write(self, data: bytes) -> None:
        self.chunks.append(data)

    def flush(self) -> None:
        pass

    def text(self) -> str:
        return b"".join(self.chunks).decode("utf-8")


def _run(lines: list[bytes], *, stop_on_done: bool) -> tuple[list, str, str]:
    seen: list = []
    wfile = FakeWfile()

    def on_obj(obj: dict, full: list[str]) -> None:
        seen.append(obj)
        full.append(json.dumps(obj, sort_keys=True))

    fake = FakeResp(lines)

    def fake_http_json(*_args, **_kwargs):
        return fake

    with patch.object(server, "http_json", fake_http_json):
        completed = server._stream_upstream(
            "http://example.test",
            {},
            {},
            wfile,
            on_obj,
            stop_on_done=stop_on_done,
        )
    return seen, completed, wfile.text()


class StreamUpstreamDoneTests(unittest.TestCase):
    def test_openai_stop_on_done_true_stops_at_done(self):
        seen, completed, out = _run(
            [
                b'data: {"n": 1}\n',
                b"data: [DONE]\n",
                b'data: {"n": 2}\n',
            ],
            stop_on_done=True,
        )
        self.assertEqual(seen, [{"n": 1}])
        self.assertNotIn('"n": 2', completed)
        self.assertIn("assistant.completed", out)

    def test_gemini_stop_on_done_false_skips_non_json_done_and_continues(self):
        seen, completed, out = _run(
            [
                b'data: {"n": 1}\n',
                b"data: [DONE]\n",
                b'data: {"n": 2}\n',
            ],
            stop_on_done=False,
        )
        self.assertEqual(seen, [{"n": 1}, {"n": 2}])
        self.assertIn('"n": 2', completed)
        self.assertIn("assistant.completed", out)


if __name__ == "__main__":
    unittest.main()
