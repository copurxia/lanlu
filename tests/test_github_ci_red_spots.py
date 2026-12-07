"""GitHub Actions / Gitea Actions 长期红点的静态回归测试（2026-12-04、12-05 逐条核验 job 日志后修复）。

八条契约：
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
5. ``apps/desktop/build.cj`` 的 Windows 版 ``buildSubtitleNative`` 编译 ass 桥时必须带
   freetype 的 ``-I``：MSYS2 UCRT64 把头装在 ``<prefix>/include/freetype2``，不带 ``-I``
   会报 "ft2build.h: No such file or directory"（GitHub run 47385264269 第 12 步实测）。
6. ``packages/lwindow`` 的录制/回放用例不得写死开发者本机路径 ``/workspace/lanlu/tmp/lwpt``：
   CI 里该目录不存在，native ``fopen`` 失败会让 ``traceOpen`` 返回 false，两个用例被误判为红
   （GitHub run 47385264269 第 18 步实测）。
7. ``scripts/setup-cangjie-toolchain.sh`` 必须同时导出 ``<sdk>/bin`` 与 ``<sdk>/tools/bin``：
   ``cjpm`` 在 ``tools/bin``，只导出 ``bin`` 会让 Gitea 的 orm-test / server-test 报
   "cjpm: command not found"（exit 127，Gitea run 3167/3169 实测）。
8. ``packages/libass_ffi/build.cj`` 的 Windows ``compileBridge`` 同样必须带 freetype 的
   ``-I``（包级 pre-build 与 apps/desktop 是两条独立编译路径）；Client Next CI 的
   headless snapshot smoke 在无壳环境必失败（P5 渲染迁移遗留，见 workflow 注释），
   必须保持 ``continue-on-error: true`` 直到 lgpu 离屏渲染落地。
   （GitHub run 47446736252 第 12/23 步实测。）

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
LWINDOW_SRC = ROOT / "packages" / "lwindow" / "src"
DESKTOP_BUILD = ROOT / "apps" / "desktop" / "build.cj"
ASS_FFI_BUILD = ROOT / "packages" / "libass_ffi" / "build.cj"
TOOLCHAIN_SCRIPT = ROOT / "scripts" / "setup-cangjie-toolchain.sh"


def step_block(text: str, step_name: str) -> str:
    """返回指定 step 的原文块（到下一个同级 ``- name:`` 为止）。"""
    match = re.search(rf"^      - name: {re.escape(step_name)}$", text, re.M)
    if match is None:
        raise AssertionError(f"缺少 step: {step_name}")
    following = re.search(r"^      - name: ", text[match.end() :], re.M)
    end = match.end() + following.start() if following else len(text)
    return text[match.start() : end]


def when_block(text: str, operator: str, func: str) -> str:
    """返回带指定 ``@When`` 平台注解的函数原文块。"""
    marker = f'@When[os {operator} "Windows"]\nprivate func {func}('
    start = text.find(marker)
    if start < 0:
        raise AssertionError(f'缺少 @When[os {operator} "Windows"] 的 {func}')
    end = text.find("\n@When[", start)
    return text[start : end if end > 0 else len(text)]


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


class WindowsFreetypeIncludeTests(unittest.TestCase):
    """`apps/desktop/build.cj`：Windows 版 ass 桥编译必须带 freetype 的 -I。"""

    def setUp(self):
        self.assertTrue(DESKTOP_BUILD.is_file(), f"缺少 {DESKTOP_BUILD}")
        self.text = DESKTOP_BUILD.read_text(encoding="utf-8")

    def test_windows_variant_of_freetype_cflags_exists(self):
        block = when_block(self.text, "==", "freetypeCflags")
        self.assertIn("Array<String>", block)

    def test_windows_variant_derives_include_dir_from_msys2_prefix(self):
        block = when_block(self.text, "==", "freetypeCflags")
        self.assertIn("MINGW_FREETYPE_INCLUDE_DIR", block)
        self.assertIn("MINGW_LIBRARY_PATH", block)
        self.assertIn("/include/freetype2", block)

    def test_windows_subtitle_builder_passes_freetype_cflags_to_ass_bridge(self):
        block = when_block(self.text, "==", "buildSubtitleNative")
        self.assertIn("freetypeCflags()", block)
        self.assertIn("lanlu_ass_bridge.c", block)

    def test_non_windows_variant_still_uses_pkg_config(self):
        block = when_block(self.text, "!=", "freetypeCflags")
        self.assertIn("pkg-config", block)


class AssFfiBuildScriptTests(unittest.TestCase):
    """`packages/libass_ffi/build.cj`：包级 pre-build 的 Windows 变体同样要带 freetype -I。"""

    def setUp(self):
        self.assertTrue(ASS_FFI_BUILD.is_file(), f"缺少 {ASS_FFI_BUILD}")
        self.text = ASS_FFI_BUILD.read_text(encoding="utf-8")

    def test_windows_freetype_cflags_variant_exists(self):
        block = when_block(self.text, "==", "freetypeCflags")
        self.assertIn("MINGW_LIBRARY_PATH", block)
        self.assertIn("/include/freetype2", block)

    def test_windows_compile_bridge_passes_freetype_cflags(self):
        block = when_block(self.text, "==", "compileBridge")
        self.assertIn("freetypeCflags()", block)
        self.assertIn("SOURCE", block)

    def test_both_compile_bridge_variants_exist(self):
        self.assertIn('@When[os == "Windows"]', self.text)
        self.assertIn('@When[os != "Windows"]', self.text)


class SnapshotSmokeAdvisoryTests(unittest.TestCase):
    """Client Next CI 的 headless snapshot smoke 在无壳环境必失败，必须保持 advisory。"""

    def setUp(self):
        self.assertTrue(CLIENT_NEXT.is_file(), f"缺少 {CLIENT_NEXT}")
        text = CLIENT_NEXT.read_text(encoding="utf-8")
        self.block = step_block(text, "Run headless snapshot smoke test")

    def test_smoke_step_is_continue_on_error(self):
        self.assertIn("continue-on-error: true", self.block)

    def test_smoke_step_documents_p5_gap(self):
        # 注释必须说明这是 P5 渲染迁移遗留、离屏渲染落地前不能转正为门禁。
        self.assertIn("P5", self.block)
        self.assertIn("离屏", self.block)


class LwindowTracePathTests(unittest.TestCase):
    """`packages/lwindow`：录制/回放用例的落盘路径必须与本机布局无关。"""

    def test_no_hardcoded_developer_tmp_path_in_lwindow_sources(self):
        sources = sorted(LWINDOW_SRC.glob("*.cj"))
        self.assertTrue(sources, f"缺少 {LWINDOW_SRC} 下的源码")
        for path in sources:
            text = path.read_text(encoding="utf-8")
            for line in text.splitlines():
                if line.strip().startswith("//"):
                    continue  # 注释里可以解释历史路径
                self.assertNotIn(
                    "/workspace/lanlu/tmp",
                    line,
                    f"{path.name} 仍写死开发者本机路径：{line.strip()}",
                )

    def test_trace_helper_creates_its_directory(self):
        text = (LWINDOW_SRC / "backend_test.cj").read_text(encoding="utf-8")
        self.assertIn('LWP_TRACE_DIR = "target/lwpt"', text)
        self.assertIn("func lwpTracePath(", text)
        self.assertIn("Directory.create(dir, recursive: true)", text)

    def test_record_and_replay_cases_use_the_helper(self):
        backend = (LWINDOW_SRC / "backend_test.cj").read_text(encoding="utf-8")
        client = (LWINDOW_SRC / "window_client_test.cj").read_text(encoding="utf-8")
        self.assertIn('lwpTracePath("lwindow-replay.lwtrace")', backend)
        self.assertIn('lwpTracePath("replay-test.lwtrace")', client)


class CangjieToolchainPathTests(unittest.TestCase):
    """`scripts/setup-cangjie-toolchain.sh`：cjpm 在 tools/bin，不能只导出 bin。"""

    def setUp(self):
        self.assertTrue(TOOLCHAIN_SCRIPT.is_file(), f"缺少 {TOOLCHAIN_SCRIPT}")
        self.text = TOOLCHAIN_SCRIPT.read_text(encoding="utf-8")

    def test_exports_bin_and_tools_bin_to_github_path(self):
        # cjv 安装布局：cjc 在 <CANGJIE_HOME>/bin，cjpm/cjfmt/cjlint 在
        # <CANGJIE_HOME>/tools/bin（只导出 bin 会让后续 step 报 cjpm not found）。
        self.assertIn('echo "$CANGJIE_HOME/bin"', self.text)
        self.assertIn('echo "$CANGJIE_HOME/tools/bin"', self.text)
        self.assertIn('>> "$GITHUB_PATH"', self.text)


if __name__ == "__main__":
    unittest.main()
