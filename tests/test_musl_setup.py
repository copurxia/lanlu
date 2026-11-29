"""Issue #18 静态回归测试：musl 工具链安装单一来源与文档指引。

本测试不依赖 rustup/cargo/cjc，可在沙箱与 CI 直接运行。
运行：python3 -m unittest discover -s tests -v
"""

import pathlib
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "setup-musl-toolchain.sh"
README = ROOT / "apps" / "mcp" / "README.md"
WORKFLOWS = (
    ROOT / ".gitea" / "workflows" / "cli.yaml",
    ROOT / ".gitea" / "workflows" / "build.yaml",
    ROOT / ".github" / "workflows" / "cli.yml",
    ROOT / ".github" / "workflows" / "build.yml",
)
# build.yaml 另有独立的 lgpu native Rust 步骤，其 rustup 引导不属于 musl 配方。
INSTALL_STEP = '      - name: Install musl toolchain\n        run: |\n          bash scripts/setup-musl-toolchain.sh\n'


class MuslSetupScriptTests(unittest.TestCase):
    def test_script_exists_and_syntax_valid(self):
        self.assertTrue(SCRIPT.is_file(), f"缺少 {SCRIPT}")
        proc = subprocess.run(
            ["bash", "-n", str(SCRIPT)], capture_output=True, text=True
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_script_installs_prerequisites_and_rustup(self):
        text = SCRIPT.read_text(encoding="utf-8")
        self.assertIn("musl-tools", text)
        self.assertIn("curl", text)
        self.assertIn("https://sh.rustup.rs", text)
        self.assertIn("--proto '=https' --tlsv1.2", text)
        self.assertIn('. "$HOME/.cargo/env"', text)
        self.assertIn("rustup target add x86_64-unknown-linux-musl", text)
        self.assertLess(
            text.index("https://sh.rustup.rs"),
            text.index("rustup target add x86_64-unknown-linux-musl"),
            "rustup 引导必须先于 target add",
        )

    def test_script_handles_missing_sudo(self):
        text = SCRIPT.read_text(encoding="utf-8")
        self.assertIn("command -v sudo", text)
        self.assertNotIn("\nsudo apt-get", text, "不能硬编码 sudo（root 容器无 sudo）")

    def test_script_fails_fast(self):
        text = SCRIPT.read_text(encoding="utf-8")
        self.assertIn("set -eux", text)


class WorkflowTests(unittest.TestCase):
    def test_install_steps_delegate_to_script(self):
        for wf in WORKFLOWS:
            with self.subTest(workflow=str(wf)):
                self.assertTrue(wf.is_file(), f"缺少 {wf}")
                text = wf.read_text(encoding="utf-8")
                self.assertIn(INSTALL_STEP, text, f"{wf} 的 musl 安装 step 未调用脚本")

    def test_build_steps_still_source_cargo_env(self):
        for wf in WORKFLOWS:
            with self.subTest(workflow=str(wf)):
                text = wf.read_text(encoding="utf-8")
                self.assertIn('. "$HOME/.cargo/env"', text)
                self.assertIn(
                    "CC_x86_64_unknown_linux_musl=musl-gcc",
                    text,
                )


class ReadmeTests(unittest.TestCase):
    def test_manual_setup_documented(self):
        text = README.read_text(encoding="utf-8")
        self.assertIn("手动搭建 musl 构建环境", text)
        self.assertIn("bash scripts/setup-musl-toolchain.sh", text)
        self.assertIn('source "$HOME/.cargo/env"', text)
        self.assertIn("musl-tools", text)
        self.assertIn("$HOME/.rustup", text)
        self.assertIn("CC_x86_64_unknown_linux_musl=musl-gcc", text)


if __name__ == "__main__":
    unittest.main()
