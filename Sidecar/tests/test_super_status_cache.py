"""/health must stay cheap: engine probes spawn subprocesses and are cached."""

import json
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import server  # noqa: E402
from test_auth_and_validation import LiveServerCase  # noqa: E402


def _boom():
    raise AssertionError("engine probe must not run")


class HealthDoesNotProbeEnginesTests(LiveServerCase):
    def test_health_never_calls_engine_probes(self):
        with (
            mock.patch.object(server, "super_status", side_effect=_boom),
            mock.patch.object(server, "hermes_status", side_effect=_boom),
        ):
            status, body = self.request("GET", "/health", headers=self.auth())
        self.assertEqual(status, 200)
        data = json.loads(body)
        self.assertEqual(data["status"], "ok")
        self.assertNotIn("super_error", data)

    def test_providers_use_cached_probe(self):
        server.invalidate_super_status()
        fake = {"hermes": {"installed": True}}
        with mock.patch.object(server, "super_status", return_value=fake) as probe:
            for _ in range(3):
                status, body = self.request("GET", "/v1/providers", headers=self.auth())
                self.assertEqual(status, 200)
        self.assertEqual(probe.call_count, 1)
        hermes = [i for i in json.loads(body)["identities"] if i["id"] == "hermes"][0]
        self.assertTrue(hermes["configured"])
        server.invalidate_super_status()

    def test_super_status_refresh_query_bypasses_cache(self):
        server.invalidate_super_status()
        with mock.patch.object(server, "super_status", side_effect=[{"n": 1}, {"n": 2}, {"n": 3}]) as probe:
            _, first = self.request("GET", "/v1/super/status", headers=self.auth())
            _, cached = self.request("GET", "/v1/super/status", headers=self.auth())
            _, fresh = self.request("GET", "/v1/super/status?refresh=1", headers=self.auth())
        self.assertEqual([json.loads(b)["n"] for b in (first, cached, fresh)], [1, 1, 2])
        self.assertEqual(probe.call_count, 2)
        server.invalidate_super_status()


class SuperStatusCacheTests(unittest.TestCase):
    def setUp(self):
        server.invalidate_super_status()

    def tearDown(self):
        server.invalidate_super_status()

    def test_cached_within_ttl_and_refreshed_after(self):
        clock = [100.0]
        with mock.patch.object(server, "super_status", side_effect=[{"n": 1}, {"n": 2}]) as probe:
            self.assertEqual(server.cached_super_status(now=lambda: clock[0])["n"], 1)
            clock[0] += server.SUPER_STATUS_TTL - 1
            self.assertEqual(server.cached_super_status(now=lambda: clock[0])["n"], 1)
            clock[0] += 2
            self.assertEqual(server.cached_super_status(now=lambda: clock[0])["n"], 2)
        self.assertEqual(probe.call_count, 2)

    def test_invalidate_forces_refresh(self):
        with mock.patch.object(server, "super_status", side_effect=[{"n": 1}, {"n": 2}]):
            self.assertEqual(server.cached_super_status()["n"], 1)
            server.invalidate_super_status()
            self.assertEqual(server.cached_super_status()["n"], 2)


if __name__ == "__main__":
    unittest.main()
