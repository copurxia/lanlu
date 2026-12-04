"""每周合并窗口（nightly -> main）的静态与行为回归测试。

策略见 docs/testing-roadmap.md §5.1.2：模仿 Linux merge window，每周一
06:30（北京时间）开启 24h 窗口，窗口内以 `--no-ff` 把 nightly 合入 main。
issue #52 起，Clone fetch 与 Actions API 门禁必须带 3 次退避重试，且失败
必须可见（`::error::` + 非零退出）。本测试不依赖 rustup/cargo/cjc，可在
沙箱与 CI 直接运行。

运行：python3 -m unittest discover -s tests -v
"""

import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".gitea" / "workflows" / "merge-window.yml"
OLD_WORKFLOW = ROOT / ".gitea" / "workflows" / "nightly-sync.yml"
DOC = ROOT / "docs" / "testing-roadmap.md"

CLONE_STEP = "Clone repository"
GATE_STEP = "Enforce merge window and sync nightly into main"


def extract_workflow_step(workflow: pathlib.Path, step_name: str) -> str:
    """提取指定 step 的 ``run: |`` 块并去缩进为可执行 bash。

    与 tests/test_client_release.py 同款：测试对象就是 workflow 里真实运行
    的那段脚本，不会因复制粘贴漂移。最后一个 step 没有后续 ``- name:``，
    因此以文件末尾收尾。
    """
    text = workflow.read_text(encoding="utf-8")
    start = text.index(f"- name: {step_name}")
    next_step = text.find("\n      - name:", start)
    end = next_step if next_step != -1 else len(text)
    block = text[start:end]
    run = block.split("run: |", 1)[1]
    lines = [line[10:] if line.startswith(" " * 10) else line for line in run.splitlines()]
    return "\n".join(lines).strip() + "\n"


class MergeWindowWorkflowTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(WORKFLOW.is_file(), f"缺少 {WORKFLOW}")
        self.text = WORKFLOW.read_text(encoding="utf-8")

    def test_weekly_schedule_and_dispatch(self):
        self.assertIn("schedule:", self.text)
        self.assertIn("CRON_TZ=Asia/Shanghai 30 6 * * 1", self.text, "必须是每周一 06:30")
        self.assertNotIn("30 6 * * *", self.text, "不得保留每日同步")
        self.assertIn("workflow_dispatch:", self.text)
        self.assertIn("force:", self.text)
        self.assertIn("reason:", self.text)

    def test_window_is_monday_0630_to_tuesday_0630(self):
        self.assertIn("in_window", self.text)
        self.assertIn('[ "$dow" = "1" ]', self.text, "周一开启")
        self.assertIn('[ "$hm" -ge 630 ]', self.text)
        self.assertIn('[ "$dow" = "2" ]', self.text, "周二关闭")
        self.assertIn('[ "$hm" -lt 630 ]', self.text)

    def test_outside_window_rejected_without_emergency(self):
        self.assertIn("窗口外紧急合并", self.text)
        self.assertIn('[ "$FORCE" = "true" ]', self.text)
        self.assertIn('[ -n "$REASON" ]', self.text)
        self.assertIn("合并窗口未开启", self.text)

    def test_one_merge_per_window_via_tag(self):
        self.assertIn('WINDOW_TAG="merge-window/$WINDOW_ID"', self.text)
        self.assertIn("ls-remote --tags", self.text)
        self.assertIn("git tag -a", self.text)
        self.assertIn("已存在", self.text)

    def test_main_must_be_ancestor_of_nightly(self):
        self.assertIn('--is-ancestor "$MAIN_SHA" "$NIGHTLY_SHA"', self.text)
        self.assertIn("先同步 main→nightly", self.text)

    def test_green_gate_before_merge(self):
        self.assertIn('"status":"[a-z]*"', self.text, "必须读取 run 结论")
        self.assertIn("success", self.text)
        self.assertIn("跳过合并", self.text)
        self.assertLess(
            self.text.index("success"),
            self.text.index("git checkout -q -B main"),
            "必须先检查 nightly CI 结论，再开始合并 main",
        )

    def test_window_merge_is_always_no_ff(self):
        self.assertIn("--no-ff", self.text, "窗口边界必须产生 merge commit")
        self.assertNotIn("--ff-only", self.text, "合并窗口不使用 fast-forward")

    def test_never_force_push(self):
        self.assertNotIn("push -f", self.text)
        self.assertNotIn("push --force", self.text)
        self.assertNotIn("push --force-with-lease", self.text)

    def test_old_daily_sync_workflow_removed(self):
        self.assertFalse(OLD_WORKFLOW.exists(), "每日同步应已被每周合并窗口替代")


class MergeWindowStrategyDocTests(unittest.TestCase):
    def setUp(self):
        self.text = DOC.read_text(encoding="utf-8")

    def test_doc_documents_merge_window(self):
        self.assertIn("每周合并窗口", self.text)
        self.assertIn("merge-window.yml", self.text)
        self.assertIn("merge-window/YYYY-Www", self.text)
        self.assertIn("force=true", self.text)
        self.assertIn("全绿", self.text)

    def test_doc_notes_missing_merges_endpoint(self):
        self.assertIn("merges` 端点", self.text, "必须记录 POST /merges 在 Forgejo 上不可用")
        self.assertIn("404", self.text)


class MergeWindowRetryContractTests(unittest.TestCase):
    """issue #52：workflow 必须包含 fetch/API 重试与可见失败逻辑。"""

    def setUp(self):
        self.assertTrue(WORKFLOW.is_file(), f"缺少 {WORKFLOW}")
        self.clone_step = extract_workflow_step(WORKFLOW, CLONE_STEP)
        self.gate_step = extract_workflow_step(WORKFLOW, GATE_STEP)

    def _assert_errors_on_stdout(self, step, label):
        lines = [line for line in step.splitlines() if "::error::" in line]
        self.assertTrue(lines, f"{label} 缺少 ::error:: 失败标注")
        for line in lines:
            self.assertNotIn(
                ">&2", line, f"{label} 的 ::error:: 不得写 stderr（Forgejo 日志会丢）")

    def test_clone_fetch_retries_three_times_with_cleanup(self):
        self.assertIn("FETCH_ATTEMPTS=3", self.clone_step)
        self.assertIn('while [ "$fetch_attempt" -le "$FETCH_ATTEMPTS" ]', self.clone_step)
        self.assertIn("git_auth fetch", self.clone_step)
        self.assertIn("rm -rf .git/refs/remotes", self.clone_step)
        self.assertIn("rm -f .git/FETCH_HEAD", self.clone_step)

    def test_clone_fetch_backoff_and_known_error_forms(self):
        self.assertIn("sleep 5", self.clone_step)
        self.assertIn("sleep 15", self.clone_step)
        for needle in ("554", "packfile", "RPC failed"):
            self.assertIn(needle, self.clone_step, f"重试逻辑必须覆盖 {needle}")

    def test_clone_fetch_stderr_merged_and_failure_fatal(self):
        self.assertIn("2>&1; then", self.clone_step, "fetch stderr 必须并入 stdout")
        self._assert_errors_on_stdout(self.clone_step, "Clone fetch")
        failure = self.clone_step.split('if [ "$fetch_ok" -ne 1 ]; then', 1)[1]
        self.assertIn("exit 1", failure, "重试耗尽后必须非零退出")
        self.assertNotIn("exit 0", failure, "重试耗尽后不得静默成功")

    def test_gate_api_retries_three_times_with_backoff(self):
        self.assertIn("API_ATTEMPTS=3", self.gate_step)
        self.assertIn('while [ "$api_attempt" -le "$API_ATTEMPTS" ]', self.gate_step)
        self.assertIn("actions/runs", self.gate_step)
        self.assertIn("curl -sfS", self.gate_step)
        self.assertIn("sleep 5", self.gate_step)
        self.assertIn("sleep 15", self.gate_step)
        self.assertIn('[ -n "$api_body" ]', self.gate_step, "0 字节响应必须视为失败")

    def test_gate_api_failure_visible_without_merge(self):
        self._assert_errors_on_stdout(self.gate_step, "Actions API")
        self.assertLess(
            self.gate_step.index('if [ "$api_ok" -ne 1 ]; then'),
            self.gate_step.index("git checkout -q -B main"),
            "API 失败分支必须发生在合并之前",
        )
        failure = self.gate_step.split('if [ "$api_ok" -ne 1 ]; then', 1)[1]
        failure_block = failure.split("\nfi", 1)[0]
        self.assertIn("exit 1", failure_block, "重试耗尽后必须非零退出")
        self.assertNotIn("exit 0", failure_block, "重试耗尽后不得静默跳过")
        self.assertIn("不合并", failure_block)
        self.assertNotIn(
            "拉取 Actions run 列表失败，跳过本次合并",
            self.gate_step,
            "旧的无重试静默成功分支不得回归",
        )

    def test_gate_still_requires_all_runs_green(self):
        self.assertIn('"status":"[a-z]*"', self.gate_step)
        self.assertIn("未全绿，跳过合并", self.gate_step)
        self.assertLess(
            self.gate_step.index("API_ATTEMPTS"),
            self.gate_step.index("git checkout -q -B main"),
            "必须先拿到并解析 run 结论，再合并",
        )


class MergeWindowRetryBehaviorTests(unittest.TestCase):
    """执行 workflow 中真实的 shell 片段（issue #52）。

    fake ``sleep`` 缩短退避、fake ``curl`` 注入 API 故障；git 操作全部在
    临时仓库完成，不触碰真实远端。
    """

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="lanlu-merge-window-")
        self.addCleanup(self._tmp.cleanup)
        self.root = pathlib.Path(self._tmp.name)
        self.bindir = self.root / "bin"
        self.bindir.mkdir()
        self.sleep_log = self.root / "sleep.log"
        self._shim("sleep", '#!/bin/sh\nprintf "%s\\n" "$1" >> "$SLEEP_LOG"\n')
        self.base_env = os.environ.copy()
        self.base_env["PATH"] = str(self.bindir) + os.pathsep + self.base_env.get("PATH", "")
        self.base_env["HOME"] = str(self.root / "home")
        (self.root / "home").mkdir()
        self.base_env["SLEEP_LOG"] = str(self.sleep_log)
        for key in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
            self.base_env.pop(key, None)

    def _shim(self, name, body):
        path = self.bindir / name
        path.write_text(body, encoding="utf-8")
        path.chmod(0o755)

    def _git(self, cwd, *args):
        return subprocess.run(
            ["git", *args], cwd=str(cwd), env=self.base_env,
            check=True, capture_output=True, text=True)

    def _run_step(self, step_name, cwd, extra_env):
        script = extract_workflow_step(WORKFLOW, step_name)
        env = dict(self.base_env)
        env.update(extra_env)
        return subprocess.run(
            ["bash", "-c", script], cwd=str(cwd), env=env,
            capture_output=True, text=True, timeout=180)

    def _seed_origin(self):
        """建 main(c1) / nightly(c2) 的临时远端，模拟 Clone 已完成的 runner。"""
        origin = self.root / "origin.git"
        self._git(self.root, "init", "-q", "--bare", "-b", "main", str(origin))
        seed = self.root / "seed"
        self._git(self.root, "init", "-q", "-b", "main", str(seed))
        self._git(seed, "config", "user.name", "test")
        self._git(seed, "config", "user.email", "test@example.com")
        (seed / "a.txt").write_text("a\n", encoding="utf-8")
        self._git(seed, "add", "a.txt")
        self._git(seed, "commit", "-q", "-m", "c1")
        c1 = self._git(seed, "rev-parse", "HEAD").stdout.strip()
        self._git(seed, "checkout", "-q", "-b", "nightly")
        (seed / "b.txt").write_text("b\n", encoding="utf-8")
        self._git(seed, "add", "b.txt")
        self._git(seed, "commit", "-q", "-m", "c2")
        c2 = self._git(seed, "rev-parse", "HEAD").stdout.strip()
        self._git(seed, "push", "-q", str(origin), "main", "nightly")

        runner = self.root / "runner"
        self._git(self.root, "init", "-q", "-b", "main", str(runner))
        self._git(runner, "config", "user.name", "test")
        self._git(runner, "config", "user.email", "test@example.com")
        self._git(runner, "remote", "add", "origin", str(origin))
        self._git(
            runner, "fetch", "-q", "origin",
            "+refs/heads/main:refs/remotes/origin/main",
            "+refs/heads/nightly:refs/remotes/origin/nightly")
        return origin, runner, c1, c2

    def _origin_main(self, origin):
        return self._git(
            self.root, "--git-dir", str(origin), "rev-parse", "refs/heads/main").stdout.strip()

    def _origin_tags(self, origin):
        return self._git(self.root, "--git-dir", str(origin), "tag").stdout.split()

    def _gate_env(self, **extra):
        env = {
            "CLONE_TOKEN": "dummy",
            "EVENT_NAME": "schedule",
            "FORCE_INPUT": "false",
            "REASON_INPUT": "",
            "GITHUB_SERVER_URL": "http://127.0.0.1:1",
            "GITHUB_REPOSITORY": "copur/lanlu",
        }
        env.update(extra)
        return env

    def test_clone_fetch_retries_three_times_then_exits_nonzero(self):
        workspace = self.root / "workspace"
        workspace.mkdir()
        proc = self._run_step(CLONE_STEP, self.root, {
            "GITHUB_WORKSPACE": str(workspace),
            "CLONE_URL": f"file://{self.root}/missing.git",
            "CLONE_TOKEN": "dummy",
        })
        self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        for attempt in ("1/3", "2/3", "3/3"):
            self.assertIn(f"git fetch 尝试 {attempt}", proc.stdout)
        self.assertIn("::error::", proc.stdout)
        self.assertNotIn("::error::", proc.stderr, "错误必须写 stdout（Forgejo 会丢 stderr）")
        self.assertIn("fatal:", proc.stdout, "git 错误文本必须进入 stdout 日志")
        self.assertEqual(
            self.sleep_log.read_text(encoding="utf-8").split(), ["5", "15"],
            "退避必须是 5s 后 15s")

    def test_gate_api_retries_then_does_not_merge_and_fails(self):
        origin, runner, c1, _c2 = self._seed_origin()
        self._shim(
            "curl",
            '#!/bin/sh\necho "curl: (22) The requested URL returned error: 554" >&2\nexit 22\n')
        proc = self._run_step(GATE_STEP, runner, self._gate_env())
        self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        for attempt in ("1/3", "2/3", "3/3"):
            self.assertIn(f"actions/runs 拉取尝试 {attempt}", proc.stdout)
        self.assertIn("::error::", proc.stdout)
        self.assertNotIn("::error::", proc.stderr, "错误必须写 stdout（Forgejo 会丢 stderr）")
        self.assertIn("554", proc.stdout, "API 错误文本必须可见")
        self.assertIn("不合并", proc.stdout)
        self.assertEqual(
            self.sleep_log.read_text(encoding="utf-8").split(), ["5", "15"],
            "退避必须是 5s 后 15s")
        # 安全语义：不合并、不打 tag。
        self.assertEqual(self._origin_main(origin), c1, "API 不可用时 main 不得前进")
        self.assertEqual(self._origin_tags(origin), [], "API 不可用时不得产生窗口 tag")

    def test_gate_api_success_retains_no_ff_merge_semantics(self):
        origin, runner, c1, c2 = self._seed_origin()
        self._shim(
            "curl",
            '#!/bin/sh\nprintf \'[{"id":1,"commit_sha":"%s","status":"success"}]\\n\' '
            '"$FAKE_NIGHTLY_SHA"\n')
        proc = self._run_step(GATE_STEP, runner, self._gate_env(FAKE_NIGHTLY_SHA=c2))
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("已全绿", proc.stdout)
        parents = self._git(
            self.root, "--git-dir", str(origin), "rev-list", "--parents", "-n", "1",
            "refs/heads/main").stdout.split()
        self.assertEqual(len(parents), 3, "main 必须产生 --no-ff merge commit")
        self.assertIn(c1, parents)
        self.assertIn(c2, parents)
        tags = self._origin_tags(origin)
        self.assertEqual(len(tags), 1)
        self.assertTrue(tags[0].startswith("merge-window/"), tags)
        self.assertFalse(self.sleep_log.exists(), "成功路径不得进入重试退避")


if __name__ == "__main__":
    unittest.main()
