"""xtask coverage 的纯逻辑单元测试（第一阶段：采集报告，不阻断）。

不依赖 cangjie 工具链；子进程交互由 collect_package 的注入式 run 参数打桩。
运行：python3 -m unittest discover -s tools/xtask/tests -t .
"""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from tools.xtask import coverage as cov
from tools.xtask.graph import TestSpec, Target


def make_run(stdout: str = "", code: int = 0):
    calls: list[list[str]] = []

    def fake_run(argv, cwd, timeout_s, log_path):
        calls.append(list(argv))
        log_path.parent.mkdir(parents=True, exist_ok=True)
        log_path.write_text("log", encoding="utf-8")
        return stdout, "", code, None, {}

    return fake_run, calls


def make_target(target_id: str = "lanlu", root: str = "apps/server") -> Target:
    return Target(
        id=target_id,
        ecosystem="cjpm",
        root=root,
        package_name=target_id,
        owned_prefixes=(root,),
        tests=(TestSpec(argv=("cjpm", "test"), cwd=root, timeout_s=600),),
    )


class ExtractPercentTests(unittest.TestCase):
    def test_common_output_shapes(self):
        self.assertEqual(cov.extract_percent("total coverage: 82.5%"), 82.5)
        self.assertEqual(cov.extract_percent("Coverage Rate = 71%"), 71.0)
        self.assertEqual(cov.extract_percent("87.3% lines covered"), 87.3)

    def test_unparseable_returns_none(self):
        self.assertIsNone(cov.extract_percent("all done"))
        self.assertIsNone(cov.extract_percent(""))
        self.assertIsNone(cov.extract_percent(None))

    def test_never_invents_numbers(self):
        self.assertIsNone(cov.extract_percent("100 files processed"))


class CompareBaselineTests(unittest.TestCase):
    def test_drop_when_lower(self):
        drops, notes = cov.compare_baseline(
            {"packages": [{"id": "lanlu", "percent": 70.0}]},
            {"packages": [{"id": "lanlu", "percent": 80.5}]},
        )
        self.assertEqual(len(drops), 1)
        self.assertEqual(drops[0]["id"], "lanlu")
        self.assertEqual(drops[0]["baseline"], 80.5)
        self.assertEqual(drops[0]["current"], 70.0)
        self.assertEqual(notes, [])

    def test_equal_or_higher_passes(self):
        drops, _ = cov.compare_baseline(
            {"packages": [{"id": "lanlu", "percent": 80.5}]},
            {"packages": [{"id": "lanlu", "percent": 80.5}]},
        )
        self.assertEqual(drops, [])
        drops, _ = cov.compare_baseline(
            {"packages": [{"id": "lanlu", "percent": 81.0}]},
            {"packages": [{"id": "lanlu", "percent": 80.5}]},
        )
        self.assertEqual(drops, [])

    def test_unparseable_percent_skips_with_note(self):
        drops, notes = cov.compare_baseline(
            {"packages": [{"id": "lanlu", "percent": None}]},
            {"packages": [{"id": "lanlu", "percent": 80.5}]},
        )
        self.assertEqual(drops, [])
        self.assertTrue(any("ratchet 跳过" in note for note in notes))

    def test_missing_and_new_packages_noted(self):
        drops, notes = cov.compare_baseline(
            {"packages": [{"id": "web", "percent": 50.0}]},
            {"packages": [{"id": "lanlu", "percent": 80.0}]},
        )
        self.assertEqual(drops, [])
        self.assertTrue(any("未采集" in note for note in notes))
        self.assertTrue(any("基线外新包" in note for note in notes))


class CollectPackageTests(unittest.TestCase):
    def setUp(self):
        # 不要硬编码 /repo：自托管 runner 的 /repo 属于其他用户，非 root 进程
        # mkdir 会 PermissionError（run 1675 guards 实测）。每个用例用独立临时目录。
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.output = self.root / "target/coverage"

    def test_happy_path_records_percent_and_html(self):
        run, calls = make_run(stdout="total coverage: 63.2%\n")
        record = cov.collect_package(
            self.root, make_target(), self.output, 900, run=run
        )
        self.assertEqual(record["status"], "passed")
        self.assertEqual(record["percent"], 63.2)
        self.assertEqual(record["percent_source"], "stdout")
        self.assertTrue(record["html"].endswith("lanlu/html"))
        # 第零步 cjpm build -i --coverage（插桩构建前置），第一步 cjpm test
        # --coverage（无 --parallel），第二步 cjcov
        self.assertEqual(calls[0][:2], ["cjpm", "build"])
        self.assertIn("--coverage", calls[0])
        self.assertIn("--coverage", calls[1])
        self.assertNotIn("--parallel", calls[1])
        self.assertEqual(calls[2][0], "cjcov")
        self.assertTrue(any(arg.startswith("--root=") for arg in calls[2]))

    def test_cjpm_missing_is_config_error(self):
        def missing(argv, cwd, timeout_s, log_path):
            return "", "", None, "config", {
                "kind": "config", "message": "command not found: cjpm",
                "file": None, "line": None,
            }

        record = cov.collect_package(
            self.root, make_target(), self.output, 900, run=missing
        )
        self.assertEqual(record["status"], "config_error")
        self.assertEqual(record["exit_code"], 2)

    def test_test_failure_stops_before_cjcov(self):
        run, calls = make_run(stdout="FAILED", code=1)
        record = cov.collect_package(
            self.root, make_target(), self.output, 900, run=run
        )
        self.assertEqual(record["status"], "failed")
        self.assertEqual(len(calls), 1, "测试失败时不应再跑 cjcov")
        self.assertIsNone(record["percent"])

    def test_unparseable_percent_stays_null(self):
        run, _ = make_run(stdout="done\n")
        record = cov.collect_package(
            self.root, make_target(), self.output, 900, run=run
        )
        self.assertEqual(record["status"], "passed")
        self.assertIsNone(record["percent"])
        self.assertTrue(any(f["kind"] == "coverage" for f in record["failures"]))


class RunCoverageTests(unittest.TestCase):
    def make_repo(self) -> Path:
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "apps/server/src").mkdir(parents=True)
        (root / "apps/server/cjpm.toml").write_text(
            '[package]\nname = "lanlu"\n', encoding="utf-8"
        )
        # _count_test_files 需要 _test.cj 才会为 target 配置测试
        (root / "apps/server/src/demo_test.cj").write_text(" ", encoding="utf-8")
        return root

    def test_unknown_package_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(Exception):
                cov.run_coverage(Path(tmp), packages=["nope"], output=Path(tmp) / "cov")

    def test_writes_baseline_and_merged(self):
        root = self.make_repo()
        run, _ = make_run(stdout="total coverage: 55.0%\n")
        original = cov._run
        cov._run = run  # type: ignore[assignment]
        try:
            code, payload = cov.run_coverage(
                root,
                packages=["lanlu"],
                output=root / "target/coverage",
                write_baseline=root / "coverage/baseline.json",
            )
        finally:
            cov._run = original  # type: ignore[assignment]
        self.assertEqual(code, 0)
        self.assertEqual(payload["status"], "passed")
        merged = json.loads((root / "target/coverage/merged.json").read_text())
        self.assertEqual(merged["packages"][0]["id"], "lanlu")
        baseline = json.loads((root / "coverage/baseline.json").read_text())
        self.assertEqual(baseline["packages"][0]["percent"], 55.0)

    def test_ratchet_requires_existing_baseline(self):
        root = self.make_repo()
        run, _ = make_run()
        original = cov._run
        cov._run = run  # type: ignore[assignment]
        try:
            with self.assertRaises(Exception):
                cov.run_coverage(
                    root,
                    packages=["lanlu"],
                    output=root / "target/coverage",
                    ratchet=True,
                )
        finally:
            cov._run = original  # type: ignore[assignment]


if __name__ == "__main__":
    unittest.main()
