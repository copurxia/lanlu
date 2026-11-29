"""summary / gate-result CLI 契约测试（issue #23）。"""

from __future__ import annotations

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from tools.xtask.cli import main
from tools.xtask.report import build_summary


class BuildSummaryTests(unittest.TestCase):
    def test_passed(self) -> None:
        summary = build_summary("server-test", "passed", total=12, passed=12)
        self.assertEqual("passed", summary["status"])
        self.assertEqual("passed", summary["targets"][0]["status"])
        self.assertEqual(0, summary["targets"][0]["exit_code"])

    def test_failed_carries_message(self) -> None:
        summary = build_summary("build", "failed", message="marker missing")
        self.assertEqual("failed", summary["status"])
        self.assertEqual("marker missing", summary["targets"][0]["failures"][0]["message"])

    def test_skipped_is_not_failed(self) -> None:
        summary = build_summary("wayland-test", "skipped")
        self.assertEqual("skipped", summary["status"])
        self.assertEqual("skipped", summary["targets"][0]["status"])


class CliTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name).resolve()

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def _write(self, name: str, payload: dict) -> Path:
        path = self.root / name
        path.write_text(json.dumps(payload), encoding="utf-8")
        return path

    def test_summary_command_writes_schema(self) -> None:
        out = self.root / "summary.json"
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = main(
                [
                    "--root",
                    str(self.root),
                    "summary",
                    "--target",
                    "guards",
                    "--status",
                    "passed",
                    "--out",
                    str(out),
                ]
            )
        self.assertEqual(0, code)
        payload = json.loads(out.read_text(encoding="utf-8"))
        self.assertEqual("guards", payload["targets"][0]["id"])
        self.assertEqual("passed", payload["status"])

    def test_gate_rejects_job_failure_from_needs(self) -> None:
        summary = self._write(
            "summary.json",
            build_summary("guards", "passed"),
        )
        needs = self._write("needs.json", {"build": {"result": "failure"}})
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = main(
                [
                    "--root",
                    str(self.root),
                    "gate-result",
                    "--summary",
                    str(summary),
                    "--needs",
                    str(needs),
                    "--json",
                ]
            )
        self.assertEqual(1, code)
        payload = json.loads(stdout.getvalue())
        self.assertEqual(["build:failure"], payload["gate"]["failed_jobs"])

    def test_gate_rejects_plan_required_job_skipped(self) -> None:
        summary = self._write(
            "summary.json",
            build_summary("guards", "passed"),
        )
        needs = self._write(
            "needs.json",
            {"plan": "success", "guards": "success", "server-test": "skipped"},
        )
        plan = self._write("plan.json", {"mode": "affected", "ci": {"server": True}})
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = main(
                [
                    "--root",
                    str(self.root),
                    "gate-result",
                    "--summary",
                    str(summary),
                    "--needs",
                    str(needs),
                    "--plan",
                    str(plan),
                    "--require-job",
                    "plan",
                    "--require-job",
                    "guards",
                    "--json",
                ]
            )
        self.assertEqual(1, code)
        payload = json.loads(stdout.getvalue())
        self.assertIn("server-test", payload["gate"]["required_jobs_not_passed"])

    def test_gate_rejects_rich_needs_without_ran_output(self) -> None:
        summary = self._write("summary.json", build_summary("guards", "passed"))
        needs = self._write(
            "needs.json",
            {
                "plan": "success",
                "guards": {"result": "success", "outputs": {"ran": "true"}},
                "server-test": {"result": "success", "outputs": {}},
            },
        )
        plan = self._write("plan.json", {"mode": "affected", "ci": {"server": True}})
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = main(
                [
                    "--root",
                    str(self.root),
                    "gate-result",
                    "--summary",
                    str(summary),
                    "--needs",
                    str(needs),
                    "--plan",
                    str(plan),
                    "--require-job",
                    "plan",
                    "--json",
                ]
            )
        self.assertEqual(1, code)
        payload = json.loads(stdout.getvalue())
        self.assertIn("server-test", payload["gate"]["required_jobs_not_passed"])

    def test_gate_allows_empty_summaries_when_allowed(self) -> None:
        needs = self._write(
            "needs.json", {"plan": "success", "guards": "success"}
        )
        empty = self.root / "summaries"
        empty.mkdir()
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = main(
                [
                    "--root",
                    str(self.root),
                    "gate-result",
                    "--summary",
                    str(empty),
                    "--allow-empty-summaries",
                    "--needs",
                    str(needs),
                    "--require-job",
                    "plan",
                    "--require-job",
                    "guards",
                    "--json",
                ]
            )
        self.assertEqual(0, code)

    def test_plan_requires_needs_for_gate(self) -> None:
        summary = self._write("summary.json", build_summary("guards", "passed"))
        plan = self._write("plan.json", {"ci": {"server": True}})
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            code = main(
                [
                    "--root",
                    str(self.root),
                    "gate-result",
                    "--summary",
                    str(summary),
                    "--plan",
                    str(plan),
                ]
            )
        self.assertEqual(2, code)
        self.assertIn("--plan requires --needs", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
