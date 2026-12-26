"""真实仓库包图上的 affected 闭包回归（issue #23）。

与 ``test_plan.py`` 的合成仓不同，本测试直接读取仓库里的 cjpm/Cargo/package.json，
锁定 §5.2 列出的 10 个"曾漏包"：改动它们必须产生非空受影响计划，并落到一个
CI 分组（desktop / build / wayland / guards）；docs-only 改动必须保持空计划。

运行：python3 -m unittest tools.xtask.tests.test_real_repo_closure -v
"""

from __future__ import annotations

import unittest
from pathlib import Path

from tools.xtask.affected import affected, ci_groups
from tools.xtask.graph import PackageGraph, build_graph

ROOT = Path(__file__).resolve().parents[3]

# 曾漏包的占位文件 → (必须命中的目标, 必须为 true 的 CI 分组)
MISSED_PACKAGES = {
    "packages/lbase/src/canvas.cj": ({"lbase"}, {"desktop"}),
    "packages/cangjie-gui/src/cui.cj": ({"cui"}, {"desktop"}),
    "packages/cangjie-kittest/src/harness.cj": ({"cui_kittest"}, {"desktop"}),
    "packages/lcodec/src/decode.cj": ({"lcodec"}, {"desktop", "build"}),
    "packages/lwindow/src/events.cj": ({"lwindow"}, {"desktop"}),
    "packages/lwp/src/lwp.cj": ({"lwp"}, {"desktop"}),
    "packages/lgpu/src/lgpu.cj": ({"lgpu"}, {"desktop"}),
    "packages/portcheck/src/portcheck.cj": ({"portcheck"}, {"desktop"}),
    "packages/lplatform-ohos/selftest/run-tests.sh": ({"lplatform-ohos"}, {"guards"}),
    "packages/lplatform-wayland/src/lib.rs": ({"lanlu-platform-wayland"}, {"wayland"}),
    "packages/lpack-ohos/src/main.cj": ({"ohos"}, {"guards"}),
    "packages/sdl_stub_ffi/src/sdl_stub_ffi.cj": ({"sdl_stub_ffi"}, {"desktop"}),
}

# 依赖闭包必须继续向上传播（lbase 等不能只触发自己）。
DOWNSTREAM = {
    "packages/lbase/src/canvas.cj": {"lanlu_client_next"},
    "packages/cangjie-gui/src/cui.cj": {"lanlu_client_next"},
    "packages/cangjie-kittest/src/harness.cj": {"lanlu_client_next"},
    "packages/lcodec/src/decode.cj": {"lanlu_client_next"},
    "packages/lwindow/src/events.cj": {"lanlu_client_next"},
    "packages/lwp/src/lwp.cj": {"lanlu_client_next"},
    "packages/lgpu/src/lgpu.cj": {"lanlu_client_next"},
    "packages/portcheck/src/portcheck.cj": {"lanlu_client_next"},
    "packages/sdl_stub_ffi/src/sdl_stub_ffi.cj": {"lanlu_client_next"},
}


class RealRepoClosureTests(unittest.TestCase):
    graph: PackageGraph

    @classmethod
    def setUpClass(cls) -> None:
        cls.graph = build_graph(ROOT)

    def _selected(self, path: str):
        return affected(self.graph, [path])

    def test_missed_package_paths_exist(self) -> None:
        for path in MISSED_PACKAGES:
            with self.subTest(path=path):
                self.assertTrue((ROOT / path).is_file(), f"缺少占位文件 {path}")

    def test_each_missed_package_has_affected_target_and_ci_group(self) -> None:
        for path, (expected_ids, expected_groups) in MISSED_PACKAGES.items():
            with self.subTest(path=path):
                selected = self._selected(path)
                ids = {target.id for target in selected}
                self.assertTrue(expected_ids.issubset(ids), f"{path} -> {sorted(ids)}")
                groups = ci_groups(selected)
                for group in expected_groups:
                    self.assertTrue(groups[group], f"{path} 未触发 CI 分组 {group}: {groups}")

    def test_dependency_closure_reaches_desktop_client(self) -> None:
        for path, expected in DOWNSTREAM.items():
            with self.subTest(path=path):
                ids = {target.id for target in self._selected(path)}
                self.assertTrue(expected.issubset(ids), f"{path} -> {sorted(ids)}")

    def test_docs_only_change_yields_empty_plan(self) -> None:
        selected = affected(
            self.graph,
            ["docs/testing-roadmap.md", "docs/issues/23/requirements.md"],
        )
        self.assertEqual([], selected)
        self.assertFalse(any(ci_groups(selected).values()))

    def test_config_change_falls_back_to_every_target(self) -> None:
        selected = affected(self.graph, [".gitea/workflows/build.yaml"])
        self.assertEqual(set(self.graph.targets), {target.id for target in selected})
        self.assertTrue(all(ci_groups(selected).values()))

    def test_web_change_does_not_trigger_server_or_desktop(self) -> None:
        selected = self._selected("apps/web/package.json")
        ids = {target.id for target in selected}
        self.assertIn("web:frontend", ids)
        groups = ci_groups(selected)
        self.assertTrue(groups["web"])
        self.assertTrue(groups["build"])
        self.assertFalse(groups["server"])
        self.assertFalse(groups["desktop"])
        self.assertFalse(groups["orm"])

    def test_mobile_change_is_isolated(self) -> None:
        selected = self._selected("apps/mobile/package.json")
        ids = {target.id for target in selected}
        self.assertEqual({"mobile:client"}, ids)
        groups = ci_groups(selected)
        self.assertTrue(groups["mobile"])
        self.assertFalse(groups["build"])
        self.assertFalse(groups["desktop"])


if __name__ == "__main__":
    unittest.main()
