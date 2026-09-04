import io
import inspect
import json
import os
import signal
import subprocess
import sys
import threading
import time
import unittest
from contextlib import contextmanager
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "conduit_runtime"))

import super_engines  # noqa: E402
from server import (  # noqa: E402
    Handler,
    ProviderRunRegistry,
    redact,
    stream_openai,
    stream_upstream_sse,
)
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


class _ClosableResponse:
    def __init__(self):
        self.closed = threading.Event()

    def close(self):
        self.closed.set()


class _ScriptedProcess:
    _next_pid = 45000

    def __init__(self, wait_outcomes):
        self._wait_outcomes = iter(wait_outcomes)
        self.pid = _ScriptedProcess._next_pid
        _ScriptedProcess._next_pid += 1
        self.returncode = None
        self.group_alive = True
        self.terminate_calls = 0
        self.kill_calls = 0

    def poll(self):
        return self.returncode

    def terminate(self):
        self.terminate_calls += 1

    def kill(self):
        self.kill_calls += 1

    def signal_group(self, sent_signal):
        if sent_signal == signal.SIGTERM:
            self.terminate()
        elif sent_signal == signal.SIGKILL:
            self.kill()

    def wait(self, timeout):
        outcome = next(self._wait_outcomes, "timeout")
        if outcome == "timeout":
            raise subprocess.TimeoutExpired("hermes", timeout)
        self.returncode = -9 if self.kill_calls else -15
        self.group_alive = False
        return self.returncode


class _SlowScriptedProcess(_ScriptedProcess):
    def __init__(self, wait_outcomes, delay):
        super().__init__(wait_outcomes)
        self.delay = delay

    def wait(self, timeout):
        time.sleep(self.delay)
        return super().wait(timeout)


class _TimeoutCommunicateProcess(_ScriptedProcess):
    def __init__(self, wait_outcomes):
        super().__init__(wait_outcomes)
        self.communicate_calls = 0

    def communicate(self, timeout):
        self.communicate_calls += 1
        if self.communicate_calls == 1:
            raise subprocess.TimeoutExpired("hermes", timeout, output="partial")
        if self.poll() is None:
            raise subprocess.TimeoutExpired("hermes", timeout)
        return ("", "")


class _ByteTimeoutCommunicateProcess(_ScriptedProcess):
    def __init__(self, follow_up):
        super().__init__(["exit"])
        self._follow_up = follow_up
        self.communicate_calls = 0

    def communicate(self, timeout):
        self.communicate_calls += 1
        if self.communicate_calls == 1:
            raise subprocess.TimeoutExpired(
                "hermes",
                timeout,
                output=b"partial output",
                stderr=b"partial stderr",
            )
        return self._follow_up


class _DiesAfterFinalFailedPollProcess(_ScriptedProcess):
    """Exit immediately after TERM/KILL's last unsuccessful liveness poll."""

    def __init__(self):
        super().__init__(["timeout", "timeout"])
        self._alive_polls_before_exit = None

    def poll(self):
        if self._alive_polls_before_exit is not None:
            if self._alive_polls_before_exit > 0:
                self._alive_polls_before_exit -= 1
                return None
            self.returncode = -9
            self.group_alive = False
            self._alive_polls_before_exit = None
        return super().poll()

    def wait(self, timeout):
        try:
            return super().wait(timeout)
        except subprocess.TimeoutExpired:
            if self.kill_calls:
                self._alive_polls_before_exit = 1
            raise


class _TimeoutThenDiesAfterFinalFailedPollProcess(
    _DiesAfterFinalFailedPollProcess
):
    def communicate(self, timeout):
        raise subprocess.TimeoutExpired("hermes", timeout, output="partial")


class _CommunicateOSErrorProcess(_ScriptedProcess):
    def communicate(self, timeout):
        raise OSError("Hermes output pipe failed")


class _ParentExitedWithLiveGroupProcess(_ScriptedProcess):
    def communicate(self, timeout):
        self.returncode = 1
        return ("", "Hermes parent exited while its descendant remained")


@contextmanager
def fake_process_groups(*processes):
    by_pid = {process.pid: process for process in processes}

    def killpg(process_group_id, sent_signal):
        by_pid[process_group_id].signal_group(sent_signal)

    def group_exists(process_group_id):
        process = by_pid.get(process_group_id)
        return bool(process and process.group_alive)

    with (
        mock.patch("super_engines.os.killpg", side_effect=killpg) as signal_group,
        mock.patch(
            "super_engines._process_group_exists",
            side_effect=group_exists,
            create=True,
        ),
    ):
        yield signal_group


def process_group_exists(process_group_id):
    try:
        os.killpg(process_group_id, 0)
    except ProcessLookupError:
        return False
    return True


class ServerTests(unittest.TestCase):
    def make_registry(self):
        registry_type = getattr(super_engines, "HermesRunRegistry", None)
        self.assertIsNotNone(
            registry_type,
            "HermesRunRegistry must own reservation and cancellation state",
        )
        return registry_type(term_grace_seconds=0.001, kill_grace_seconds=0.001)

    def test_provider_registry_waits_for_natural_finish_before_confirming_stop(self):
        registry = ProviderRunRegistry(wait_timeout_seconds=0.2)
        run_id = "provider-run-1"
        response = _ClosableResponse()

        self.assertTrue(registry.reserve(run_id))
        self.assertFalse(registry.reserve(run_id))
        registry.attach_response(run_id, response)

        result_holder = {}
        cancellation = threading.Thread(
            target=lambda: result_holder.setdefault("result", registry.cancel(run_id))
        )
        cancellation.start()

        self.assertFalse(response.closed.wait(timeout=0.05))
        registry.finish(run_id, natural_completion=True)
        cancellation.join(timeout=0.5)

        self.assertFalse(cancellation.is_alive())
        self.assertEqual(result_holder["result"]["status"], "already_exited")
        self.assertTrue(result_holder["result"]["confirmed"])

    def test_provider_registry_keeps_uncertain_cancel_reserved(self):
        registry = ProviderRunRegistry(wait_timeout_seconds=0)
        run_id = "provider-run-uncertain"

        self.assertTrue(registry.reserve(run_id))
        self.assertEqual(registry.cancel(run_id)["status"], "pending")
        registry.finish(run_id)

        result = registry.cancel(run_id)
        self.assertEqual(result["status"], "pending")
        self.assertFalse(result["confirmed"])
        self.assertFalse(registry.reserve(run_id))

    def test_provider_registry_normalizes_run_ids(self):
        registry = ProviderRunRegistry(wait_timeout_seconds=0)
        response = _ClosableResponse()

        self.assertTrue(registry.reserve("provider-run-normalized"))
        registry.attach_response(" provider-run-normalized ", response)
        self.assertEqual(
            registry.cancel(" provider-run-normalized ")["status"],
            "pending",
        )

    def test_provider_registry_reports_pending_without_releasing_run(self):
        registry = ProviderRunRegistry(wait_timeout_seconds=0)
        run_id = "provider-run-2"

        self.assertTrue(registry.reserve(run_id))
        result = registry.cancel(run_id)

        self.assertEqual(result["status"], "pending")
        self.assertFalse(result["confirmed"])
        self.assertTrue(result["retryable"])
        self.assertFalse(registry.reserve(run_id))

    def assert_rest_and_sse_failure_match(
        self,
        result,
        *,
        run_id,
        expected_code,
        expected_process_code,
        expected_message,
        expected_termination_status="already_exited",
    ):
        rest_raw = json.dumps({"prompt": "hello", "run_id": run_id}).encode()
        rest_handler = Handler.__new__(Handler)
        rest_handler.path = "/v1/super/hermes/chat"
        rest_handler.headers = {"Content-Length": str(len(rest_raw))}
        rest_handler.rfile = io.BytesIO(rest_raw)
        rest_handler.wfile = io.BytesIO()

        with (
            mock.patch.object(Handler, "_require_auth", return_value=True),
            mock.patch.object(Handler, "send_response") as rest_send_response,
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch("server.hermes_chat", return_value=result),
        ):
            rest_handler.do_POST()

        rest_send_response.assert_called_once_with(502)
        rest = json.loads(rest_handler.wfile.getvalue())
        termination = rest["termination"]
        self.assertEqual(rest["code"], expected_process_code)
        self.assertEqual(rest["error"], expected_code)
        self.assertIn("message", rest)
        self.assertEqual(rest["message"], expected_message)
        self.assertEqual(termination["run_id"], run_id)
        self.assertEqual(termination["status"], expected_termination_status)
        self.assertTrue(termination["confirmed"])
        self.assertFalse(termination["retryable"])
        self.assertEqual(termination["message"], expected_message)

        sse_raw = json.dumps(
            {
                "identity_id": "hermes",
                "engine": "hermes",
                "run_id": run_id,
                "messages": [{"role": "user", "content": "hello"}],
            }
        ).encode()
        sse_handler = Handler.__new__(Handler)
        sse_handler.path = "/v1/message"
        sse_handler.headers = {"Content-Length": str(len(sse_raw))}
        sse_handler.rfile = io.BytesIO(sse_raw)
        sse_handler.wfile = io.BytesIO()
        sse_handler.close_connection = False

        with (
            mock.patch.object(Handler, "_require_auth", return_value=True),
            mock.patch.object(Handler, "send_response") as sse_send_response,
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch("server.hermes_chat", return_value=result),
        ):
            sse_handler.do_POST()

        sse_send_response.assert_called_once_with(200)
        frames = [
            json.loads(line.removeprefix("data: "))
            for line in sse_handler.wfile.getvalue().decode().splitlines()
            if line.startswith("data: ")
        ]
        runtime_error = next(
            frame["payload"]
            for frame in frames
            if frame["type"] == "runtime.error"
        )
        self.assertEqual(runtime_error["code"], rest["error"])
        self.assertEqual(runtime_error["message"], rest["message"])
        for field in ("run_id", "status", "confirmed", "retryable"):
            self.assertEqual(runtime_error[field], termination[field])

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
            [
                b'data: {"choices":[{"delta":{"content":"Hi"}}]}\n\n',
                b"data: [DONE]\n\n",
            ]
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

    def test_sse_helper_rejects_malformed_upstream_json(self):
        out = io.BytesIO()
        response = _Response([b"data: {not-json}\n\n"])

        with mock.patch("server.http_json", return_value=response):
            stream_upstream_sse(
                out,
                "https://example.invalid",
                {},
                {},
                lambda _obj: "ignored",
                stop_on_done=True,
            )

        body = out.getvalue().decode()
        self.assertIn('"code": "malformed_stream"', body)
        self.assertIn('"type": "done"', body)
        self.assertNotIn('"assistant.completed"', body)

    def test_sse_helper_rejects_eof_without_terminal_marker(self):
        out = io.BytesIO()
        response = _Response(
            [b'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n']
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
        self.assertIn('"code": "incomplete_stream"', body)
        self.assertIn('"type": "done"', body)
        self.assertNotIn('"assistant.completed"', body)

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

        with fake_process_groups(process):
            status = registry.register("run-race", process, process.pid)

        self.assertEqual(status, "confirmed_stopped")
        self.assertEqual(process.terminate_calls, 1)

    def test_term_survivor_that_exits_after_kill_is_confirmed(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["timeout", "exit"])
        self.assertTrue(registry.reserve("run-kill"))
        self.assertEqual(registry.register("run-kill", process, process.pid), "registered")

        with fake_process_groups(process):
            result = registry.cancel("run-kill")

        self.assertEqual(result["status"], "confirmed_stopped")
        self.assertTrue(result["confirmed"])
        self.assertEqual(process.terminate_calls, 1)
        self.assertEqual(process.kill_calls, 1)

    def test_process_surviving_both_waits_remains_registered(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["timeout", "timeout"])
        self.assertTrue(registry.reserve("run-survivor"))
        self.assertEqual(
            registry.register("run-survivor", process, process.pid),
            "registered",
        )

        with fake_process_groups(process):
            result = registry.cancel("run-survivor")

        self.assertEqual(result["status"], "termination_failed")
        self.assertFalse(result["confirmed"])
        self.assertTrue(result["retryable"])
        self.assertFalse(registry.reserve("run-survivor"))

    def test_retry_after_termination_failure(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["timeout", "timeout", "exit"])
        self.assertTrue(registry.reserve("run-retry"))
        self.assertEqual(registry.register("run-retry", process, process.pid), "registered")
        with fake_process_groups(process):
            self.assertEqual(registry.cancel("run-retry")["status"], "termination_failed")
            retried = registry.cancel("run-retry")

        self.assertEqual(retried["status"], "confirmed_stopped")
        self.assertTrue(retried["confirmed"])
        self.assertEqual(process.terminate_calls, 2)

    def test_cancellations_for_different_runs_do_not_serialize_waits(self):
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.5,
            kill_grace_seconds=0.01,
        )
        first = _SlowScriptedProcess(["exit"], delay=0.15)
        second = _SlowScriptedProcess(["exit"], delay=0.15)
        self.assertTrue(registry.reserve("run-concurrent-1"))
        self.assertTrue(registry.reserve("run-concurrent-2"))
        self.assertEqual(
            registry.register("run-concurrent-1", first, first.pid),
            "registered",
        )
        self.assertEqual(
            registry.register("run-concurrent-2", second, second.pid),
            "registered",
        )
        barrier = threading.Barrier(3)
        results = []

        def cancel(run_id):
            barrier.wait()
            results.append(registry.cancel(run_id))

        with fake_process_groups(first, second):
            threads = [
                threading.Thread(target=cancel, args=("run-concurrent-1",)),
                threading.Thread(target=cancel, args=("run-concurrent-2",)),
            ]
            for thread in threads:
                thread.start()
            barrier.wait()
            started = time.monotonic()
            for thread in threads:
                thread.join(timeout=1)
            elapsed = time.monotonic() - started

        self.assertFalse(any(thread.is_alive() for thread in threads))
        self.assertLess(elapsed, 0.25, "independent TERM waits must run concurrently")
        self.assertEqual(
            {result["status"] for result in results},
            {"confirmed_stopped"},
        )

    def test_concurrent_same_run_cancellations_coalesce_termination(self):
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.5,
            kill_grace_seconds=0.01,
        )
        process = _SlowScriptedProcess(["exit"], delay=0.1)
        self.assertTrue(registry.reserve("run-coalesced"))
        self.assertEqual(
            registry.register("run-coalesced", process, process.pid),
            "registered",
        )
        barrier = threading.Barrier(3)
        results = []

        def cancel():
            barrier.wait()
            results.append(registry.cancel("run-coalesced"))

        with fake_process_groups(process) as signal_group:
            threads = [threading.Thread(target=cancel) for _ in range(2)]
            for thread in threads:
                thread.start()
            barrier.wait()
            for thread in threads:
                thread.join(timeout=1)

        self.assertFalse(any(thread.is_alive() for thread in threads))
        self.assertEqual(signal_group.call_count, 1)
        self.assertEqual(
            [result["status"] for result in results],
            ["confirmed_stopped", "confirmed_stopped"],
        )

    def test_hermes_chat_launches_in_its_own_process_group(self):
        registry = self.make_registry()
        process = _ScriptedProcess([])
        process.returncode = 0
        process.group_alive = False
        process.communicate = mock.Mock(return_value=("done", ""))

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process) as popen,
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
        ):
            result = hermes_chat("hello", run_id="run-session")

        self.assertTrue(result["ok"])
        self.assertNotIn("termination", result)
        self.assertTrue(popen.call_args.kwargs.get("start_new_session"))

    def test_nonzero_exit_reports_confirmed_cleanup_and_preserves_stderr(self):
        registry = self.make_registry()
        process = _ScriptedProcess([])
        process.returncode = 1
        process.group_alive = False
        execution_error = "Hermes rejected the request configuration."
        process.communicate = mock.Mock(return_value=("", execution_error))

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", run_id="run-nonzero")
            cancelled = registry.cancel("run-nonzero")

        self.assertFalse(result["ok"])
        self.assertEqual(result["code"], 1)
        self.assertEqual(result.get("error"), "hermes_failed")
        self.assertEqual(result["stderr"], execution_error)
        termination = result.get("termination") or {}
        self.assertEqual(termination.get("run_id"), "run-nonzero")
        self.assertEqual(termination.get("status"), "already_exited")
        self.assertTrue(termination.get("confirmed"))
        self.assertFalse(termination.get("retryable"))
        self.assertEqual(termination.get("message"), execution_error)
        self.assertEqual(cancelled.get("status"), "already_exited")
        self.assertTrue(cancelled.get("confirmed"))

    def test_cancel_before_registration_late_exit_is_consistent_in_rest_and_sse(self):
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0,
            kill_grace_seconds=0,
        )
        process = _DiesAfterFinalFailedPollProcess()
        run_id = "run-cancel-late-exit"
        self.assertEqual(registry.cancel(run_id)["status"], "pending")

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", run_id=run_id)

        self.assertEqual(process.terminate_calls, 1)
        self.assertEqual(process.kill_calls, 1)
        self.assert_rest_and_sse_failure_match(
            result,
            run_id=run_id,
            expected_code="cancelled",
            expected_process_code=130,
            expected_message="Hermes was cancelled before execution began.",
        )

    def test_timeout_late_exit_is_consistent_in_rest_and_sse(self):
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0,
            kill_grace_seconds=0,
        )
        process = _TimeoutThenDiesAfterFinalFailedPollProcess()
        run_id = "run-timeout-late-exit"

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", timeout=1, run_id=run_id)

        self.assertEqual(process.terminate_calls, 1)
        self.assertEqual(process.kill_calls, 1)
        self.assert_rest_and_sse_failure_match(
            result,
            run_id=run_id,
            expected_code="timeout",
            expected_process_code=124,
            expected_message="Hermes execution timed out.",
        )

    def test_term_confirmed_timeout_is_canonical_in_rest_and_sse(self):
        registry = self.make_registry()
        process = _TimeoutCommunicateProcess(["exit"])
        run_id = "run-timeout-term-confirmed"

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", timeout=1, run_id=run_id)

        self.assertEqual(process.communicate_calls, 2)
        self.assertNotIn("partial", result["text"])
        self.assert_rest_and_sse_failure_match(
            result,
            run_id=run_id,
            expected_code="timeout",
            expected_process_code=124,
            expected_message="Hermes execution timed out.",
            expected_termination_status="confirmed_stopped",
        )

    def test_byte_timeout_capture_normalizes_complete_follow_up_without_duplication(self):
        follow_ups = [
            (b"complete output", b"complete stderr"),
            ("complete output", "complete stderr"),
        ]

        for index, follow_up in enumerate(follow_ups):
            with self.subTest(follow_up_type=type(follow_up[0]).__name__):
                registry = self.make_registry()
                process = _ByteTimeoutCommunicateProcess(follow_up)
                run_id = f"run-byte-timeout-{index}"

                with (
                    mock.patch(
                        "super_engines.hermes_bin",
                        return_value="/tmp/hermes",
                    ),
                    mock.patch(
                        "super_engines.subprocess.Popen",
                        return_value=process,
                    ),
                    mock.patch.object(
                        super_engines,
                        "_HERMES_RUN_REGISTRY",
                        registry,
                    ),
                    fake_process_groups(process),
                ):
                    try:
                        result = hermes_chat("hello", timeout=1, run_id=run_id)
                    except TypeError as exc:
                        self.fail(f"byte-valued timeout capture raised TypeError: {exc}")

                self.assertEqual(process.communicate_calls, 2)
                self.assertEqual(result["text"], "complete output")
                self.assertEqual(result["stderr"], "complete stderr")
                self.assertNotIn("partial", result["text"])
                self.assertEqual(result["code"], 124)
                self.assertEqual(result["error"], "timeout")
                self.assertEqual(
                    result["message"],
                    "Hermes execution timed out.",
                )
                termination = result["termination"]
                self.assertEqual(termination["status"], "confirmed_stopped")
                self.assertTrue(termination["confirmed"])
                self.assertEqual(
                    termination["message"],
                    "Hermes execution timed out.",
                )

    def test_missing_hermes_returns_confirmed_prelaunch_termination(self):
        registry = self.make_registry()

        with (
            mock.patch("super_engines.hermes_bin", return_value=None),
            mock.patch("super_engines.subprocess.Popen") as popen,
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
        ):
            result = hermes_chat("hello", run_id="run-hermes-missing")
            cancelled = registry.cancel("run-hermes-missing")

        self.assertEqual(result.get("error"), "hermes_not_installed")
        self.assertIn("not installed", result.get("stderr", "").lower())
        termination = result.get("termination") or {}
        self.assertEqual(termination.get("run_id"), "run-hermes-missing")
        self.assertEqual(termination.get("status"), "already_exited")
        self.assertTrue(termination.get("confirmed"))
        self.assertFalse(termination.get("retryable"))
        self.assertEqual(cancelled.get("status"), "already_exited")
        self.assertTrue(cancelled.get("confirmed"))
        popen.assert_not_called()

    def test_popen_failure_returns_confirmed_prelaunch_termination(self):
        failures = [
            FileNotFoundError("Hermes executable disappeared"),
            OSError("Hermes launch permission denied"),
        ]

        for index, failure in enumerate(failures):
            with self.subTest(failure=type(failure).__name__):
                registry = self.make_registry()
                run_id = f"run-popen-failure-{index}"
                with (
                    mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
                    mock.patch("super_engines.subprocess.Popen", side_effect=failure),
                    mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
                ):
                    result = hermes_chat("hello", run_id=run_id)
                    cancelled = registry.cancel(run_id)

                self.assertEqual(result.get("error"), "hermes_launch_failed")
                self.assertIn(str(failure), result.get("stderr", ""))
                termination = result.get("termination") or {}
                self.assertEqual(termination.get("run_id"), run_id)
                self.assertEqual(termination.get("status"), "already_exited")
                self.assertTrue(termination.get("confirmed"))
                self.assertFalse(termination.get("retryable"))
                self.assertIn(str(failure), termination.get("message", ""))
                self.assertEqual(cancelled.get("status"), "already_exited")
                self.assertTrue(cancelled.get("confirmed"))

    def test_timeout_survivor_is_machine_readable_and_retryable(self):
        registry = self.make_registry()
        process = _TimeoutCommunicateProcess(["timeout", "timeout", "exit"])

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", timeout=1, run_id="run-timeout")
            retried = registry.cancel("run-timeout")

        self.assertEqual(result.get("error"), "termination_failed")
        termination = result.get("termination") or {}
        self.assertEqual(termination.get("status"), "termination_failed")
        self.assertFalse(termination.get("confirmed"))
        self.assertTrue(termination.get("retryable"))
        self.assertEqual(retried["status"], "confirmed_stopped")

    def test_communicate_oserror_routes_survivor_through_registry(self):
        registry = self.make_registry()
        process = _CommunicateOSErrorProcess(["timeout", "timeout", "exit"])

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", run_id="run-pipe-error")
            retried = registry.cancel("run-pipe-error")

        self.assertEqual(result.get("error"), "termination_failed")
        termination = result.get("termination") or {}
        self.assertEqual(termination.get("status"), "termination_failed")
        self.assertFalse(termination.get("confirmed"))
        self.assertTrue(termination.get("retryable"))
        self.assertEqual(retried["status"], "confirmed_stopped")

    def test_parent_exit_with_live_descendant_retains_registry_ownership(self):
        registry = self.make_registry()
        process = _ParentExitedWithLiveGroupProcess([])

        with (
            mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
            mock.patch("super_engines.subprocess.Popen", return_value=process),
            mock.patch.object(super_engines, "_HERMES_RUN_REGISTRY", registry),
            fake_process_groups(process),
        ):
            result = hermes_chat("hello", run_id="run-live-descendant")
            self.assertFalse(registry.reserve("run-live-descendant"))
            process.group_alive = False
            retried = registry.cancel("run-live-descendant")

        self.assertEqual(result.get("error"), "termination_failed")
        termination = result.get("termination") or {}
        self.assertEqual(termination.get("status"), "termination_failed")
        self.assertFalse(termination.get("confirmed"))
        self.assertEqual(retried["status"], "already_exited")

    @unittest.skipUnless(os.name == "posix", "Hermes sidecar is POSIX-only")
    def test_cancellation_removes_real_descendant_process_group(self):
        child_code = (
            "import signal,time; "
            "signal.signal(signal.SIGTERM, signal.SIG_IGN); "
            "time.sleep(30)"
        )
        parent_code = (
            "import signal,subprocess,sys,time; "
            f"child=subprocess.Popen([sys.executable,'-c',{child_code!r}]); "
            "print(child.pid, flush=True); "
            "signal.signal(signal.SIGTERM, signal.SIG_IGN); "
            "time.sleep(30)"
        )
        process = subprocess.Popen(
            [sys.executable, "-c", parent_code],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            start_new_session=True,
        )
        self.assertIsNotNone(process.stdout)
        child_pid = int(process.stdout.readline().strip())
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.1,
            kill_grace_seconds=0.5,
        )

        try:
            self.assertTrue(registry.reserve("run-tree"))
            self.assertEqual(
                registry.register("run-tree", process, process.pid),
                "registered",
            )

            result = registry.cancel("run-tree")

            self.assertEqual(result["status"], "confirmed_stopped")
            self.assertFalse(process_group_exists(process.pid))
            with self.assertRaises(ProcessLookupError):
                os.kill(child_pid, 0)
        finally:
            if process_group_exists(process.pid):
                os.killpg(process.pid, signal.SIGKILL)
            try:
                process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=1)
            if process.stdout:
                process.stdout.close()
            if process.stderr:
                process.stderr.close()

    def test_pending_tombstones_expire_deterministically(self):
        parameters = inspect.signature(super_engines.HermesRunRegistry).parameters
        self.assertIn("tombstone_ttl_seconds", parameters)
        self.assertIn("max_tombstones", parameters)
        self.assertIn("clock", parameters)
        now = [100.0]
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.001,
            kill_grace_seconds=0.001,
            tombstone_ttl_seconds=5,
            max_tombstones=10,
            clock=lambda: now[0],
        )
        self.assertEqual(registry.cancel("run-expired")["status"], "pending")

        now[0] = 106.0
        registry.cancel("run-new")
        process = _ScriptedProcess([])
        self.assertTrue(registry.reserve("run-expired"))
        self.assertEqual(
            registry.register("run-expired", process, process.pid),
            "registered",
        )

    def test_pending_tombstones_are_bounded_by_count(self):
        parameters = inspect.signature(super_engines.HermesRunRegistry).parameters
        self.assertIn("max_tombstones", parameters)
        registry = super_engines.HermesRunRegistry(
            max_tombstones=2,
            clock=lambda: 100.0,
        )
        registry.cancel("run-oldest")
        registry.cancel("run-middle")
        registry.cancel("run-newest")
        process = _ScriptedProcess([])

        self.assertTrue(registry.reserve("run-oldest"))
        self.assertEqual(
            registry.register("run-oldest", process, process.pid),
            "registered",
        )

    def test_tombstone_expiry_never_removes_live_or_failed_processes(self):
        parameters = inspect.signature(super_engines.HermesRunRegistry).parameters
        self.assertIn("tombstone_ttl_seconds", parameters)
        now = [100.0]
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.001,
            kill_grace_seconds=0.001,
            tombstone_ttl_seconds=1,
            max_tombstones=1,
            clock=lambda: now[0],
        )
        live = _ScriptedProcess([])
        survivor = _ScriptedProcess(["timeout", "timeout"])
        self.assertTrue(registry.reserve("run-live"))
        self.assertEqual(registry.register("run-live", live, live.pid), "registered")
        self.assertTrue(registry.reserve("run-failed"))
        self.assertEqual(
            registry.register("run-failed", survivor, survivor.pid),
            "registered",
        )
        with fake_process_groups(survivor):
            self.assertEqual(
                registry.cancel("run-failed")["status"],
                "termination_failed",
            )

        now[0] = 200.0
        registry.cancel("run-prune-trigger")

        self.assertFalse(registry.reserve("run-live"))
        self.assertFalse(registry.reserve("run-failed"))

    def test_confirmed_terminal_tombstone_expires_deterministically(self):
        now = [100.0]
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.001,
            kill_grace_seconds=0.001,
            tombstone_ttl_seconds=5,
            max_tombstones=10,
            clock=lambda: now[0],
        )
        process = _ScriptedProcess(["exit"])
        self.assertTrue(registry.reserve("run-terminal"))
        self.assertEqual(
            registry.register("run-terminal", process, process.pid),
            "registered",
        )
        with fake_process_groups(process):
            self.assertEqual(
                registry.cancel("run-terminal")["status"],
                "confirmed_stopped",
            )
        self.assertIn("run-terminal", registry._slots)

        now[0] = 106.0
        registry.cancel("run-prune-trigger")

        self.assertNotIn("run-terminal", registry._slots)

    def test_pruning_never_removes_in_progress_termination(self):
        now = [100.0]
        registry = super_engines.HermesRunRegistry(
            term_grace_seconds=0.2,
            kill_grace_seconds=0.01,
            tombstone_ttl_seconds=1,
            max_tombstones=0,
            clock=lambda: now[0],
        )
        process = _SlowScriptedProcess(["exit"], delay=0.1)
        self.assertTrue(registry.reserve("run-in-progress"))
        self.assertEqual(
            registry.register("run-in-progress", process, process.pid),
            "registered",
        )

        with fake_process_groups(process):
            thread = threading.Thread(
                target=lambda: registry.cancel("run-in-progress")
            )
            thread.start()
            deadline = time.monotonic() + 0.5
            while process.terminate_calls == 0 and time.monotonic() < deadline:
                time.sleep(0.001)
            now[0] = 200.0
            registry.cancel("run-prune-trigger")
            self.assertIn("run-in-progress", registry._slots)
            thread.join(timeout=1)

        self.assertFalse(thread.is_alive())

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

    def test_hermes_chat_rejects_missing_or_blank_run_id_before_process_launch(self):
        for run_id in (None, "", "   "):
            with self.subTest(run_id=run_id):
                with (
                    mock.patch("super_engines.hermes_bin", return_value="/tmp/hermes"),
                    mock.patch("super_engines.subprocess.Popen") as popen,
                ):
                    process = popen.return_value
                    process.communicate.return_value = ("unsafe", "")
                    process.returncode = 0
                    process.poll.return_value = 0

                    result = hermes_chat("hello", run_id=run_id)

                    self.assertEqual(result.get("error"), "invalid_run_id")
                    popen.assert_not_called()

    def test_registry_register_rejects_unreserved_run_id(self):
        registry = self.make_registry()
        process = _ScriptedProcess(["exit"])

        status = registry.register("run-unreserved", process, process.pid)

        self.assertEqual(status, "unreserved_run_id")

    def test_super_hermes_chat_route_rejects_missing_run_id_before_launch(self):
        raw = json.dumps({"prompt": "hello"}).encode()
        handler = Handler.__new__(Handler)
        handler.path = "/v1/super/hermes/chat"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()

        with (
            mock.patch.object(Handler, "_require_auth", return_value=True),
            mock.patch.object(Handler, "send_response") as send_response,
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch(
                "server.hermes_chat",
                return_value={"ok": True, "text": "unsafe"},
            ) as chat,
            mock.patch("super_engines.subprocess.Popen") as popen,
        ):
            handler.do_POST()

        send_response.assert_called_once_with(400)
        result = json.loads(handler.wfile.getvalue())
        self.assertEqual(result["error"], "invalid_run_id")
        chat.assert_not_called()
        popen.assert_not_called()

    def test_super_hermes_chat_route_validates_run_id_when_engine_is_unavailable(self):
        raw = json.dumps({"prompt": "hello", "run_id": "   "}).encode()
        handler = Handler.__new__(Handler)
        handler.path = "/v1/super/hermes/chat"
        handler.headers = {"Content-Length": str(len(raw))}
        handler.rfile = io.BytesIO(raw)
        handler.wfile = io.BytesIO()

        with (
            mock.patch.object(Handler, "_require_auth", return_value=True),
            mock.patch.object(Handler, "send_response") as send_response,
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch("server.hermes_chat", None),
            mock.patch("super_engines.subprocess.Popen") as popen,
        ):
            handler.do_POST()

        send_response.assert_called_once_with(400)
        self.assertEqual(
            json.loads(handler.wfile.getvalue())["error"],
            "invalid_run_id",
        )
        popen.assert_not_called()

    def test_message_route_rejects_blank_run_id_before_launch(self):
        raw = json.dumps(
            {
                "identity_id": "hermes",
                "engine": "hermes",
                "run_id": "   ",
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
            mock.patch.object(Handler, "send_response") as send_response,
            mock.patch.object(Handler, "send_header"),
            mock.patch.object(Handler, "end_headers"),
            mock.patch(
                "server.hermes_chat",
                return_value={"ok": True, "text": "unsafe"},
            ) as chat,
            mock.patch("super_engines.subprocess.Popen") as popen,
        ):
            handler.do_POST()

        send_response.assert_called_once_with(400)
        result = json.loads(handler.wfile.getvalue())
        self.assertEqual(result["error"], "invalid_run_id")
        chat.assert_not_called()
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

    def test_message_route_preserves_machine_readable_termination_failure(self):
        raw = json.dumps(
            {
                "identity_id": "hermes",
                "engine": "hermes",
                "run_id": "chat-timeout-1",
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
                return_value={
                    "ok": False,
                    "error": "termination_failed",
                    "stderr": "Hermes survived cleanup.",
                    "termination": {
                        "run_id": "chat-timeout-1",
                        "status": "termination_failed",
                        "confirmed": False,
                        "retryable": True,
                        "message": "Retry stopping Hermes.",
                    },
                },
            ),
        ):
            handler.do_POST()

        frames = handler.wfile.getvalue().decode()
        self.assertIn('"code": "termination_failed"', frames)
        self.assertIn('"retryable": true', frames)


if __name__ == "__main__":
    unittest.main()
