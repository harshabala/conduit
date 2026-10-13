"""Sidecar auth, input validation and loopback-only guarantees (live server on an ephemeral port)."""

import http.client
import json
import sys
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import server  # noqa: E402

TOKEN = "unit-test-token-0123456789"


class LiveServerCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._saved = (server.AUTH_TOKEN, server.ALLOW_INSECURE, server.SIDECAR_NONCE)
        server.AUTH_TOKEN = TOKEN
        server.ALLOW_INSECURE = False
        server.SIDECAR_NONCE = "nonce-abc"
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        cls.port = cls.httpd.server_address[1]
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()
        server.AUTH_TOKEN, server.ALLOW_INSECURE, server.SIDECAR_NONCE = cls._saved

    def request(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            return resp.status, resp.read()
        finally:
            conn.close()

    def auth(self, extra=None):
        return {"Authorization": f"Bearer {TOKEN}", **(extra or {})}


class AuthTests(LiveServerCase):
    def test_health_requires_token(self):
        status, _ = self.request("GET", "/health")
        self.assertEqual(status, 401)

    def test_wrong_token_rejected(self):
        status, _ = self.request("GET", "/health", headers={"Authorization": "Bearer nope"})
        self.assertEqual(status, 401)

    def test_post_requires_token(self):
        status, _ = self.request("POST", "/v1/message", body=b"{}")
        self.assertEqual(status, 401)

    def test_health_with_token_echoes_nonce_and_version(self):
        status, body = self.request("GET", "/health", headers=self.auth())
        self.assertEqual(status, 200)
        data = json.loads(body)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(data["nonce"], "nonce-abc")
        self.assertEqual(data["protocol_version"], server.PROTOCOL_VERSION)

    def test_alt_header_accepted(self):
        status, _ = self.request("GET", "/health", headers={"X-Conduit-Token": TOKEN})
        self.assertEqual(status, 200)

    def test_unknown_route_404(self):
        status, _ = self.request("GET", "/nope", headers=self.auth())
        self.assertEqual(status, 404)

    def test_empty_token_denies_everything(self):
        saved = server.AUTH_TOKEN
        server.AUTH_TOKEN = ""
        try:
            status, _ = self.request("GET", "/health", headers=self.auth())
            self.assertEqual(status, 401)
        finally:
            server.AUTH_TOKEN = saved


class ValidationTests(LiveServerCase):
    def test_invalid_json(self):
        status, _ = self.request("POST", "/v1/message", body=b"{not json", headers=self.auth())
        self.assertEqual(status, 400)

    def test_non_object_json(self):
        status, _ = self.request("POST", "/v1/message", body=b"[1,2]", headers=self.auth())
        self.assertEqual(status, 400)

    def test_bad_content_length(self):
        status, _ = self.request("POST", "/v1/message", body=b"{}", headers=self.auth({"Content-Length": "abc"}))
        self.assertEqual(status, 400)

    def test_oversized_body_rejected_before_read(self):
        status, _ = self.request(
            "POST",
            "/v1/message",
            body=b"{}",
            headers=self.auth({"Content-Length": str(server.MAX_BODY_BYTES + 1)}),
        )
        self.assertEqual(status, 413)

    def test_missing_key_streams_error_and_done(self):
        payload = json.dumps({"identity_id": "work_fast", "messages": []}).encode()
        status, body = self.request("POST", "/v1/message", body=payload, headers=self.auth())
        self.assertEqual(status, 200)
        text = body.decode()
        self.assertIn("missing_key", text)
        self.assertIn('"type": "done"', text)


class HermesParamTests(unittest.TestCase):
    def test_defaults(self):
        params = server.validate_hermes_params({"prompt": "hi"})
        self.assertEqual(params["timeout"], 180)
        self.assertFalse(params["computer_use"])

    def test_rejects_flag_injection_in_model(self):
        self.assertIsNone(server.validate_hermes_params({"prompt": "x", "model": "--yolo; rm"}))

    def test_rejects_bad_toolsets_and_types(self):
        self.assertIsNone(server.validate_hermes_params({"prompt": "x", "toolsets": "a b"}))
        self.assertIsNone(server.validate_hermes_params({"prompt": 5}))
        self.assertIsNone(server.validate_hermes_params({"prompt": "x", "timeout": "10"}))

    def test_rejects_timeout_out_of_range(self):
        self.assertIsNone(server.validate_hermes_params({"prompt": "x", "timeout": 100000}))
        self.assertIsNone(server.validate_hermes_params({"prompt": "x", "timeout": -5}))

    def test_accepts_valid(self):
        params = server.validate_hermes_params(
            {"prompt": "x", "model": "vendor/model-1.5", "toolsets": "web,files", "timeout": 30}
        )
        self.assertEqual(params["timeout"], 30)


class LoopbackTests(unittest.TestCase):
    def test_loopback_hosts(self):
        for host in ("127.0.0.1", "localhost", "::1", "127.0.0.2"):
            self.assertTrue(server.is_loopback_host(host), host)

    def test_non_loopback_hosts(self):
        for host in ("0.0.0.0", "192.168.1.5", "example.com", "::", ""):
            self.assertFalse(server.is_loopback_host(host), host)


class RedactionTests(unittest.TestCase):
    def test_redacts_bearer_openai_and_google_keys(self):
        text = "Authorization: Bearer abc.def-123 key sk-abcdefghijklmnop AIzaSyABCDEFGHIJKLMNOP"
        out = server.redact(text)
        self.assertNotIn("abc.def-123", out)
        self.assertNotIn("sk-abcdefghijklmnop", out)
        self.assertNotIn("AIzaSyABCDEFGHIJKLMNOP", out)

    def test_plain_text_untouched(self):
        self.assertEqual(server.redact("hello world"), "hello world")


class GeminiKeyTests(unittest.TestCase):
    def test_key_sent_in_header_not_url(self):
        import io
        from unittest import mock

        captured = {}

        def fake_stream(wfile, url, headers, body, extract, **_kw):
            captured["url"], captured["headers"] = url, headers
            return ""

        with mock.patch.object(server, "stream_upstream_sse", fake_stream):
            server.stream_gemini([{"role": "user", "content": "hi"}], {"gemini_api_key": "secret-key"}, io.BytesIO())
        self.assertNotIn("secret-key", captured["url"])
        self.assertEqual(captured["headers"]["x-goog-api-key"], "secret-key")


if __name__ == "__main__":
    unittest.main()
