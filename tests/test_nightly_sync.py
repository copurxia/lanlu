"""nightly 定时回流 main 的静态回归测试（docs/testing-roadmap.md §5.1.2）。

本测试不依赖 rustup/cargo/cjc，可在沙箱与 CI 直接运行。
运行：python3 -m unittest discover -s tests -v
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".gitea" / "workflows" / "nightly-sync.yml"
DOC = ROOT / "docs" / "testing-roadmap.md"


class NightlySyncWorkflowTests(unittest.TestCase):
    def test_workflow_exists_with_schedule_and_dispatch(self):
        self.assertTrue(WORKFLOW.is_file(), f"缺少 {WORKFLOW}")
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("schedule:", text)
        self.assertIn("cron:", text)
        self.assertIn("workflow_dispatch:", text)

    def test_sync_is_ff_only_or_normal_merge(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("--ff-only", text, "main 未分叉时必须 fast-forward")
        self.assertIn("merge --no-ff", text, "main 已分叉时用普通 merge commit")
        self.assertIn("HEAD:main", text)

    def test_never_force_push(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertNotIn("push -f", text)
        self.assertNotIn("push --force", text)
        self.assertNotIn("push --force-with-lease", text)

    def test_green_gate_before_sync(self):
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn('"status":"[a-z]*"', text, "必须读取 run 结论")
        self.assertIn("success", text)
        # 安全默认：拿不到结论 / 未全绿时跳过回流
        self.assertIn("跳过本次回流", text)
        self.assertLess(
            text.index("success"),
            text.index("git checkout -q -B main"),
            "必须先检查 nightly CI 结论，再开始回流 main",
        )


class NightlyStrategyDocTests(unittest.TestCase):
    def test_doc_documents_revised_strategy(self):
        text = DOC.read_text(encoding="utf-8")
        self.assertIn("定时回流 main", text)
        self.assertIn("nightly-sync.yml", text)
        self.assertIn("全绿", text)

    def test_doc_notes_missing_merges_endpoint(self):
        text = DOC.read_text(encoding="utf-8")
        self.assertIn("merges` 端点", text, "必须记录 POST /merges 在 Forgejo 上不可用")
        self.assertIn("404", text)


if __name__ == "__main__":
    unittest.main()
