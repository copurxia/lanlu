"""affected 闭包接入 CI（issue #23）的静态契约测试。

不执行 Gitea Actions；断言 ``.gitea/workflows/build.yaml`` 的结构：
触发模型、plan job、各 job 的 affected 门控、summary 产出、ci-required 聚合。

运行：python3 -m unittest tests.test_ci_plan -v
"""

from __future__ import annotations

import os
import pathlib
import re
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
BUILD = ROOT / ".gitea" / "workflows" / "build.yaml"

# job -> (plan 输出分组, summary 目标 id)
GATED_JOBS = {
    "orm-test": ("orm", "orm-test"),
    "server-test": ("server", "server-test"),
    "build": ("build", "build"),
    "mcp": ("mcp", "mcp"),
    "client-next-test": ("desktop", "client-next-test"),
    "wayland-test": ("wayland", "wayland-test"),
}

SUMMARY_JOBS = {
    "orm-test": "orm-test",
    "server-test": "server-test",
    "build": "build",
    "mcp": "mcp",
    "client-next-test": "client-next-test",
    "wayland-test": "wayland-test",
    "guards": "guards",
}

ZERO_SHA = "0" * 40


def job_block(text: str, name: str) -> str:
    """提取 2 空格缩进的 job 块（到下一个 job 键为止）。"""
    match = re.search(rf"^  {re.escape(name)}:\s*$", text, re.MULTILINE)
    if not match:
        raise AssertionError(f"workflow 缺少 job: {name}")
    rest = text[match.end() :]
    following = re.search(r"^  [A-Za-z0-9_-]+:\s*$", rest, re.MULTILINE)
    return rest[: following.start()] if following else rest


class BuildWorkflowPlanTests(unittest.TestCase):
    def setUp(self) -> None:
        self.assertTrue(BUILD.is_file(), f"缺少 {BUILD}")
        self.text = BUILD.read_text(encoding="utf-8")

    def test_triggers_cover_main_nightly_and_pull_requests(self) -> None:
        head = self.text.split("\non:", 1)[-1].split("\njobs:", 1)[0]
        on_block = "on:" + head
        self.assertIn("pull_request:", on_block, "PR 必须触发 build 门禁")
        self.assertIn("branches: [main, nightly]", on_block, "分支 push 只保留集成分支")
        # 不能 paths-ignore 整个 workflow：required check 会一直 pending。
        self.assertNotIn("paths-ignore", on_block)
        self.assertIn("pull_request:", self.text.split("jobs:", 1)[0])

    def test_plan_job_uses_xtask_and_publishes_artifacts(self) -> None:
        block = job_block(self.text, "plan")
        self.assertIn("python3 -m tools.xtask plan --github-matrix", block)
        self.assertIn("--write-plan target/ci", block)
        self.assertIn('--github-output "$outfile"', block)
        self.assertIn("--full", block, "plan 失败/空计划必须能全量兜底")
        self.assertIn("--fallback-reason", block)
        self.assertIn("base_unavailable", block)
        self.assertIn("planner_error", block)
        self.assertIn(ZERO_SHA, block, "push 事件的全零 before 必须识别")
        self.assertIn("upload-artifact.sh ci-plan", block)
        for key in ("orm", "server", "build", "desktop", "mcp", "wayland", "guards"):
            self.assertIn(key, block, f"plan outputs 缺少 {key}")
        self.assertIn("outputs:", block)

    def test_gated_jobs_require_plan_outputs(self) -> None:
        for job, (group, _) in GATED_JOBS.items():
            with self.subTest(job=job):
                block = job_block(self.text, job)
                self.assertIn("needs: plan", block, f"{job} 必须依赖 plan")
                self.assertIn(
                    f"needs.plan.outputs.{group} == 'true'",
                    block,
                    f"{job} 未按 plan.{group} 门控",
                )

    def test_guards_runs_always_after_plan(self) -> None:
        block = job_block(self.text, "guards")
        self.assertIn("needs: plan", block)
        self.assertIn("if: always()", block, "L0 guards 必须始终运行")

    def test_package_is_excluded_from_pull_requests(self) -> None:
        block = job_block(self.text, "package")
        self.assertIn("needs: build", block)
        self.assertIn("github.event_name != 'pull_request'", block)

    def test_each_test_job_writes_summary(self) -> None:
        for job, target in SUMMARY_JOBS.items():
            with self.subTest(job=job):
                block = job_block(self.text, job)
                self.assertIn("scripts/ci-summary.sh", block)
                self.assertIn(f"ci-summary.sh {target} ", block)
                self.assertIn("if: always()", block, "summary 步骤必须 always 执行")
                self.assertIn(f".ci-{job}-ok", block, "成功标记缺失会让 summary 误判 failed")
                # Gitea 把 skipped job 报成 success；ran output 用于 gate 区分真跑过。
                self.assertIn("ran: ${{ steps.mark.outputs.ran }}", block)
                self.assertIn("id: mark", block)
                self.assertIn('echo "ran=true"', block)

    def test_wayland_job_runs_cargo_tests(self) -> None:
        block = job_block(self.text, "wayland-test")
        self.assertIn("setup-musl-toolchain.sh", block)
        self.assertIn("libwayland-dev", block, "system 后端需要 wayland 链接库")
        self.assertIn("bash packages/lwp/native/build.sh", block, "build.rs 需要 liblwp_native.so")
        self.assertIn("weston --backend=headless-backend.so", block, "mock_compositor 需要 socket")
        self.assertIn("WAYLAND_DISPLAY=lanlu-test", block)
        self.assertIn("cd packages/lplatform-wayland", block)
        self.assertIn("cargo test", block)

    def test_ci_required_aggregates_needs_summaries_and_plan(self) -> None:
        block = job_block(self.text, "ci-required")
        # 2026-12-07 起 runner 有效并发=1：旧版"自己轮询 commit status"的聚合
        # job 会在 plan 后抢占唯一槽位空等 35 分钟，其余 job 全部 timed_out
        # （run 1845 等）。改回 needs + always()：capacity=1 时天然排在全部
        # job 之后，不再占槽；needs.<job>.result 的 skipped 是显式的。
        self.assertIn("if: always()", block)
        for job in (
            "plan",
            "orm-test",
            "server-test",
            "build",
            "package",
            "mcp",
            "client-next-test",
            "wayland-test",
            "guards",
        ):
            self.assertIn(f"      - {job}", block, f"ci-required 需等待 {job}")
        self.assertIn("${{ needs.plan.result }}", block)
        self.assertIn("${{ needs.build.result }}", block)
        self.assertIn("${{ needs.guards.result }}", block)
        self.assertIn("target/ci/needs.json", block)
        self.assertIn("--write-plan target/ci", block, "ci-required 自己重算 plan")
        self.assertIn("--fallback-reason", block)
        self.assertIn("download-artifact.sh", block)
        self.assertIn("summary-$job", block)
        self.assertIn("gate-result", block)
        self.assertIn("--needs target/ci/needs.json", block)
        self.assertIn("--plan target/ci/plan.json", block)
        self.assertIn("--require-job plan", block)
        self.assertIn("--require-job guards", block)
        self.assertIn("--allow-empty-summaries", block)
        self.assertIn("upload-artifact.sh ci-gate", block)

    def test_no_job_runs_business_tests_without_plan(self) -> None:
        # package 只依赖 build；其余业务 job 必须直接 needs plan。
        for job in ("orm-test", "server-test", "build", "mcp", "client-next-test", "wayland-test"):
            with self.subTest(job=job):
                block = job_block(self.text, job)
                self.assertNotIn("needs: build", block)


class SummaryContractTests(unittest.TestCase):
    def test_summary_script_delegates_to_xtask(self) -> None:
        script = ROOT / "scripts" / "ci-summary.sh"
        self.assertTrue(script.is_file())
        text = script.read_text(encoding="utf-8")
        self.assertIn("python3 -m tools.xtask summary", text)
        self.assertIn("--target", text)
        self.assertIn("upload-artifact.sh", text)
        self.assertIn("summary-$target", text)

    def test_upload_script_packs_multiple_files_in_same_directory(self) -> None:
        # 回归 run 1675 plan/ci-required：tar 的 -C 是累积语义，
        # `-C target/ci a -C target/ci b` 的第二个 -C 会相对第一个解析而失败。
        with tempfile.TemporaryDirectory() as tmp:
            work = pathlib.Path(tmp) / "repo"
            (work / "target" / "ci").mkdir(parents=True)
            (work / "target" / "ci" / "plan.json").write_text("{}", encoding="utf-8")
            (work / "target" / "ci" / "matrix.json").write_text("{}", encoding="utf-8")
            env = dict(os.environ)
            env.update(
                {
                    "CLONE_TOKEN": "dummy",
                    "ARTIFACT_TOKEN": "dummy",
                    "GITHUB_REPOSITORY": "copur/lanlu",
                    "GITHUB_SHA": "0123456789abcdef",
                    "GITHUB_SERVER_URL": "https://example.invalid",
                    "UPLOAD_ARTIFACT_DRY_RUN": "1",
                }
            )
            proc = subprocess.run(
                [
                    "bash",
                    str(ROOT / "scripts" / "upload-artifact.sh"),
                    "ci-plan",
                    "--soft-fail",
                    "target/ci/plan.json",
                    "target/ci/matrix.json",
                ],
                cwd=work,
                env=env,
                capture_output=True,
                text=True,
            )
            self.assertEqual(0, proc.returncode, proc.stderr)
            self.assertIn("dry-run", proc.stdout)

    def test_plan_script_writes_outputs_before_committing_to_github_output(self) -> None:
        text = BUILD.read_text(encoding="utf-8")
        block = job_block(text, "plan")
        # 失败回退时不能把半截 key=value 写进 $GITHUB_OUTPUT
        self.assertIn("outfile=", block)
        self.assertIn('cat "$outfile" >> "$GITHUB_OUTPUT"', block)


if __name__ == "__main__":
    unittest.main()
