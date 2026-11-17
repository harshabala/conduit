"""Goal routes: token required, 503 without an engine, create/inbox/resolve over loopback."""

import http.client
import json
import sys
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import goals  # noqa: E402
import server  # noqa: E402

TOKEN = "unit-test-token-0123456789"


class GoalRoutes(unittest.TestCase):
    def setUp(self):
        self._saved = (server.AUTH_TOKEN, server.ALLOW_INSECURE, server.GOAL_ENGINE)
        server.AUTH_TOKEN, server.ALLOW_INSECURE = TOKEN, False
        self.tmp = tempfile.TemporaryDirectory()
        self.engine = goals.GoalEngine(Path(self.tmp.name) / "Goals", poll_interval=0.01)
        self.engine.start()
        server.GOAL_ENGINE = self.engine
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.engine.stop()
        self.tmp.cleanup()
        server.AUTH_TOKEN, server.ALLOW_INSECURE, server.GOAL_ENGINE = self._saved

    def call(self, method, path, body=None, auth=True):
        conn = http.client.HTTPConnection("127.0.0.1", self.httpd.server_address[1], timeout=10)
        headers = {"Authorization": f"Bearer {TOKEN}"} if auth else {}
        data = json.dumps(body) if body is not None else None
        conn.request(method, path, body=data, headers=headers)
        resp = conn.getresponse()
        out = resp.read()
        conn.close()
        return resp.status, json.loads(out)

    def wait_state(self, gid, state):
        import time

        for _ in range(500):
            if self.call("GET", f"/v1/goals/{gid}")[1]["state"] == state:
                return
            time.sleep(0.02)
        self.fail("timeout")

    def test_requires_token(self):
        for method, path in (("GET", "/v1/goals"), ("GET", "/v1/goals/inbox"), ("POST", "/v1/goals")):
            self.assertEqual(self.call(method, path, {} if method == "POST" else None, auth=False)[0], 401)

    def test_unavailable_without_engine(self):
        server.GOAL_ENGINE = None
        self.assertEqual(self.call("GET", "/v1/goals")[0], 503)

    def test_create_inbox_approve_flow_and_errors(self):
        step = {
            "kind": "demo.external",
            "title": "pretend send",
            "reads": [],
            "writes": ["s.txt"],
            "risk": "R3",
            "params": {},
        }
        code, goal = self.call("POST", "/v1/goals", {"title": "g", "steps": [step]})
        self.assertEqual(code, 200)
        gid = goal["id"]
        self.wait_state(gid, "needs_owner")
        item = self.call("GET", "/v1/goals/inbox")[1]["items"][0]
        self.assertEqual(item["needs"], "approval")
        base = f"/v1/goals/{gid}/steps/s1/resolve"
        self.assertEqual(self.call("POST", base, {"decision": "approve"})[0], 409)
        self.assertEqual(self.call("POST", "/v1/goals", {"title": "g", "steps": [{"kind": "x"}]})[0], 400)
        self.assertEqual(self.call("GET", "/v1/goals/goal_000000000000")[0], 404)
        code, _ = self.call(
            "POST", base, {"decision": "approve", "approval_ref": "act_1234567", "fingerprint": item["fingerprint"]}
        )
        self.assertEqual(code, 200)
        self.wait_state(gid, "done")
        self.assertEqual(self.call("GET", "/v1/goals/inbox")[1]["items"], [])

    def test_find_roles_template_runs_on_the_fake_provider(self):
        profile = {
            "target_roles": ["Product Manager"],
            "locations": ["London", "Berlin", "Manchester", "Remote"],
            "base_cv": "Jane\n\nSKILLS\nSQL, agile\n",
        }
        code, goal = self.call("POST", "/v1/goals", {"template": "find_roles", "profile": profile})
        self.assertEqual(code, 200)
        self.wait_state(goal["id"], "needs_owner")
        item = self.call("GET", "/v1/goals/inbox")[1]["items"][0]
        self.assertTrue(item["question"].startswith("Review 20 listings and 20 CV variants"))
        self.assertEqual(self.call("POST", "/v1/goals", {"template": "find_roles", "profile": "x"})[0], 400)


if __name__ == "__main__":
    unittest.main()
