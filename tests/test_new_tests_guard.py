"""新增产品代码测试守卫的静态回归测试（docs/testing-roadmap.md §7.2）。

覆盖 tools/check-new-tests.py 的分类规则、证据判定与 CI 接线。
运行：python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import importlib.util
import pathlib
import sys
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "tools" / "check-new-tests.py"
BUILD_YAML = ROOT / ".gitea" / "workflows" / "build.yaml"

_spec = importlib.util.spec_from_file_location("check_new_tests", SCRIPT)
guard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(guard)


class ClassificationTests(unittest.TestCase):
    def test_web_src_is_product(self):
        self.assertEqual(guard.area_of("apps/web/src/lib/sidebar-navigation.ts"), ("apps/web", "node"))

    def test_web_spec_is_test_not_product(self):
        self.assertIsNone(guard.area_of("apps/web/src/lib/sidebar-navigation.spec.ts"))

    def test_web_convention_files_exempt(self):
        self.assertIsNone(guard.area_of("apps/web/src/app/(header)/source/page.tsx"))
        self.assertIsNone(guard.area_of("apps/web/src/app/layout.tsx"))

    def test_web_type_declarations_exempt(self):
        self.assertIsNone(guard.area_of("apps/web/src/types.d.ts"))

    def test_cangjie_src_is_product_test_suffix_excluded(self):
        self.assertEqual(guard.area_of("apps/server/src/foo.cj"), ("apps/server", "cj"))
        self.assertIsNone(guard.area_of("apps/server/src/foo_test.cj"))

    def test_packages_area_split_per_package(self):
        self.assertEqual(guard.area_of("packages/lcodec/src/a.cj"), ("packages/lcodec", "cj"))
        self.assertEqual(guard.area_of("packages/rocksdb_ffi/src/b.cj"), ("packages/rocksdb_ffi", "cj"))

    def test_mobile_sources_with_jest_layout(self):
        self.assertEqual(guard.area_of("apps/mobile/src/storage/servers.ts"), ("apps/mobile", "node"))
        self.assertIsNone(guard.area_of("apps/mobile/__tests__/App.test.tsx"))
        self.assertIsNone(guard.area_of("apps/mobile/src/native/longImageEvents.test.ts"))

    def test_rust_product_and_integration_tests(self):
        self.assertEqual(guard.area_of("apps/mcp/src/lib.rs"), ("apps/mcp", "rust"))
        self.assertIsNone(guard.area_of("apps/mcp/tests/it_main.rs"))

    def test_non_code_and_exempt_paths(self):
        self.assertIsNone(guard.area_of("docs/issues/10/design.md"))
        self.assertIsNone(guard.area_of(".gitea/workflows/build.yaml"))
        self.assertIsNone(guard.area_of("tests/test_new_tests_guard.py"))
        self.assertIsNone(guard.area_of("scripts/apt-prepare.sh"))


class EvaluateTests(unittest.TestCase):
    def test_violation_when_product_added_without_tests(self):
        violations = guard.evaluate(
            added=["apps/web/src/lib/new-feature.ts"],
            changed=["apps/web/src/lib/new-feature.ts"],
            read_text=lambda path: "export const x = 1;\n",
        )
        self.assertEqual(len(violations), 1)
        self.assertEqual(violations[0]["area"], "apps/web")
        self.assertEqual(violations[0]["files"], ["apps/web/src/lib/new-feature.ts"])

    def test_ok_when_area_test_file_changed(self):
        violations = guard.evaluate(
            added=["apps/web/src/lib/new-feature.ts"],
            changed=[
                "apps/web/src/lib/new-feature.ts",
                "apps/web/src/lib/new-feature.spec.ts",
            ],
            read_text=lambda path: "",
        )
        self.assertEqual(violations, [])

    def test_rust_inline_self_test_passes(self):
        violations = guard.evaluate(
            added=["apps/mcp/src/newmod.rs"],
            changed=["apps/mcp/src/newmod.rs"],
            read_text=lambda path: "#[cfg(test)]\nmod tests {}\n",
        )
        self.assertEqual(violations, [])

    def test_rust_without_inline_needs_tests_dir_change(self):
        violations = guard.evaluate(
            added=["apps/mcp/src/newmod.rs"],
            changed=["apps/mcp/src/newmod.rs"],
            read_text=lambda path: "pub fn f() {}\n",
        )
        self.assertEqual(len(violations), 1)
        violations = guard.evaluate(
            added=["apps/mcp/src/newmod.rs"],
            changed=["apps/mcp/src/newmod.rs", "apps/mcp/tests/it_main.rs"],
            read_text=lambda path: "pub fn f() {}\n",
        )
        self.assertEqual(violations, [])

    def test_exemptions_from_commit_messages(self):
        reasons = guard.collect_exemptions(
            ["feat: 快速修复\n\nNo-Test-Needed: 仅日志文案调整", "chore: 其他"]
        )
        self.assertEqual(reasons, ["No-Test-Needed: 仅日志文案调整"])


class WiringTests(unittest.TestCase):
    def test_script_compiles(self):
        compile(SCRIPT.read_text(encoding="utf-8"), str(SCRIPT), "exec")

    def test_build_yaml_runs_guard(self):
        text = BUILD_YAML.read_text(encoding="utf-8")
        self.assertIn("python3 tools/check-new-tests.py", text)

    def test_escape_hatch_documented(self):
        text = SCRIPT.read_text(encoding="utf-8")
        self.assertIn("No-Test-Needed", text)
        self.assertIn("fail-open", text)


class RealRepoSmokeTests(unittest.TestCase):
    def test_guard_passes_on_current_state(self):
        # main == nightly 时 diff 为空，守卫应 ok/skip 且 exit 0
        rc = guard.main(["--json"])
        self.assertEqual(rc, 0)


if __name__ == "__main__":
    unittest.main()
