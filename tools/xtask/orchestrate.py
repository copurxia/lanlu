"""统一入口编排层（issue #32 / testing-roadmap §8.2）。

只做编排，不实现业务测试：每个子命令都封装「已存在的原生命令」，保持
§8.1 的边界——setup/build 归编排，doctor/contract/coverage 逻辑留在各自模块。

- setup：doctor + 各端包管理器安装 + 工具链缺失提示
- build <target>...：按 ecosystem 调原生构建（cjpm/npm/cargo）
- lint：仓库守卫脚本 + 桌面 cjfmt/cjlint + node 侧 eslint
- fmt --check：cjfmt 格式检查（桌面侧，与 check-lint.py 同源）
- bench：cjpm bench 基线包装（退化只报告不阻断，D-07）
- nightly：按 shard（层组）跑全量测试
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from dataclasses import replace
from pathlib import Path

from .affected import build_plan
from .context import find_root
from .errors import ConfigError
from .graph import build_graph

# §8.2：nightly 按 shard 运行。shard 即测试层组；命名与 roadmap §3 的 L0-L5 对齐。
NIGHTLY_SHARDS: dict[str, tuple[str, ...]] = {
    "fast": ("L0", "L1"),
    "full": ("L0", "L1", "L2", "L3", "L4", "L5"),
}

VALID_LAYERS = ("L0", "L1", "L2", "L3", "L4", "L5")


def _run(
    argv: list[str],
    cwd: Path,
    *,
    check: bool = True,
    timeout: int | None = None,
) -> subprocess.CompletedProcess:
    try:
        completed = subprocess.run(
            argv,
            cwd=str(cwd),
            check=False,
            timeout=timeout,
        )
    except FileNotFoundError as exc:
        # 可执行文件缺失（如未装 cjpm/cargo）：按失败处理并给出可读原因，
        # 而不是让 FileNotFoundError 直接炸出 traceback
        if check:
            raise ConfigError(f"executable not found: {argv[0]} ({exc})") from exc
        return subprocess.CompletedProcess(argv, 127, "", f"executable not found: {argv[0]}")
    if check and completed.returncode != 0:
        raise ConfigError(
            f"command failed ({completed.returncode}): {' '.join(argv)} (cwd={cwd})"
        )
    return completed


def _node_install(root: Path, rel: str, manager: str = "pnpm") -> bool:
    manifest = root / rel / "package.json"
    if not manifest.exists():
        return False
    if shutil.which(manager) is None:
        print(f"WARN  {manager} not found; skip install in {rel}")
        return False
    _run([manager, "install", "--frozen-lockfile"], root / rel)
    return True


def run_setup(root: Path, *, skip_install: bool = False) -> dict:
    """doctor + 各端依赖安装 + 工具链缺失提示。"""
    warnings: list[str] = []

    from .doctor import run_doctor

    doctor_code, doctor_payload = run_doctor(root)
    status = doctor_payload.get("status")
    if doctor_code != 0:
        warnings.append(f"doctor status={status}; see errors above")

    installed: list[str] = []
    if not skip_install:
        for rel in ("apps/web", "apps/extension", "apps/mobile"):
            if _node_install(root, rel):
                installed.append(rel)

    # 工具链缺失提示（不阻断：某些端可能不需要本机构建）
    for tool, hint in (
        ("cjc", "Cangjie compiler — see toolchain/versions.toml or https://cangjie.org"),
        ("cjpm", "Cangjie package manager (ships with cjc)"),
        ("cargo", "Rust toolchain (apps/mcp, packages/lplatform-wayland)"),
    ):
        if shutil.which(tool) is None:
            warnings.append(f"{tool} not found on PATH; {hint}")

    return {
        "status": "ok" if doctor_code == 0 and not warnings else "warning",
        "doctor": status,
        "installed": installed,
        "warnings": warnings,
    }


def run_build(root: Path, target_ids: list[str]) -> dict:
    """按 target 的 ecosystem 调原生构建命令。"""
    graph = build_graph(root)
    results = []
    for target_id in target_ids:
        target = graph.targets.get(target_id)
        if target is None:
            raise ConfigError(
                f"unknown target: {target_id}; known: {', '.join(sorted(graph.targets))}"
            )
        cwd = root if target.root == "." else root / target.root
        if target.ecosystem == "cjpm":
            argv = ["cjpm", "build"]
        elif target.ecosystem == "npm":
            argv = ["pnpm", "run", "build"]
        elif target.ecosystem == "cargo":
            argv = ["cargo", "build"]
        else:
            results.append({"id": target_id, "status": "skipped", "ecosystem": target.ecosystem})
            continue
        completed = _run(argv, cwd, check=False)
        results.append(
            {
                "id": target_id,
                "ecosystem": target.ecosystem,
                "argv": argv,
                "status": "ok" if completed.returncode == 0 else "failed",
                "exit_code": completed.returncode,
            }
        )
    failed = [item for item in results if item.get("status") == "failed"]
    return {
        "status": "failed" if failed else "ok",
        "results": results,
    }


def run_fmt_check(root: Path) -> dict:
    """cjfmt 格式检查（桌面侧与 check-lint.py 同源；--check 语义）。

    check-lint.py 产出 cjfmt.diff：非空即存在格式漂移。
    """
    script = root / "tools" / "check-lint.py"
    if not script.exists():
        raise ConfigError("tools/check-lint.py not found")
    report_dir = root / "target" / "lint"
    report_dir.mkdir(parents=True, exist_ok=True)
    _run(
        [sys.executable, str(script), "--report-dir", str(report_dir)],
        root,
        check=False,
    )
    diff_path = report_dir / "cjfmt.diff"
    drifted = diff_path.exists() and diff_path.stat().st_size > 0
    return {
        "status": "drifted" if drifted else "ok",
        "diff": str(diff_path) if drifted else None,
    }


def run_lint(root: Path) -> dict:
    """§8.2 just lint：仓库守卫 + 桌面 cjlint/cjfmt + node 侧 eslint。"""
    results: list[dict] = []

    guards = [
        "tools/check-deps.py",
        "tools/check-docs-consistency.py",
        "tools/check-server-package-layout.py",
        "tools/check-new-tests.py",
        "tools/check-platform-isolation.py",
    ]
    for script in guards:
        if not (root / script).exists():
            continue
        completed = _run([sys.executable, script], root, check=False)
        results.append({"id": script, "status": "ok" if completed.returncode == 0 else "failed"})

    fmt = run_fmt_check(root)
    # 存量格式漂移是 advisory（roadmap §9.3 Phase 1/2：新增文件违规才判红，
    # 由 check-lint.py 的退出码体现）；这里只记录，不计入失败
    results.append({"id": "cjfmt(check-lint.py)", "status": fmt["status"], "advisory": True})

    # 桌面 cjlint 已含在 check-lint.py 的报告里；这里跑一次拿退出码语义
    completed = _run([sys.executable, "tools/check-lint.py"], root, check=False)
    results.append(
        {"id": "cjlint(check-lint.py)", "status": "ok" if completed.returncode == 0 else "failed"}
    )

    import json as _json

    for rel in ("apps/web", "apps/extension"):
        manifest = root / rel / "package.json"
        if not manifest.exists() or shutil.which("pnpm") is None:
            continue
        scripts = (_json.loads(manifest.read_text(encoding="utf-8")).get("scripts") or {})
        if "lint" not in scripts:
            results.append({"id": f"{rel}:eslint", "status": "skipped"})
            continue
        completed = _run(["pnpm", "run", "lint"], root / rel, check=False)
        results.append(
            {"id": f"{rel}:eslint", "status": "ok" if completed.returncode == 0 else "failed"}
        )

    failed = [
        item
        for item in results
        if item["status"] == "failed" or (item["status"] == "drifted" and not item.get("advisory"))
    ]
    return {
        "status": "failed" if failed else "ok",
        "results": results,
    }


def run_bench(root: Path, *, baseline: Path | None, strict: bool = False) -> dict:
    """cjpm bench 包装（D-07：退化只报告不阻断）。

    仅对含 bench/ 目录的 cjpm 包执行；cjpm 不支持 bench 时记 warning 跳过。
    """
    graph = build_graph(root)
    results: list[dict] = []
    warnings: list[str] = []
    for target_id in sorted(graph.targets):
        target = graph.targets[target_id]
        if target.ecosystem != "cjpm":
            continue
        cwd = root if target.root == "." else root / target.root
        if not (cwd / "bench").exists():
            continue
        argv = ["cjpm", "bench"]
        if baseline is not None:
            argv += ["--baseline-path", str(baseline)]
        try:
            completed = _run(argv, cwd, check=False)
            results.append(
                {
                    "id": target_id,
                    "status": "ok" if completed.returncode == 0 else "failed",
                    "exit_code": completed.returncode,
                }
            )
        except FileNotFoundError:
            warnings.append(f"{target_id}: cjpm bench not supported by this toolchain; skipped")
    failed = [item for item in results if item.get("status") == "failed"]
    return {
        # 非 strict 下 bench 失败只报告（D-07 退化不阻断）
        "status": "failed" if (strict and failed) else "ok",
        "results": results,
        "warnings": warnings,
    }


def apply_layer_filter(graph, layers: tuple[str, ...]):
    """按层过滤 target 的 TestSpec；无剩余用例的 target 从计划中剔除。

    返回 (filtered_targets, dropped_ids)。层值即 TestSpec.layer（L0-L5）。
    """
    allowed = set(layers)
    filtered = []
    dropped = []
    for target in graph.targets.values():
        if not target.tests:
            continue
        kept = tuple(spec for spec in target.tests if spec.layer in allowed)
        if kept:
            filtered.append(replace(target, tests=kept))
        else:
            dropped.append(target.id)
    return sorted(filtered, key=lambda t: t.id), dropped


def run_nightly(root: Path, *, shard: str, timeout_each: str | None = None) -> dict:
    """按 shard（层组）跑全量测试；退出码与 summary 语义一致。"""
    from .report import summary_exit_code
    from .runner import execute_plan
    from .report import write_json_atomic

    layers = NIGHTLY_SHARDS.get(shard)
    if layers is None:
        raise ConfigError(
            f"unknown shard: {shard}; known: {', '.join(sorted(NIGHTLY_SHARDS))}"
        )
    graph = build_graph(root)
    selected, dropped = apply_layer_filter(graph, layers)
    plan = build_plan(graph, selected, changed=[], base=None, head=None, full=True)
    plan["nightly"] = {"shard": shard, "layers": list(layers), "dropped": dropped}
    summary = execute_plan(root, plan, timeout_override=timeout_each)
    write_json_atomic(root / "target/test-results/summary.json", summary)
    return {"summary": summary, "plan": plan, "exit_code": summary_exit_code(summary)}
