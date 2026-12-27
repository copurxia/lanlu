"""cjfmt/cjlint 基线门禁（issue #31）的回归测试。

覆盖 tools/check-lint.py 的计数/门禁/baseline 往返/新增文件判定，以及
.gitea/workflows/build.yaml 的接线与 GitHub 桌面侧命令/版本对齐。
运行：python3 -m unittest tests.test_lint_gate -v
"""

from __future__ import annotations

import importlib.util
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "tools" / "check-lint.py"
BASELINE = ROOT / "tools" / "lint-baseline.toml"
BUILD_YAML = ROOT / ".gitea" / "workflows" / "build.yaml"
GITHUB_CLIENT = ROOT / ".github" / "workflows" / "client-next.yml"
VERSIONS = ROOT / "toolchain" / "versions.toml"

_spec = importlib.util.spec_from_file_location("check_lint", SCRIPT)
check_lint = importlib.util.module_from_spec(_spec)
sys.modules[_spec.name] = check_lint
_spec.loader.exec_module(check_lint)


def job_block(text: str, name: str) -> str:
    match = re.search(rf"^  {re.escape(name)}:\s*$", text, re.MULTILINE)
    if not match:
        raise AssertionError(f"workflow 缺少 job: {name}")
    rest = text[match.end() :]
    following = re.search(r"^  [A-Za-z0-9_-]+:\s*$", rest, re.MULTILINE)
    return rest[: following.start()] if following else rest


class PackageTests(unittest.TestCase):
    def test_package_is_parent_directory(self):
        self.assertEqual(check_lint.package_of("apps/desktop/build.cj"), "apps/desktop")
        self.assertEqual(
            check_lint.package_of("apps/desktop/src/app/model.cj"), "apps/desktop/src/app"
        )

    def test_scope_filter(self):
        self.assertTrue(check_lint.is_scope_cj("apps/desktop/src/app/model.cj"))
        self.assertTrue(check_lint.is_scope_cj("apps/desktop/build.cj"))
        self.assertFalse(check_lint.is_scope_cj("apps/desktop/README.md"))
        self.assertFalse(check_lint.is_scope_cj("apps/server/src/main.cj"))

    def test_counts_aggregate_by_package(self):
        counts = check_lint.counts_from(
            {"apps/desktop/src/a.cj", "apps/desktop/src/b.cj", "apps/desktop/build.cj"},
            {
                "apps/desktop/src/a.cj": [{}, {}],
                "apps/desktop/src/net/c.cj": [{}],
            },
        )
        self.assertEqual(counts["apps/desktop/src"], {"format": 2, "lint": 2})
        self.assertEqual(counts["apps/desktop"], {"format": 1, "lint": 0})
        self.assertEqual(counts["apps/desktop/src/net"], {"format": 0, "lint": 1})

    def test_normalize_report_path_is_pure_string(self):
        root = pathlib.Path("/workspace/repo")
        self.assertEqual(
            check_lint._normalize_report_path("/workspace/repo/apps/desktop/src/a.cj", root),
            "apps/desktop/src/a.cj",
        )
        self.assertEqual(
            check_lint._normalize_report_path("./apps/desktop/src/a.cj", root),
            "apps/desktop/src/a.cj",
        )
        self.assertEqual(
            check_lint._normalize_report_path("/workspace/repo\\apps/desktop\\src\\a.cj", root),
            "apps/desktop/src/a.cj",
        )


class EvaluateTests(unittest.TestCase):
    def test_flat_counts_pass(self):
        current = {"pkg": {"format": 2, "lint": 5}}
        baseline = {"pkg": {"format": 2, "lint": 5}}
        violations, notes = check_lint.evaluate(current, baseline, [], set(), {})
        self.assertEqual(violations, [])
        self.assertEqual(notes, [])

    def test_improvement_passes_with_note(self):
        current = {"pkg": {"format": 1, "lint": 4}}
        baseline = {"pkg": {"format": 2, "lint": 5}}
        violations, notes = check_lint.evaluate(current, baseline, [], set(), {})
        self.assertEqual(violations, [])
        self.assertTrue(any("降到" in note for note in notes))

    def test_regression_is_advisory(self):
        # Phase 2 只门禁新增文件；cjlint 1.2.0 跨文件顺序相关，存量计数不判红。
        current = {"pkg": {"format": 3, "lint": 6}}
        baseline = {"pkg": {"format": 2, "lint": 5}}
        violations, notes = check_lint.evaluate(current, baseline, [], set(), {})
        self.assertEqual(violations, [])
        self.assertTrue(any("高于 baseline" in note for note in notes))

    def test_new_file_format_fails_even_when_counts_flat(self):
        current = {"pkg": {"format": 2, "lint": 5}}
        baseline = {"pkg": {"format": 2, "lint": 5}}
        violations, _ = check_lint.evaluate(
            current, baseline, ["pkg/new.cj"], {"pkg/new.cj"}, {}
        )
        kinds = {violation["kind"] for violation in violations}
        self.assertEqual(kinds, {"new_file_format"})

    def test_new_file_lint_fails(self):
        current = {"pkg": {"format": 0, "lint": 5}}
        baseline = {"pkg": {"format": 0, "lint": 5}}
        violations, _ = check_lint.evaluate(
            current,
            baseline,
            ["pkg/new.cj"],
            set(),
            {"pkg/new.cj": [{"description": "G.FUN.02: unused"}]},
        )
        kinds = {violation["kind"] for violation in violations}
        self.assertEqual(kinds, {"new_file_lint"})
        self.assertIn("G.FUN.02", violations[0]["message"])

    def test_new_file_clean_passes(self):
        violations, _ = check_lint.evaluate(
            {"pkg": {"format": 0, "lint": 0}},
            {},
            ["pkg/new.cj"],
            set(),
            {},
        )
        self.assertEqual(violations, [])

    def test_stale_baseline_entry_is_note_only(self):
        current: dict[str, dict[str, int]] = {}
        baseline = {"gone/pkg": {"format": 3, "lint": 9}}
        violations, notes = check_lint.evaluate(current, baseline, [], set(), {})
        self.assertEqual(violations, [])
        self.assertTrue(any("不存在" in note for note in notes))


class BaselineTests(unittest.TestCase):
    def test_round_trip_is_sorted_and_parseable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "baseline.toml"
            counts = {
                "apps/desktop/src/ui": {"format": 22, "lint": 413},
                "apps/desktop": {"format": 1, "lint": 0},
            }
            check_lint.write_baseline(
                path, "1.2.0", counts, ["apps/desktop", "apps/desktop/src/ui"]
            )
            payload = tomllib.loads(path.read_text(encoding="utf-8"))
            self.assertEqual(payload["toolchain"], "1.2.0")
            self.assertEqual(payload["packages"]["apps/desktop"]["format"], 1)
            self.assertEqual(payload["packages"]["apps/desktop/src/ui"]["lint"], 413)
            text = path.read_text(encoding="utf-8")
            self.assertLess(text.index('"apps/desktop"'), text.index('"apps/desktop/src/ui"'))

    def test_load_missing_baseline_fails_closed(self):
        with self.assertRaises(check_lint.LintConfigError):
            check_lint.load_baseline(pathlib.Path("/nonexistent/lint-baseline.toml"))

    def test_load_rejects_negative_counts(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "baseline.toml"
            path.write_text(
                'toolchain = "1.2.0"\n\n[packages."pkg"]\nformat = -1\nlint = 0\n',
                encoding="utf-8",
            )
            with self.assertRaises(check_lint.LintConfigError):
                check_lint.load_baseline(path)

    def test_load_rejects_bad_toolchain(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "baseline.toml"
            path.write_text('toolchain = "latest"\n', encoding="utf-8")
            with self.assertRaises(check_lint.LintConfigError):
                check_lint.load_baseline(path)


class AddedFilesTests(unittest.TestCase):
    def _git(self, root: pathlib.Path, *args: str) -> None:
        subprocess.run(
            ["git", "-C", str(root), *args],
            check=True,
            capture_output=True,
            text=True,
        )

    def _repo(self, tmp: str) -> pathlib.Path:
        root = pathlib.Path(tmp)
        self._git(root, "init", "-q")
        self._git(root, "config", "user.email", "test@example.com")
        self._git(root, "config", "user.name", "test")
        return root

    def test_added_removed_and_renamed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._repo(tmp)
            (root / "apps/desktop/src").mkdir(parents=True)
            (root / "apps/desktop/src/old.cj").write_text("func a() {}\n", encoding="utf-8")
            self._git(root, "add", "-A")
            self._git(root, "commit", "-qm", "base")
            (root / "apps/desktop/src/new.cj").write_text("func b() {}\n", encoding="utf-8")
            (root / "apps/desktop/src/gone.cj").write_text("func c() {}\n", encoding="utf-8")
            self._git(root, "add", "-A")
            self._git(root, "commit", "-qm", "add + delete")
            (root / "apps/desktop/src/gone.cj").unlink()
            self._git(root, "add", "-A")
            self._git(root, "commit", "-qm", "delete")
            self._git(root, "mv", "apps/desktop/src/old.cj", "apps/desktop/src/renamed.cj")
            self._git(root, "commit", "-qm", "rename")

            base = check_lint.resolve_base(root, "HEAD~3")
            self.assertIsNotNone(base)
            files = check_lint.added_cj_files(root, base)
            self.assertEqual(files, ["apps/desktop/src/new.cj"])

    def test_invalid_base_returns_none(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._repo(tmp)
            (root / "apps/desktop/src").mkdir(parents=True)
            (root / "apps/desktop/src/a.cj").write_text("", encoding="utf-8")
            self._git(root, "add", "-A")
            self._git(root, "commit", "-qm", "base")
            self.assertIsNone(check_lint.resolve_base(root, "no-such-ref"))
            self.assertIsNone(check_lint.resolve_base(root, check_lint.ZERO_SHA))
            self.assertIsNone(check_lint.added_cj_files(root, None))


FAKE_CJC = """#!/usr/bin/env python3
print("Cangjie Compiler: 1.2.0 (cjnative)")
"""

FAKE_CJFMT = """#!/usr/bin/env python3
import os, pathlib, sys
args = sys.argv[1:]
if "-v" in args:
    print("cjfmt Version: 1.2.0")
    sys.exit(0)
root = pathlib.Path(args[args.index("-d") + 1])
control = pathlib.Path(os.environ["FAKE_FORMAT_CONTROL"])
for line in control.read_text(encoding="utf-8").splitlines():
    if not line.strip():
        continue
    target = root / line.strip()
    if target.is_file():
        target.write_text(target.read_text(encoding="utf-8") + "\\n// formatted\\n", encoding="utf-8")
print("Formatting complete.")
"""

FAKE_CJLINT = """#!/usr/bin/env python3
import json, os, pathlib, sys
args = sys.argv[1:]
if "-v" in args:
    print("Cangjie Lint: 1.2.0")
    sys.exit(0)
target = pathlib.Path(args[args.index("-f") + 1])
out = pathlib.Path(args[args.index("-o") + 1])
per_file = int(os.environ.get("FAKE_LINT_PER_FILE", "1"))
issues = []
for path in sorted(target.rglob("*.cj")):
    for index in range(per_file):
        issues.append(
            {
                "file": str(path.resolve()),
                "line": 1,
                "column": index + 1,
                "defectLevel": "SUGGESTIONS",
                "defectType": "G_FAKE_01",
                "description": "G.FAKE: fake issue",
                "language": "cangjie",
            }
        )
out.write_text(json.dumps(issues), encoding="utf-8")
"""


class FakeToolIntegrationTests(unittest.TestCase):
    """用假 cjc/cjfmt/cjlint 跑真实脚本入口，验证报告与门禁端到端。"""

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        base = pathlib.Path(self._tmp.name)
        self.root = base / "repo"
        self.root.mkdir()
        self.bin = base / "bin"
        self.bin.mkdir()
        for name, body in (
            ("cjc", FAKE_CJC),
            ("cjfmt", FAKE_CJFMT),
            ("cjlint", FAKE_CJLINT),
        ):
            path = self.bin / name
            path.write_text(body, encoding="utf-8")
            path.chmod(0o755)
        (self.root / "tools").mkdir()
        shutil.copy2(SCRIPT, self.root / "tools" / "check-lint.py")
        (self.root / "apps/desktop/src/app").mkdir(parents=True)
        (self.root / "apps/desktop/cangjie-format.toml").write_text(
            'indentWidth = 4\n', encoding="utf-8"
        )
        (self.root / "apps/desktop/build.cj").write_text("func build() {}\n", encoding="utf-8")
        (self.root / "apps/desktop/src/app/a.cj").write_text("func a() {}\n", encoding="utf-8")
        self.control = base / "control"
        self.control.mkdir()
        self.dirty = self.control / "dirty.txt"
        self.dirty.write_text("", encoding="utf-8")

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _env(self) -> dict[str, str]:
        env = os.environ.copy()
        env["PATH"] = str(self.bin) + os.pathsep + env.get("PATH", "")
        env["FAKE_FORMAT_CONTROL"] = str(self.dirty)
        env["FAKE_LINT_PER_FILE"] = "1"
        return env

    def _run(self, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            [sys.executable, "tools/check-lint.py", *args],
            cwd=self.root,
            capture_output=True,
            text=True,
            env=self._env(),
            check=False,
        )

    def _git(self, *args: str) -> None:
        subprocess.run(["git", "-C", str(self.root), *args], check=True, capture_output=True)

    def _write_baseline_and_commit(self) -> None:
        proc = self._run("--write-baseline")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self._git("init", "-q")
        self._git("config", "user.email", "test@example.com")
        self._git("config", "user.name", "test")
        self._git("add", "-A")
        self._git("commit", "-qm", "base")

    def test_flat_run_produces_reports(self):
        self._write_baseline_and_commit()
        proc = self._run("--report-dir", "out")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        for name in ("lint-report.json", "cjfmt.diff", "cjlint.json", "summary.md"):
            self.assertTrue((self.root / "out" / name).is_file(), name)
        report = json.loads((self.root / "out" / "lint-report.json").read_text(encoding="utf-8"))
        self.assertEqual(report["status"], "passed")
        self.assertEqual(report["toolchain"]["cjfmt"], "1.2.0")

    def test_new_file_violation_fails(self):
        self._write_baseline_and_commit()
        new_file = self.root / "apps/desktop/src/app/new.cj"
        new_file.write_text("func newFunc() {}\n", encoding="utf-8")
        self.dirty.write_text("apps/desktop/src/app/new.cj\n", encoding="utf-8")
        self._git("add", "-A")
        self._git("commit", "-qm", "new")
        proc = self._run("--base", "HEAD~1", "--report-dir", "out")
        self.assertEqual(proc.returncode, 1, proc.stdout + proc.stderr)
        report = json.loads((self.root / "out" / "lint-report.json").read_text(encoding="utf-8"))
        kinds = {violation["kind"] for violation in report["violations"]}
        self.assertIn("new_file_lint", kinds)
        self.assertIn("new_file_format", kinds)
        self.assertIn("FAILED", (self.root / "out" / "summary.md").read_text(encoding="utf-8"))

    def test_existing_package_regression_is_advisory(self):
        self._write_baseline_and_commit()
        self.dirty.write_text("apps/desktop/src/app/a.cj\napps/desktop/build.cj\n", encoding="utf-8")
        proc = self._run("--report-dir", "out")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        report = json.loads((self.root / "out" / "lint-report.json").read_text(encoding="utf-8"))
        self.assertEqual(report["violations"], [])
        self.assertTrue(any("高于 baseline" in note for note in report["notes"]))

    def test_version_mismatch_is_config_error(self):
        self._write_baseline_and_commit()
        baseline = self.root / "tools" / "lint-baseline.toml"
        baseline.write_text(
            baseline.read_text(encoding="utf-8").replace('toolchain = "1.2.0"', 'toolchain = "9.9.9"'),
            encoding="utf-8",
        )
        proc = self._run("--report-dir", "out")
        self.assertEqual(proc.returncode, 2, proc.stdout + proc.stderr)
        report = json.loads((self.root / "out" / "lint-report.json").read_text(encoding="utf-8"))
        self.assertEqual(report["status"], "config_error")

    def test_write_baseline_then_check_passes(self):
        self.dirty.write_text("apps/desktop/src/app/a.cj\n", encoding="utf-8")
        proc = self._run("--write-baseline")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        payload = tomllib.loads(
            (self.root / "tools" / "lint-baseline.toml").read_text(encoding="utf-8")
        )
        self.assertEqual(payload["packages"]["apps/desktop/src/app"]["format"], 1)
        self.assertEqual(payload["packages"]["apps/desktop/src/app"]["lint"], 1)
        proc = self._run("--report-dir", "out")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)


class WorkflowContractTests(unittest.TestCase):
    def setUp(self) -> None:
        self.text = BUILD_YAML.read_text(encoding="utf-8")
        self.block = job_block(self.text, "client-next-test")

    def test_lint_runs_in_sdk_job_after_sdk_install(self):
        self.assertIn("python3 tools/check-lint.py", self.block)
        self.assertIn("--report-dir target/lint", self.block)
        self.assertLess(
            self.block.index("setup-cangjie-toolchain.sh"),
            self.block.index("tools/check-lint.py"),
            "lint 必须在 SDK 安装之后",
        )

    def test_lint_report_is_uploaded_and_summarized_always(self):
        self.assertIn("upload-artifact.sh lint-report", self.block)
        self.assertIn("target/lint/", self.block)
        self.assertIn("target/lint/summary.md", self.block)
        self.assertIn("if: always()", self.block)

    def test_lint_failure_blocks_summary_marker(self):
        # lint 步骤在 mark 之前；失败时 mark 不执行，ci-summary 判 failed。
        self.assertLess(
            self.block.index("tools/check-lint.py"),
            self.block.index("touch target/test-results/.ci-client-next-test-ok"),
        )


class AlignmentTests(unittest.TestCase):
    def test_scope_matches_github_quality_job(self):
        github = GITHUB_CLIENT.read_text(encoding="utf-8")
        self.assertIn("cjfmt -d", github)
        self.assertIn(f"-c {check_lint.FORMAT_CONFIG}", github)
        self.assertIn(f"cjlint -f {check_lint.LINT_PATHS[0]} -r json", github)
        self.assertEqual(
            check_lint.FORMAT_PATHS, ("apps/desktop/src", "apps/desktop/build.cj")
        )

    def test_toolchain_version_aligned_everywhere(self):
        github = GITHUB_CLIENT.read_text(encoding="utf-8")
        self.assertIn(
            "version: 1.3.0-alpha.20261226001009", github, "GitHub 桌面 quality job 版本"
        )
        versions = tomllib.loads(VERSIONS.read_text(encoding="utf-8"))
        desktop = versions["cangjie"]["desktop"]
        baseline = tomllib.loads(BASELINE.read_text(encoding="utf-8"))
        self.assertEqual(desktop, "1.3.0")
        self.assertEqual(baseline["toolchain"], desktop)

    def test_baseline_is_committed_and_package_scoped(self):
        self.assertTrue(BASELINE.is_file(), "tools/lint-baseline.toml 必须入库")
        baseline = tomllib.loads(BASELINE.read_text(encoding="utf-8"))
        packages = baseline["packages"]
        self.assertGreaterEqual(len(packages), 7)
        for package, counts in packages.items():
            self.assertTrue(package.startswith("apps/desktop"), package)
            self.assertGreaterEqual(counts["format"], 0)
            self.assertGreaterEqual(counts["lint"], 0)
        self.assertGreater(sum(counts["lint"] for counts in packages.values()), 0)
        self.assertGreater(sum(counts["format"] for counts in packages.values()), 0)


if __name__ == "__main__":
    unittest.main()
