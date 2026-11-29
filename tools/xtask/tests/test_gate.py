from __future__ import annotations

import unittest

from tools.xtask.gate import evaluate_gate


def summary(status: str, target_id: str = "lanlu") -> dict:
    return {
        "version": 1,
        "status": status,
        "targets": [{"id": target_id, "status": status}],
        "warnings": [],
        "errors": [],
    }


class GateTests(unittest.TestCase):
    def test_pass(self) -> None:
        code, _ = evaluate_gate([summary("passed")], ["lanlu"])
        self.assertEqual(0, code)

    def test_assertion_failure(self) -> None:
        code, _ = evaluate_gate([summary("failed")], ["lanlu"])
        self.assertEqual(1, code)

    def test_infra_failure(self) -> None:
        code, _ = evaluate_gate([summary("infra_error")], ["lanlu"])
        self.assertEqual(3, code)

    def test_required_missing(self) -> None:
        code, merged = evaluate_gate([summary("passed")], ["lcodec"])
        self.assertEqual(1, code)
        self.assertEqual(["lcodec"], merged["gate"]["missing"])

    def test_quarantine_only(self) -> None:
        code, _ = evaluate_gate([summary("quarantine_only")], ["lanlu"])
        self.assertEqual(4, code)

    def test_job_failure_makes_gate_red(self) -> None:
        code, merged = evaluate_gate(
            [summary("passed")], [], needs={"build": "failure", "guards": "success"}
        )
        self.assertEqual(1, code)
        self.assertEqual(["build:failure"], merged["gate"]["failed_jobs"])

    def test_skipped_job_is_allowed(self) -> None:
        code, _ = evaluate_gate(
            [summary("passed")], [], needs={"build": "skipped", "guards": "success"}
        )
        self.assertEqual(0, code)

    def test_plan_requirement_rejects_skipped_job(self) -> None:
        code, merged = evaluate_gate(
            [summary("passed")],
            [],
            needs={"server-test": "skipped", "guards": "success"},
            plan={"ci": {"server": True}},
        )
        self.assertEqual(1, code)
        self.assertIn("server-test", merged["gate"]["required_jobs_not_passed"])

    def test_plan_requirement_accepts_successful_job(self) -> None:
        code, _ = evaluate_gate(
            [summary("passed")],
            [],
            needs={"server-test": "success", "guards": "success"},
            plan={"ci": {"server": True}},
        )
        self.assertEqual(0, code)

    def test_required_job_missing_from_needs(self) -> None:
        code, merged = evaluate_gate(
            [summary("passed")], [], needs={"plan": "success"}, require_jobs=("guards",)
        )
        self.assertEqual(1, code)
        self.assertIn("guards", merged["gate"]["required_jobs_not_passed"])

    def test_cancelled_job_is_infrastructure_visible(self) -> None:
        code, merged = evaluate_gate(
            [summary("passed")], [], needs={"build": "cancelled"}
        )
        self.assertEqual(1, code)
        self.assertEqual(["build:cancelled"], merged["gate"]["failed_jobs"])


if __name__ == "__main__":
    unittest.main()
