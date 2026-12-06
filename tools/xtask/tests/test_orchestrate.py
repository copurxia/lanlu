"""issue #32：统一入口（setup/build/lint/fmt/bench/nightly/--layer）的单元测试。

不依赖真实工具链：层过滤与 shard 校验是纯逻辑，直接断言；走 CLI 的用例按
main() 契约断言「返回码 + stderr」（main 捕获 XtaskError 不抛出）。
"""

from __future__ import annotations

import contextlib
import io
import json as jsonlib
import tempfile
import unittest
from pathlib import Path

from tools.xtask.cli import main
from tools.xtask.graph import TestSpec, Target, build_graph
from tools.xtask.orchestrate import (
    NIGHTLY_SHARDS,
    VALID_LAYERS,
    apply_layer_filter,
)


def _target(target_id: str, layers: tuple[str, ...]) -> Target:
    return Target(
        id=target_id,
        ecosystem="cjpm",
        root=target_id,
        package_name=target_id,
        owned_prefixes=(target_id,),
        tests=tuple(
            TestSpec(argv=("true",), cwd=".", timeout_s=1, layer=layer)
            for layer in layers
        ),
    )


class LayerFilterTests(unittest.TestCase):
    def test_apply_layer_filter_keeps_and_drops(self) -> None:
        graph = build_graph(Path("."))  # 过滤逻辑不读 targets 之外的字段
        graph.targets = {
            "a": _target("a", ("L0", "L1")),
            "b": _target("b", ("L2",)),
        }
        selected, dropped = apply_layer_filter(graph, ("L0",))
        self.assertEqual([t.id for t in selected], ["a"])
        # 只保留命中的用例
        self.assertEqual([spec.layer for spec in selected[0].tests], ["L0"])
        self.assertEqual(dropped, ["b"])

    def test_filter_without_tests_keeps_nothing(self) -> None:
        graph = build_graph(Path("."))
        graph.targets = {
            "empty": Target(
                id="empty",
                ecosystem="cjpm",
                root="empty",
                package_name="empty",
                owned_prefixes=("empty",),
                tests=(),
            ),
        }
        selected, dropped = apply_layer_filter(graph, ("L0", "L1"))
        self.assertEqual(selected, [])
        self.assertEqual(dropped, [])


class NightlyShardTests(unittest.TestCase):
    def test_shards_cover_all_layers(self) -> None:
        self.assertEqual(NIGHTLY_SHARDS["full"], VALID_LAYERS)
        self.assertTrue(set(NIGHTLY_SHARDS["fast"]).issubset(VALID_LAYERS))

    def test_unknown_shard_reports_error(self) -> None:
        # main() 捕获 XtaskError 返回非零码；不抛异常
        code = main(["nightly", "--shard", "nope"])
        self.assertNotEqual(code, 0)


class BuildValidationTests(unittest.TestCase):
    def test_unknown_target_reports_error(self) -> None:
        code = main(["build", "no_such_target_xyz"])
        self.assertNotEqual(code, 0)


class CliLayerFlagTests(unittest.TestCase):
    def test_unknown_layer_reports_error(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            code = main(["--root", tmp, "test", "--layer", "L9", "--dry-run"])
            self.assertNotEqual(code, 0)

    def test_layer_filter_visible_in_dry_run(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write(root, "apps/server/cjpm.toml", '[package]\nname = "lanlu"\n')
            self._write(root, "apps/server/src/lib_test.cj", "@Test\nfunc t() {}\n")
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = main(
                    [
                        "--root",
                        str(root),
                        "test",
                        "--package",
                        "lanlu",
                        "--layer",
                        "L1",
                        "--dry-run",
                        "--json",
                    ]
                )
            self.assertEqual(code, 0)
            plan = jsonlib.loads(buffer.getvalue())
            self.assertEqual(plan.get("layer_filter"), ["L1"])
            # L1 是默认层：服务端用例应保留
            self.assertTrue(any(t["id"] == "lanlu" for t in plan["targets"]))

    def test_layer_filter_drops_non_matching(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._write(root, "apps/server/cjpm.toml", '[package]\nname = "lanlu"\n')
            self._write(root, "apps/server/src/lib_test.cj", "@Test\nfunc t() {}\n")
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = main(
                    [
                        "--root",
                        str(root),
                        "test",
                        "--package",
                        "lanlu",
                        "--layer",
                        "L4",
                        "--dry-run",
                        "--json",
                    ]
                )
            self.assertEqual(code, 0)
            plan = jsonlib.loads(buffer.getvalue())
            self.assertEqual(plan.get("layer_filter"), ["L4"])
            # L1 用例被过滤掉后，该 target 不进入计划
            self.assertEqual([t["id"] for t in plan["targets"]], [])

    def _write(self, root: Path, rel: str, content: str) -> None:
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    unittest.main()
