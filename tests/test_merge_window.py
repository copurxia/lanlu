"""每周合并窗口（nightly -> main）的静态回归测试。

策略见 docs/testing-roadmap.md §5.1.2：模仿 Linux merge window，每周一
06:30（北京时间）开启 24h 窗口，窗口内以 `--no-ff` 把 nightly 合入 main。
本测试不依赖 rustup/cargo/cjc，可在沙箱与 CI 直接运行。

运行：python3 -m unittest discover -s tests -v
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".gitea" / "workflows" / "merge-window.yml"
OLD_WORKFLOW = ROOT / ".gitea" / "workflows" / "nightly-sync.yml"
DOC = ROOT / "docs" / "testing-roadmap.md"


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


if __name__ == "__main__":
    unittest.main()
