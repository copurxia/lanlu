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
WORKFLOWS = sorted(GITEA.glob("*.yaml"))
BANNED_ACTIONS = (
    "actions/upload-artifact",
    "actions/download-artifact",
    "Zxilly/setup-cangjie",
    "actions/setup-node",
    "actions/setup-python",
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
        ):
            path = ROOT / rel
            self.assertTrue(path.is_file(), f"缺少 {rel}")
            self._assert_bash_n_ok(path)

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

    def test_upload_script_uses_instance_packages_api(self):
        text = (ROOT / "scripts" / "upload-artifact.sh").read_text(encoding="utf-8")
        self.assertIn("/api/packages/", text)
        self.assertIn("ARTIFACT_TOKEN", text)
        self.assertIn("CLONE_TOKEN", text)

    def test_cangjie_script_uses_repo_vars_and_action_compatible_env(self):
        text = (ROOT / "scripts" / "setup-cangjie-toolchain.sh").read_text(
            encoding="utf-8"
        )
        self.assertIn("CANGJIE_URL", text)
        self.assertIn("STDx_URL", text)
        self.assertIn("CANGJIE_STDX_PATH_STATIC", text)
        self.assertIn("GITHUB_PATH", text)


class WorkflowDomesticTests(unittest.TestCase):
    def test_npmmirror_used_for_node_and_pnpm(self):
        ext = (GITEA / "extension.yaml").read_text(encoding="utf-8")
        build = (GITEA / "build.yaml").read_text(encoding="utf-8")
        self.assertIn("npmmirror.com/mirrors/node/", ext)
        self.assertIn("npmmirror.com/mirrors/node/", build)
        self.assertIn("registry.npmmirror.com", ext)
        self.assertIn("COREPACK_NPM_REGISTRY", build)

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
