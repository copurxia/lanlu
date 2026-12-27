"""CI 国内化静态回归测试（docs/ci-runner-china.md）。

.gitea 侧流水线不得再引用境外拉取的 action；境外下载一律走国内镜像或
本实例 API。本测试不依赖任何工具链，可在沙箱与 CI 直接运行。
运行：python3 -m unittest discover -s tests -v
"""

import pathlib
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
GITEA = ROOT / ".gitea" / "workflows"
CNB = ROOT / ".cnb.yml"
CANGJIE_NIGHTLY = "nightly-1.3.0-alpha.20261226001009"
CANGJIE_NIGHTLY_VERSION = "1.3.0-alpha.20261226001009"
# client.yml 曾因只 glob *.yaml 长期逃过本守卫（setup-node 等 4 类境外 action
# 遗留，run 1642 实测卡死 node 下载撞 job 超时）。.yaml 与 .yml 都纳入。
WORKFLOWS = sorted(list(GITEA.glob("*.yaml")) + list(GITEA.glob("*.yml")))
BANNED_ACTIONS = (
    "actions/upload-artifact",
    "actions/download-artifact",
    "Zxilly/setup-cangjie",
    "actions/setup-node",
    "actions/setup-python",
    # issue #22：setup-java 与 cache 同为境外 action 本体 + 境外 API，一并禁用
    "actions/setup-java",
    "actions/cache",
)


class GiteaWorkflowTests(unittest.TestCase):
    def test_no_overseas_actions(self):
        # 只看 uses: 行——注释里允许出现被替代 action 的名字（说明迁移原因）
        for wf in WORKFLOWS:
            with self.subTest(workflow=wf.name):
                for line in wf.read_text(encoding="utf-8").splitlines():
                    stripped = line.strip()
                    if not stripped.startswith("uses:"):
                        continue
                    for banned in BANNED_ACTIONS:
                        self.assertFalse(
                            stripped.startswith("uses: " + banned),
                            f"{wf.name} 仍引用境外 action: {stripped}",
                        )

    def test_remaining_uses_are_docker_only(self):
        # phase 2 迁移对象：docker/* action（见 docs/ci-runner-china.md）
        for wf in WORKFLOWS:
            with self.subTest(workflow=wf.name):
                for line in wf.read_text(encoding="utf-8").splitlines():
                    stripped = line.strip()
                    if stripped.startswith("uses:"):
                        self.assertTrue(
                            stripped.startswith("uses: docker/"),
                            f"{wf.name} 残留非 docker 的 uses: {stripped}",
                        )


class ScriptTests(unittest.TestCase):
    def _assert_bash_n_ok(self, path: pathlib.Path):
        proc = subprocess.run(["bash", "-n", str(path)], capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_scripts_exist_and_syntax_valid(self):
        for rel in (
            "scripts/upload-artifact.sh",
            "scripts/download-artifact.sh",
            "scripts/setup-cangjie-toolchain.sh",
            "scripts/setup-musl-toolchain.sh",
            "scripts/apt-prepare.sh",
            "scripts/ci-summary.sh",
        ):
            path = ROOT / rel
            self.assertTrue(path.is_file(), f"缺少 {rel}")
            self._assert_bash_n_ok(path)

    def test_apt_prepare_switches_mirror_on_failure(self):
        text = (ROOT / "scripts" / "apt-prepare.sh").read_text(encoding="utf-8")
        self.assertIn("Acquire::Retries", text)
        self.assertIn("mirrors.tuna.tsinghua.edu.cn", text)
        self.assertIn("ubuntu.sources", text, "需兼容 24.04+ deb822 格式")

    def test_toolchain_scripts_route_apt_through_prepare(self):
        for rel in ("scripts/setup-musl-toolchain.sh", "scripts/setup-cangjie-toolchain.sh"):
            text = (ROOT / rel).read_text(encoding="utf-8")
            self.assertIn("apt-prepare.sh", text, f"{rel} 的 apt 需走 apt-prepare.sh")

    def test_clone_steps_have_fetch_retry(self):
        for wf in GITEA.glob("*.yaml"):
            with self.subTest(workflow=wf.name):
                text = wf.read_text(encoding="utf-8")
                if "git_auth fetch -q --prune --force origin" in text:
                    self.assertIn("fetch_refs", text, f"{wf.name} 的 clone 需带重试")

    def test_container_image_overridable_by_repo_var(self):
        build = (GITEA / "build.yaml").read_text(encoding="utf-8")
        self.assertEqual(
            build.count("vars.CI_BUILD_CONTAINER_IMAGE"), 2,
            "两个 container job 都应支持 vars.CI_BUILD_CONTAINER_IMAGE 覆盖",
        )

    def test_musl_script_prefers_rsproxy_with_official_fallback(self):
        text = (ROOT / "scripts" / "setup-musl-toolchain.sh").read_text(encoding="utf-8")
        self.assertIn("https://rsproxy.cn/rustup-init.sh", text)
        self.assertIn("https://sh.rustup.rs", text)
        self.assertLess(
            text.index("rsproxy.cn/rustup-init.sh"),
            text.index("https://sh.rustup.rs"),
            "rsproxy 必须先于官方源尝试",
        )
        self.assertIn("rsproxy-sparse", text, "需要 crates.io 镜像配置")
        # 回归：PATH 注入必须先于 rustup 校验，否则刚装好的 rustup 被误判
        # 失败而重复走官方安装（run 1597 cli job 实测）
        self.assertLess(
            text.index('export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"\n  command -v rustup'),
            text.index("command -v rustup >/dev/null 2>&1 || official_install"),
        )

    def test_upload_script_prefers_native_artifacts_with_packages_fallback(self):
        # 首选原生 artifact 服务：run 级 ACTIONS_RUNTIME_TOKEN 不需要任何 secret，
        # 也绕开自动 token 没有 package 写权限的限制（forgejo/forgejo#3571）。
        text = (ROOT / "scripts" / "upload-artifact.sh").read_text(encoding="utf-8")
        self.assertIn("ACTIONS_RUNTIME_TOKEN", text)
        self.assertIn("/api/actions_pipeline", text)
        # 回退通道必须保留：老 runner / 非 Actions 环境下仍要能工作。
        self.assertIn("/api/packages/", text)
        self.assertIn("ARTIFACT_TOKEN", text)
        self.assertIn("CLONE_TOKEN", text)

    def test_download_script_mirrors_upload_backends(self):
        text = (ROOT / "scripts" / "download-artifact.sh").read_text(encoding="utf-8")
        self.assertIn("ACTIONS_RUNTIME_TOKEN", text)
        self.assertIn("/api/actions_pipeline", text)
        self.assertIn("/api/packages/", text)

    def test_cangjie_script_uses_cjv_pinned_version_and_action_compatible_env(self):
        text = (ROOT / "scripts" / "setup-cangjie-toolchain.sh").read_text(
            encoding="utf-8"
        )
        # 版本固定进仓库根的 cangjie-sdk.toml，不再依赖 owner 才能改的仓库变量。
        self.assertIn("cangjie-sdk.toml", text)
        self.assertIn("cjv install", text)
        self.assertIn("--mirror", text, "国内 runner 优先 GitCode 镜像")
        self.assertIn("CJV_VERSION", text, "cjv 本体版本需固定")
        self.assertIn("CANGJIE_STDX_PATH_STATIC", text)
        self.assertIn("GITHUB_PATH", text)
        self.assertNotIn("$CANGJIE_URL", text, "不应再引用 vars.CANGJIE_URL")
        sdk = (ROOT / "cangjie-sdk.toml").read_text(encoding="utf-8")
        self.assertIn(f'channel = "{CANGJIE_NIGHTLY}"', sdk)
        self.assertIn('components = ["stdx"]', sdk)


class CnbCangjieToolchainTests(unittest.TestCase):
    """CNB 与 Gitea/GitHub 一样走 cjv + cangjie-sdk.toml，不再 import envs.yml。"""

    def setUp(self):
        self.text = CNB.read_text(encoding="utf-8")

    def test_uses_cjv_pinned_toolchain_without_envs_import(self):
        self.assertNotIn("imports:", self.text)
        self.assertNotIn("envs.yml", self.text)
        self.assertNotIn("CANGJIE_URL", self.text)
        self.assertNotIn("STDX_URL", self.text)
        self.assertIn("bash scripts/setup-cangjie-toolchain.sh", self.text)
        self.assertIn("cangjie-sdk.toml", self.text)

    def test_build_stage_rehydrates_cjv_environment(self):
        self.assertIn('eval "$(cjv envsetup)"', self.text)
        self.assertIn('CANGJIE_STDX_PATH="$CANGJIE_STDX_PATH_STATIC/stdx"', self.text)
        self.assertNotIn("source ./cangjie/envsetup.sh", self.text)
        self.assertNotIn("$PWD/stdx/linux_x86_64_cjnative/static/stdx", self.text)

    def test_update_and_build_share_single_13_toolchain(self):
        self.assertNotIn("CNB_CANGJIE_TOOLCHAIN", self.text)
        self.assertNotIn("cjv envsetup +", self.text)
        self.assertIn('eval "$(cjv envsetup)"', self.text)
        self.assertLess(
            self.text.index('eval "$(cjv envsetup)"'),
            self.text.index("cjpm update"),
            "应先加载固定 1.3 环境再执行 update",
        )
        self.assertLess(
            self.text.index("cjpm update"),
            self.text.index("cjpm build -V"),
        )


class Cangjie13WorkflowTests(unittest.TestCase):
    def test_all_ci_use_pinned_13_nightly(self):
        sdk = (ROOT / "cangjie-sdk.toml").read_text(encoding="utf-8")
        self.assertIn(f'channel = "{CANGJIE_NIGHTLY}"', sdk)
        versions = (ROOT / "toolchain" / "versions.toml").read_text(encoding="utf-8")
        self.assertIn('server = "1.3.0"', versions)
        self.assertIn('desktop = "1.3.0"', versions)
        for rel in (
            ".github/workflows/build.yml",
            ".github/workflows/client-next.yml",
        ):
            text = (ROOT / rel).read_text(encoding="utf-8")
            with self.subTest(workflow=rel):
                self.assertIn("channel: nightly", text)
                self.assertIn(f"version: {CANGJIE_NIGHTLY_VERSION}", text.replace('"', ""))
                self.assertNotIn("channel: sts", text)
                self.assertNotIn("version: 1.2.0", text)
        gitea = (ROOT / ".gitea" / "workflows" / "build.yaml").read_text(encoding="utf-8")
        self.assertIn("bash scripts/setup-cangjie-toolchain.sh", gitea)

    def test_all_cjpm_locks_are_v1(self):
        proc = subprocess.run(
            ["git", "ls-files", "**/cjpm.lock"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
        locks = [line for line in proc.stdout.splitlines() if line]
        self.assertTrue(locks)
        for rel in locks:
            first = (ROOT / rel).read_text(encoding="utf-8").splitlines()[0]
            self.assertEqual(first, "version = 1", rel)


class WorkflowDomesticTests(unittest.TestCase):
    def test_npmmirror_used_for_node_and_pnpm(self):
        ext = (GITEA / "extension.yaml").read_text(encoding="utf-8")
        build = (GITEA / "build.yaml").read_text(encoding="utf-8")
        self.assertIn("npmmirror.com/mirrors/node/", ext)
        self.assertIn("npmmirror.com/mirrors/node/", build)
        self.assertIn("registry.npmmirror.com", ext)
        self.assertIn("npm_config_registry", build)
        # corepack prepare 会撞 npm 签名轮换（run 1598）——禁止实际调用，
        # 注释里解释原因不受影响
        self.assertNotIn("corepack prepare", ext)
        self.assertNotIn("corepack enable", ext)

    def test_artifact_sites_have_token_env(self):
        for wf in GITEA.glob("*.yaml"):
            with self.subTest(workflow=wf.name):
                text = wf.read_text(encoding="utf-8")
                if "scripts/upload-artifact.sh" in text:
                    self.assertIn("ARTIFACT_TOKEN", text, wf.name)
                if "scripts/download-artifact.sh" in text:
                    self.assertIn("ARTIFACT_TOKEN", text, wf.name)


if __name__ == "__main__":
    unittest.main()
