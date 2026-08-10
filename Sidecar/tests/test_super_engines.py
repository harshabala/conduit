import sys
import threading
import time
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import super_engines  # noqa: E402


class SuperEngineCancellationTests(unittest.TestCase):
    def test_cua_run_can_be_cancelled_by_opaque_run_id(self):
        result = {}

        def run():
            result["value"] = super_engines.run_cmd(
                [sys.executable, "-c", "import time; time.sleep(5)"],
                timeout=10,
                cancel_key="cu_test_cancel",
            )

        worker = threading.Thread(target=run)
        worker.start()

        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            with super_engines._PROCESS_LOCK:
                if "cu_test_cancel" in super_engines._ACTIVE_RUN_PROCESSES:
                    break
            time.sleep(0.01)

        self.assertTrue(super_engines.cancel_cua_run("cu_test_cancel"))
        worker.join(timeout=3)
        self.assertFalse(worker.is_alive())
        self.assertEqual(result["value"][0], 130)
        self.assertEqual(result["value"][2], "cancelled")


if __name__ == "__main__":
    unittest.main()
