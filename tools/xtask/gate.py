from __future__ import annotations

from typing import Any

from .report import merge_summaries


# job 结果中视为失败的状态（GitHub Actions 的 needs.<job>.result 取值）。
FAILING_JOB_RESULTS = {"failure", "cancelled", "timed_out", "startup_failure"}

# plan.ci 分组 → build.yaml 的 job 名。plan 说"该跑"但 job 被跳过的，
# 视为门禁失败（防止 if 表达式写错导致静默漏测）。
PLAN_JOB_MAP = {
    "orm": "orm-test",
    "server": "server-test",
    "build": "build",
    "desktop": "client-next-test",
    "mcp": "mcp",
    "wayland": "wayland-test",
}


def _job_result(value: Any) -> str:
    if isinstance(value, dict):
        return str(value.get("result") or value.get("status") or "unknown")
    return str(value)


def _job_ran(value: Any) -> bool | None:
    """``ran`` 是 job 成功时由 marker step 写入的 output。

    Gitea 把被 ``if`` 跳过的 job 也报成 commit status ``success``
    （description 为 "Has been skipped"），不能只靠 needs.result 判断。
    扁平 needs（单测/旧调用）返回 None，仅按 result 判断。
    """
    if isinstance(value, dict):
        outputs = value.get("outputs")
        if isinstance(outputs, dict):
            return outputs.get("ran") == "true"
        return False
    return None


def evaluate_gate(
    summaries: list[dict[str, Any]],
    required: list[str],
    *,
    needs: dict[str, Any] | None = None,
    plan: dict[str, Any] | None = None,
    require_jobs: tuple[str, ...] = (),
) -> tuple[int, dict[str, Any]]:
    merged = merge_summaries(summaries)
    by_id = {str(target.get("id")): target for target in merged["targets"]}
    missing = [target_id for target_id in required if target_id not in by_id]
    required_not_passed = [
        target_id
        for target_id in required
        if target_id in by_id
        and by_id[target_id].get("status") not in {"passed", "quarantine_only"}
    ]
    statuses = [str(target.get("status", "failed")) for target in merged["targets"]]

    failed_jobs: list[str] = []
    required_jobs_not_passed: list[str] = []
    if needs is not None:
        for name, value in sorted(needs.items()):
            result = _job_result(value)
            if result in FAILING_JOB_RESULTS:
                failed_jobs.append(f"{name}:{result}")
        for name in require_jobs:
            if _job_result(needs.get(name)) != "success":
                required_jobs_not_passed.append(name)
        if isinstance(plan, dict):
            ci = plan.get("ci", {})
            if isinstance(ci, dict):
                for group, job in PLAN_JOB_MAP.items():
                    if ci.get(group) is not True:
                        continue
                    value = needs.get(job)
                    ran = _job_ran(value)
                    if (
                        _job_result(value) != "success" or ran is False
                    ) and job not in required_jobs_not_passed:
                        required_jobs_not_passed.append(job)

    if any(status == "config_error" for status in statuses):
        code = 2
        status = "config_error"
    elif any(status == "infra_error" for status in statuses):
        code = 3
        status = "infra_error"
    elif (
        any(status == "failed" for status in statuses)
        or required_not_passed
        or missing
        or failed_jobs
        or required_jobs_not_passed
    ):
        code = 1
        status = "failed"
    elif statuses and all(status == "quarantine_only" for status in statuses):
        code = 4
        status = "quarantine_only"
    else:
        code = 0
        status = "passed"

    merged["status"] = status
    merged["gate"] = {
        "required": required,
        "missing": missing,
        "required_not_passed": required_not_passed,
        "required_jobs": list(require_jobs),
        "required_jobs_not_passed": required_jobs_not_passed,
        "failed_jobs": failed_jobs,
        "exit_code": code,
    }
    return code, merged
