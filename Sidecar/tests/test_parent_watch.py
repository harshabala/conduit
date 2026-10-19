"""The sidecar must not outlive the app that spawned it (crash, SIGKILL, SIGTERM)."""

import os
import signal
import subprocess
import sys
import textwrap
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "conduit_runtime" / "server.py"
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import server  # noqa: E402


class ParentGoneTests(unittest.TestCase):
    def test_same_parent_is_alive(self):
        self.assertFalse(server.parent_gone(4242, getppid=lambda: 4242))

    def test_reparented_means_gone(self):
        self.assertTrue(server.parent_gone(4242, getppid=lambda: 1))


class ExitWithParentTests(unittest.TestCase):
    def test_sidecar_exits_when_parent_is_killed(self):
        # A stand-in "app" spawns the sidecar the way RuntimeManager does, prints its pid, then waits.
        parent_code = textwrap.dedent(
            f"""
            import subprocess, sys, time
            child = subprocess.Popen(
                [sys.executable, {str(SERVER)!r}, "--port", "0", "--exit-with-parent"],
                env={{"CONDUIT_SIDECAR_TOKEN": "t", "PATH": "/usr/bin:/bin"}},
                stderr=subprocess.DEVNULL,
            )
            print(child.pid, flush=True)
            time.sleep(60)
            """
        )
        parent = subprocess.Popen([sys.executable, "-c", parent_code], stdout=subprocess.PIPE, text=True)
        child_pid = int(parent.stdout.readline())
        try:
            time.sleep(0.5)
            os.kill(child_pid, 0)  # running while the parent lives
            parent.send_signal(signal.SIGKILL)
            parent.wait()
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                try:
                    os.kill(child_pid, 0)
                except ProcessLookupError:
                    return
                time.sleep(0.1)
            self.fail("sidecar outlived its parent")
        finally:
            for pid in (child_pid, parent.pid):
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            parent.stdout.close()


if __name__ == "__main__":
    unittest.main()
