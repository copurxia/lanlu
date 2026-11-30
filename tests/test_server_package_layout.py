"""服务端包布局守卫的静态回归测试（issue #53）。

覆盖 `tools/check-server-package-layout.py` 的扫描规则、真实树断言与 CI 接线。
运行：python3 -m unittest tests.test_server_package_layout -v

背景：`apps/server` 根包是 executable，`cjpm build` 时子包拿不到根包符号；
子包 `import lanlu.buildLanluApp` 只在 build 模式报错，`cjpm test` 会掩盖。
"""

from __future__ import annotations

import importlib.util
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "tools" / "check-server-package-layout.py"
GITHUB_BUILD = ROOT / ".github" / "workflows" / "build.yml"
GITEA_BUILD = ROOT / ".gitea" / "workflows" / "build.yaml"

_spec = importlib.util.spec_from_file_location("check_server_package_layout", SCRIPT)
guard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(guard)


class ScanSourceTests(unittest.TestCase):
    PACKAGES = {"bootstrap", "contexts", "infrastructure", "integration", "routes", "shared"}

    def scan(self, source: str):
        return guard.scan_source(source, self.PACKAGES)

    def test_subpackage_import_of_root_symbol_is_violation(self):
        violations = self.scan(
            "package lanlu.shared.testing\n\n"
            "import lanlu.buildLanluApp\n"
        )
        self.assertEqual(violations, [(3, "import lanlu.buildLanluApp")])

    def test_wildcard_root_import_is_violation(self):
        violations = self.scan("package lanlu.shared.testing\nimport lanlu.*\n")
        self.assertEqual(len(violations), 1)

    def test_brace_root_import_is_violation(self):
        violations = self.scan(
            "package lanlu.shared.testing\n"
            "import lanlu.{buildLanluApp, exportContract}\n"
        )
        self.assertEqual(len(violations), 1)

    def test_bare_root_import_is_violation(self):
        violations = self.scan("package lanlu.shared.testing\nimport lanlu\n")
        self.assertEqual(len(violations), 1)

    def test_alias_root_import_is_violation(self):
        violations = self.scan(
            "package lanlu.shared.testing\n"
            "import lanlu.buildLanluApp as bootstrap\n"
        )
        self.assertEqual(len(violations), 1)

    def test_public_root_import_is_violation(self):
        violations = self.scan(
            "package lanlu.shared.testing\n"
            "public import lanlu.buildLanluApp\n"
        )
        self.assertEqual(len(violations), 1)

    def test_subpackage_imports_are_allowed(self):
        source = (
            "package lanlu.shared.testing\n"
            "import lanlu.routes.Routes\n"
            "import lanlu.routes.*\n"
            "import lanlu.bootstrap.buildLanluApp\n"
            "import lanlu.shared.utils.{getLogger, JsonCodec}\n"
            "import lanlu.contexts.system.application.SystemSettingsService\n"
            "import lanlu.infrastructure.middleware.*\n"
            "import lanlu.integration.*\n"
        )
        self.assertEqual(self.scan(source), [])

    def test_root_package_files_are_scanned_too(self):
        # 根包只需 import 子包；自导入同样是错误（cjpm 会报 package lanlu 不存在）。
        violations = self.scan(
            "package lanlu\n"
            "import lanlu.buildLanluApp\n"
            "import lanlu.routes.*\n"
        )
        self.assertEqual(violations, [(2, "import lanlu.buildLanluApp")])

    def test_comments_are_ignored(self):
        source = (
            "package lanlu.shared.testing\n"
            "// import lanlu.buildLanluApp\n"
            "/*\n"
            "import lanlu.exportContract\n"
            "*/\n"
            "import lanlu.bootstrap.buildLanluApp\n"
        )
        self.assertEqual(self.scan(source), [])


class ScanTreeTests(unittest.TestCase):
    def _make_tree(self, files: dict[str, str]) -> tempfile.TemporaryDirectory:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        src = pathlib.Path(tmp.name) / "apps" / "server" / "src"
        for package in ("bootstrap", "routes", "shared"):
            (src / package).mkdir(parents=True, exist_ok=True)
        for rel, content in files.items():
            path = src / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
        return tmp

    def test_scan_tree_reports_path_and_line(self):
        tmp = self._make_tree(
            {
                "shared/testing/test_server_base.cj": (
                    "package lanlu.shared.testing\n"
                    "import lanlu.buildLanluApp\n"
                )
            }
        )
        violations = guard.scan_tree(pathlib.Path(tmp.name))
        self.assertEqual(len(violations), 1)
        self.assertEqual(violations[0].path, "apps/server/src/shared/testing/test_server_base.cj")
        self.assertEqual(violations[0].line, 2)
        self.assertIn("import lanlu.buildLanluApp", violations[0].render())

    def test_scan_tree_accepts_new_subpackage_without_config_changes(self):
        tmp = self._make_tree(
            {
                "bootstrap/app.cj": (
                    "package lanlu.bootstrap\n"
                    "import lanlu.routes.Routes\n"
                )
            }
        )
        self.assertEqual(guard.scan_tree(pathlib.Path(tmp.name)), [])

    def test_scan_tree_requires_server_src(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(FileNotFoundError):
                guard.scan_tree(pathlib.Path(tmp))


class RealRepositoryTests(unittest.TestCase):
    def test_no_subpackage_imports_root_package(self):
        """守护真实树：issue #53 的历史违规（test_server_base.cj:9）不得回归。"""
        violations = guard.scan_tree(ROOT)
        self.assertEqual(
            violations,
            [],
            "apps/server 子包 import 了根包 lanlu（cjpm build 会失败）：\n"
            + "\n".join(v.render() for v in violations),
        )

    def test_build_bootstrap_subpackage_exists(self):
        bootstrap = ROOT / "apps" / "server" / "src" / "bootstrap"
        self.assertTrue(bootstrap.is_dir(), "共享应用构造应位于 lanlu.bootstrap 子包")
        declarations = [
            line.strip()
            for path in bootstrap.glob("*.cj")
            for line in path.read_text(encoding="utf-8").splitlines()
            if line.strip().startswith("package ")
        ]
        self.assertEqual(declarations, ["package lanlu.bootstrap"] * len(declarations))
        self.assertTrue(declarations)


class CiWiringTests(unittest.TestCase):
    def test_github_build_runs_guard(self):
        text = GITHUB_BUILD.read_text(encoding="utf-8")
        self.assertIn("tools/check-server-package-layout.py", text)

    def test_gitea_guard_unittest_discovery_covers_this_file(self):
        text = GITEA_BUILD.read_text(encoding="utf-8")
        self.assertIn("python3 -m unittest discover -s tests", text)


if __name__ == "__main__":
    unittest.main()
