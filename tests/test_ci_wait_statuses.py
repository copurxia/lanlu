"""scripts/ci_wait_statuses.py 的纯逻辑测试（issue #23）。

ci-required 不使用 needs（旧版曾因 skipped 依赖延迟约 19 分钟才调度），而是轮询 commit
status；这里覆盖 status→result 映射、context 过滤与超时兜底。
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location(
    "ci_wait_statuses", ROOT / "scripts" / "ci_wait_statuses.py"
)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class ClassifyTests(unittest.TestCase):
    def test_success(self) -> None:
        self.assertEqual("success", MODULE.classify("success", "Successful in 1m"))

    def test_skipped_is_reported_as_success(self) -> None:
        self.assertEqual("skipped", MODULE.classify("success", "Has been skipped"))
        self.assertEqual("skipped", MODULE.classify("success", "Skipped"))

    def test_failure_and_error(self) -> None:
        self.assertEqual("failure", MODULE.classify("failure", "Failing after 1m"))
        self.assertEqual("failure", MODULE.classify("error", ""))

    def test_pending(self) -> None:
        self.assertEqual("pending", MODULE.classify("pending", "Waiting to run"))


class CollectTests(unittest.TestCase):
    def test_collects_only_build_jobs_and_first_duplicate(self) -> None:
        statuses = [
            {"context": "Build / plan (pull_request)", "status": "success", "description": ""},
            {"context": "Build / guards (pull_request)", "status": "success", "description": "Has been skipped"},
            {"context": "Build Extension / build-extension (push)", "status": "success", "description": ""},
            {"context": "Client CI / quality (pull_request)", "status": "success", "description": ""},
            {"context": "Build / plan (push)", "status": "failure", "description": "later duplicate"},
        ]
        found = MODULE.collect(statuses, jobs=("plan", "guards"))
        self.assertEqual({"plan": "success", "guards": "skipped"}, found)


class WaitTests(unittest.TestCase):
    def test_wait_until_all_conclusive(self) -> None:
        snapshots = [
            [{"context": "Build / plan (pull_request)", "status": "pending", "description": ""}],
            [
                {"context": "Build / plan (pull_request)", "status": "success", "description": ""},
                {"context": "Build / guards (pull_request)", "status": "success", "description": "Has been skipped"},
            ],
        ]
        calls = {"n": 0}

        def fetch():
            index = min(calls["n"], len(snapshots) - 1)
            calls["n"] += 1
            return snapshots[index]

        with contextlib.redirect_stdout(io.StringIO()):
            found = MODULE.wait_for_statuses(
                fetch,
                timeout=60,
                interval=1,
                jobs=("plan", "guards"),
                sleep=lambda _: None,
                clock=lambda: float(calls["n"]),
            )
        self.assertEqual({"plan": "success", "guards": "skipped"}, found)

    def test_timeout_marks_missing_and_pending(self) -> None:
        with contextlib.redirect_stdout(io.StringIO()):
            found = MODULE.wait_for_statuses(
                lambda: [
                    {
                        "context": "Build / plan (pull_request)",
                        "status": "pending",
                        "description": "",
                    }
                ],
                timeout=0,
                interval=1,
                jobs=("plan", "guards"),
                sleep=lambda _: None,
                clock=lambda: 100.0,
            )
        self.assertEqual({"plan": "timed_out", "guards": "timed_out"}, found)


if __name__ == "__main__":
    unittest.main()
