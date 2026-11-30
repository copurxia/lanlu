"""契约 artifact 与 CI 接线的仓库策略测试（issue #24）。

guards job 通过 `python3 -m unittest discover -s tests` 自动执行。
覆盖：artifact 规范化、P0 覆盖、fixture schema、CI 导出/校验接线、affected 闭包。

运行：python3 -m unittest tests.test_contract_artifact -v
"""

from __future__ import annotations

import json
import pathlib
import unittest

from tools.xtask import contract as c

ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = ROOT / "contracts" / "openapi" / "lanlu.v1.json"
FIXTURES = ROOT / "contracts" / "fixtures" / "v1"
BUILD = ROOT / ".gitea" / "workflows" / "build.yaml"
AFFECTED = ROOT / "tools" / "xtask" / "affected.py"


class ContractArtifactTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        if not SPEC.is_file():
            raise AssertionError(f"缺少契约生成物 {SPEC}")
        cls.spec_text = SPEC.read_text(encoding="utf-8")
        cls.spec = json.loads(cls.spec_text)

    def test_artifact_is_canonical(self) -> None:
        self.assertEqual(self.spec_text, c.canonical_json_text(self.spec))

    def test_artifact_declares_openapi_30(self) -> None:
        self.assertEqual(self.spec["openapi"], "3.0.0")
        self.assertEqual(self.spec["info"]["version"], "1.0.0")

    def test_p0_coverage_and_fixture_schemas(self) -> None:
        self.assertEqual(c.check_spec(self.spec, FIXTURES), [])

    def test_p0_operation_count_at_least_40(self) -> None:
        count = sum(1 for path, _method, _op in c.iter_operations(self.spec) if c.is_p0_path(path))
        self.assertGreaterEqual(count, c.MIN_P0_OPERATIONS)
        # issue #24 落地基线是 64；后续新增 P0 路由应继续登记元数据（check_spec 兜底）。
        self.assertGreaterEqual(count, 64)

    def test_login_response_fixture_stays_single_line(self) -> None:
        """服务端 Cangjie 测试按 JsonWriter 紧凑输出逐字节比对，不能格式化。"""
        text = (FIXTURES / "auth" / "login.response.json").read_text(encoding="utf-8")
        self.assertEqual(text.count("\n"), 1)
        self.assertTrue(text.endswith("\n"))
        self.assertNotIn(": ", text)

    def test_manifest_files_exist_and_endpoints_are_present(self) -> None:
        manifest = json.loads((FIXTURES / "manifest.json").read_text(encoding="utf-8"))
        paths = self.spec["paths"]
        for entry in manifest["fixtures"]:
            self.assertTrue((FIXTURES / entry["file"]).is_file(), entry["file"])
            self.assertIn(entry["method"].lower(), paths[entry["path"]], entry["path"])

    def test_breaking_against_itself_is_clean(self) -> None:
        self.assertEqual(c.breaking_changes(self.spec, self.spec), [])


class ContractCiWiringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.build_text = BUILD.read_text(encoding="utf-8")
        cls.affected_text = AFFECTED.read_text(encoding="utf-8")

    def _step_block(self, name: str) -> str:
        marker = f"- name: {name}"
        start = self.build_text.index(marker)
        end = self.build_text.find("\n      - name:", start + len(marker))
        return self.build_text[start : end if end != -1 else len(self.build_text)]

    def test_build_job_regenerates_artifact_and_diffs(self) -> None:
        block = self._step_block("Verify OpenAPI contract artifact")
        self.assertIn("LANLU_EXPORT_CONTRACT", block)
        self.assertIn("contract write", block)
        self.assertIn("--check", block)

    def test_guards_job_runs_contract_check(self) -> None:
        self.assertIn("python3 -m tools.xtask contract check", self.build_text)

    def test_affected_closure_covers_contracts(self) -> None:
        self.assertIn('"contracts/"', self.affected_text)

    def test_oasdiff_is_optional_not_a_hard_download(self) -> None:
        # 国内 runner 不能无条件从 GitHub 拉二进制；oasdiff 只在 OASDIFF_URL 配置时启用。
        self.assertIn("OASDIFF_URL", self.build_text)
        self.assertNotIn("github.com/oasdiff", self.build_text)


if __name__ == "__main__":
    unittest.main()
