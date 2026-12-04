"""GitHub Actions 长期红点的静态回归测试（2026-12-04 逐条核验 job 日志后修复）。

四条契约：
1. Client CI 的 nightly 发布重试必须能翻案：首次发布 ``continue-on-error`` + ``id``，
   重试按 ``steps.<id>.outcome`` 触发。否则重试成功 job 仍因首次失败而红
   （2026-12-01/02 定时 run 实测：首次 "Too many retries."、重试成功、job failure）。
2. Client Next CI 的 build-test 不得用 ``${{ github.workspace }}`` 推导原生库路径：
   容器内工作目录是 ``/__w/<owner>/<repo>``，该表达式仍是宿主路径，运行时 loader
   找不到 liblwp_native.so（lwindow 的 cjpm test exit 127）。必须由 checkout 之后的
   步骤按 ``$PWD`` 写入 ``GITHUB_ENV``。
3. ``packages/lwindow`` 的 Linux link-option 必须带 ``-rpath``：liblwp_native.so /
   liblgpu_native.so 是包内构建产物，只靠 ``-L`` 只能满足链接期。
4. ``apps/desktop/build.cj`` 的 ``buildLwpNative`` 必须同时有 Windows 与非 Windows
   变体：``main()`` 无条件调用它，缺一个就在 Windows 上报 undeclared identifier。

运行：python3 -m unittest tests.test_github_ci_red_spots -v
只用标准库，可在沙箱与 CI 直接运行。
"""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
CLIENT = ROOT / ".github" / "workflows" / "client.yml"
CLIENT_NEXT = ROOT / ".github" / "workflows" / "client-next.yml"
LWINDOW = ROOT / "packages" / "lwindow" / "cjpm.toml"
DESKTOP_BUILD = ROOT / "apps" / "desktop" / "build.cj"


def step_block(text: str, step_name: str) -> str:
    """返回指定 step 的原文块（到下一个同级 ``- name:`` 为止）。"""
    match = re.search(rf"^      - name: {re.escape(step_name)}$", text, re.M)
    if match is None:
        raise AssertionError(f"缺少 step: {step_name}")
    following = re.search(r"^      - name: ", text[match.end() :], re.M)
    end = match.end() + following.start() if following else len(text)
    return text[match.start() : end]


class ClientNightlyReleaseRetryTests(unittest.TestCase):
    """`.github/workflows/client.yml`：重试成功必须让 job 变绿。"""

    def setUp(self):
        self.assertTrue(CLIENT.is_file(), f"缺少 {CLIENT}")
        self.text = CLIENT.read_text(encoding="utf-8")

    def test_first_publish_is_continue_on_error_with_id(self):
        block = step_block(self.text, "Publish to nightly release")
        self.assertIn("id: publish-nightly", block)
        self.assertIn("continue-on-error: true", block)

    def test_retry_triggers_on_step_outcome_not_job_failure(self):
        block = step_block(self.text, "Publish to nightly release (retry once)")
        condition = re.search(r"^\s*if: (.+)$", block, re.M)
        self.assertIsNotNone(condition, "重试步骤必须有 if 条件")
        # 只看生效的 if 行：注释里会解释为什么不能用 failure()。
        self.assertIn("steps.publish-nightly.outcome == 'failure'", condition.group(1))
        # continue-on-error 之后 job 状态不再变红，failure() 不会触发。
        self.assertNotIn("failure()", condition.group(1))

    def test_both_publish_steps_stay_schedule_or_dispatch_only(self):
        for name in ("Publish to nightly release", "Publish to nightly release (retry once)"):
            block = step_block(self.text, name)
            self.assertIn("github.event_name == 'schedule'", block)
            self.assertIn("github.event_name == 'workflow_dispatch'", block)


class ClientNextNativeLibPathTests(unittest.TestCase):
    """`.github/workflows/client-next.yml`：原生库路径必须按容器内 $PWD 推导。"""

    def setUp(self):
        self.assertTrue(CLIENT_NEXT.is_file(), f"缺少 {CLIENT_NEXT}")
        self.text = CLIENT_NEXT.read_text(encoding="utf-8")
        self.job = self.text.split("\n  build-test:", 1)[1].split("\n  windows-build:", 1)[0]

    def test_job_env_has_no_workspace_derived_native_paths(self):
        env_block = self.job.split("    env:", 1)[1].split("    steps:", 1)[0]
        # 只看生效行：注释里会解释为什么不能用 ${{ github.workspace }}。
        effective = "\n".join(
            line
            for line in env_block.splitlines()
            if line.strip() and not line.strip().startswith("#")
        )
        self.assertNotIn("github.workspace", effective)
        self.assertNotIn("LWP_LIB_DIR:", effective)
        self.assertNotIn("LD_LIBRARY_PATH:", effective)

    def test_export_step_writes_pwd_based_paths_to_github_env(self):
        block = step_block(self.job, "Export native library paths (in-container)")
        for var in ("LWP_LIB_DIR", "LGPU_LIB_DIR", "LD_LIBRARY_PATH"):
            self.assertRegex(block, rf'echo "{var}=.*\$PWD')
        self.assertIn('>> "$GITHUB_ENV"', block)

    def test_export_step_runs_after_checkout_before_cangjie_setup(self):
        export_at = self.job.index("- name: Export native library paths (in-container)")
        self.assertLess(self.job.index("- name: Check out repository"), export_at)
        self.assertLess(export_at, self.job.index("- name: Set up Cangjie"))


class LwindowRpathTests(unittest.TestCase):
    """`packages/lwindow/cjpm.toml`：包内原生库必须能运行时加载。"""

    def test_linux_link_option_has_rpath_for_in_tree_native_libs(self):
        text = LWINDOW.read_text(encoding="utf-8")
        options = re.findall(r'^link-option = "(.+)"$', text, re.M)
        self.assertEqual(len(options), 1, "lwindow 应只有 Linux target 一条 link-option")
        self.assertIn("-rpath ${LWP_LIB_DIR}", options[0])
        self.assertIn("-rpath ${LGPU_LIB_DIR}", options[0])


class DesktopBuildScriptPlatformVariantTests(unittest.TestCase):
    """`apps/desktop/build.cj`：main() 无条件调用的构建函数必须两个平台变体齐全。"""

    def setUp(self):
        self.assertTrue(DESKTOP_BUILD.is_file(), f"缺少 {DESKTOP_BUILD}")
        self.text = DESKTOP_BUILD.read_text(encoding="utf-8")

    def test_native_builders_have_both_platform_variants(self):
        variants: dict[str, set[str]] = {}
        for operator, func in re.findall(
            r'^@When\[os (==|!=) "Windows"\]\nprivate func (\w+)\(', self.text, re.M
        ):
            variants.setdefault(func, set()).add(operator)
        for func in (
            "buildLwpNative",
            "buildFontkitNative",
            "buildWebviewNative",
            "buildSubtitleNative",
        ):
            self.assertIn(func, variants, f"{func} 缺少 @When 平台变体")
            self.assertEqual(
                variants[func],
                {"==", "!="},
                f"{func} 必须同时有 Windows 与非 Windows 变体（main() 无条件调用）",
            )

    def test_main_calls_lwp_native_builder_unconditionally(self):
        self.assertRegex(self.text, r"let lwpExitCode = buildLwpNative\(\)")


if __name__ == "__main__":
    unittest.main()
