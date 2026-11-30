"""Gitea issue 表单模板的静态回归测试。

模板需落在默认分支 main 才会在 Forgejo 生效（本批随每周合并窗口带入）。
运行：python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
TEMPLATE_DIR = ROOT / ".gitea" / "ISSUE_TEMPLATE"

# 远端已创建（ai token）的标签全集；模板引用必须落在集合内
EXPECTED_LABELS = {"kind/bug", "kind/feature", "kind/chore", "env/infra"}

TEMPLATES = {
    "bug_report.yaml": {"title_prefix": "[bug] ", "label": "kind/bug"},
    "ci_infra.yaml": {"title_prefix": "[环境] ", "label": "env/infra"},
    "feature_request.yaml": {"title_prefix": "[feature] ", "label": "kind/feature"},
}


class IssueTemplateTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(TEMPLATE_DIR.is_dir(), f"缺少 {TEMPLATE_DIR}")

    def _read(self, name: str) -> str:
        path = TEMPLATE_DIR / name
        self.assertTrue(path.is_file(), f"缺少模板 {path}")
        return path.read_text(encoding="utf-8")

    def test_config_keeps_blank_issues_enabled(self):
        text = self._read("config.yml")
        self.assertIn("blank_issues_enabled: true", text)

    def test_templates_exist_with_expected_frontmatter(self):
        for name, meta in TEMPLATES.items():
            text = self._read(name)
            self.assertIn("name:", text, f"{name} 缺少 name")
            self.assertIn("about:", text, f"{name} 缺少 about")
            self.assertIn(f"title: \"{meta['title_prefix']}\"", text, f"{name} 标题前缀不对")
            self.assertIn(f'"{meta["label"]}"', text, f"{name} 缺少标签 {meta['label']}")

    def test_template_labels_within_expected_set(self):
        used: set[str] = set()
        for name in TEMPLATES:
            text = self._read(name)
            found = re.findall(r'^\s*labels:\s*\[(.+)\]\s*$', text, re.MULTILINE)
            self.assertEqual(len(found), 1, f"{name} 应声明恰好一组 labels")
            for label in re.findall(r'"([^"]+)"', found[0]):
                used.add(label)
        self.assertTrue(used <= EXPECTED_LABELS, f"模板引用了未创建的标签: {used - EXPECTED_LABELS}")

    def test_required_validations_present(self):
        for name in TEMPLATES:
            text = self._read(name)
            self.assertIn("validations:", text, f"{name} 缺少必填校验")
            self.assertIn("required: true", text, f"{name} 缺少 required: true")

    def test_infra_template_encodes_triage_discipline(self):
        text = self._read("ci_infra.yaml")
        self.assertIn("§5.1.1", text, "必须引用判读纪律出处")
        self.assertIn("基础设施失败不是代码回归", text)
        self.assertIn("waiting", text, "必须覆盖排队类失败")

    def test_feature_template_requires_acceptance_criteria(self):
        text = self._read("feature_request.yaml")
        self.assertIn("验收标准", text)
        self.assertIn("- [ ]", text, "验收标准示例应使用可勾验清单格式")
        # 验收标准必须是必填：取 acceptance 字段到下一个字段之间的块
        start = text.index("id: acceptance")
        block = text[start:text.index("- type:", start)]
        self.assertIn("required: true", block, "验收标准应为必填")

    def test_bug_template_guardrails(self):
        text = self._read("bug_report.yaml")
        self.assertIn("复现步骤", text)
        self.assertIn("基础设施", text, "应引导误报走 [环境] 模板")


if __name__ == "__main__":
    unittest.main()
