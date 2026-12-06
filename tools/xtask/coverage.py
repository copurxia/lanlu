"""覆盖率采集（第一阶段：只采集报告，不做阻断门禁）。

roadmap §7.1：v1 按包执行，`cjpm test --coverage` 产出原始数据（不用
--parallel），`cjcov --root=./ --html-details -o html_output` 生成报告。
本模块按 cangjie 包逐个执行两步，尽力从输出解析总覆盖率（解析不到时置
null，绝不编造数字），写 `target/coverage/merged.json` 与 HTML。

- `--write-baseline` 把摘要固化到 `coverage/baseline.json`（默认路径，需人工
  提交入库），作为第二阶段 ratchet 的参照。
- `--ratchet` 对比当前与基线：百分比下降即 exit 1（第二阶段才接入 CI 门禁；
  基线缺失报 config_error，不静默通过）。
- 工具链缺失（cjpm/cjcov）按 runner 惯例记 config_error（exit 2），不当作通过。
"""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

from .errors import ConfigError
from .graph import _safe_id, build_graph
from .report import write_json_atomic
from .runner import parse_duration

DEFAULT_BASELINE = "coverage/baseline.json"

# cjcov 摘要输出格式未在文档锚定（SDK 未随沙箱安装），先按常见形态解析；
# 解析不到一律置 null，由 HTML 报告承载细节（决策 D-06：禁止拍脑袋数字）。
PERCENT_PATTERNS = (
    re.compile(r"total\s+coverage\s*[:=]\s*([0-9]+(?:\.[0-9]+)?)\s*%", re.IGNORECASE),
    re.compile(r"coverage\s+rate\s*[:=]\s*([0-9]+(?:\.[0-9]+)?)\s*%", re.IGNORECASE),
    re.compile(r"([0-9]+(?:\.[0-9]+)?)\s*%\s+(?:of\s+)?lines?\s+covered", re.IGNORECASE),
)


def extract_percent(text: str | None) -> float | None:
    if not text:
        return None
    for pattern in PERCENT_PATTERNS:
        match = pattern.search(text)
        if match:
            return float(match.group(1))
    return None


def compare_baseline(
    current: dict[str, Any], baseline: dict[str, Any]
) -> tuple[list[dict[str, Any]], list[str]]:
    """返回 (drops, notes)。drops 非空表示覆盖率相对基线下降，ratchet 应失败。"""
    baseline_pkgs = {
        str(pkg.get("id")): pkg
        for pkg in baseline.get("packages", [])
        if isinstance(pkg, dict) and pkg.get("id")
    }
    current_pkgs = {
        str(pkg.get("id")): pkg
        for pkg in current.get("packages", [])
        if isinstance(pkg, dict) and pkg.get("id")
    }
    drops: list[dict[str, Any]] = []
    notes: list[str] = []
    for package_id, base_pkg in baseline_pkgs.items():
        current_pkg = current_pkgs.get(package_id)
        if current_pkg is None:
            notes.append(f"{package_id}: 基线包本次未采集，ratchet 跳过")
            continue
        base_percent = base_pkg.get("percent")
        current_percent = current_pkg.get("percent")
        if base_percent is None:
            continue
        if current_percent is None:
            notes.append(
                f"{package_id}: 本次未解析出覆盖率（基线 {float(base_percent):.2f}%），ratchet 跳过"
            )
            continue
        if float(current_percent) + 1e-9 < float(base_percent):
            drops.append(
                {
                    "id": package_id,
                    "baseline": float(base_percent),
                    "current": float(current_percent),
                }
            )
    for package_id in sorted(set(current_pkgs) - set(baseline_pkgs)):
        notes.append(f"{package_id}: 基线外新包（第二阶段将要求新包必须有覆盖率数据）")
    return drops, notes


def _run(
    argv: list[str],
    cwd: Path,
    timeout_s: int,
    log_path: Path,
) -> tuple[str, str, int | None, str | None, dict[str, Any]]:
    """返回 (stdout, stderr, exit_code, failure_kind, failure_record)。"""
    failure: dict[str, Any] | None = None
    kind: str | None = None
    code: int | None = 0
    try:
        result = subprocess.run(
            argv, cwd=cwd, capture_output=True, text=True, timeout=timeout_s, check=False
        )
        stdout, stderr, code = result.stdout, result.stderr, result.returncode
    except FileNotFoundError as exc:
        stdout, stderr, code = "", "", None
        kind = "config"
        failure = {
            "kind": "config",
            "message": f"command not found: {exc.filename}",
            "file": None,
            "line": None,
        }
    except subprocess.TimeoutExpired as exc:
        stdout = exc.stdout or ""
        stderr = exc.stderr or ""
        if isinstance(stdout, bytes):
            stdout = stdout.decode(errors="replace")
        if isinstance(stderr, bytes):
            stderr = stderr.decode(errors="replace")
        code = None
        kind = "timeout"
        failure = {
            "kind": "timeout",
            "message": f"command timed out after {timeout_s}s",
            "file": None,
            "line": None,
        }
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_path.write_text(
        f"$ {' '.join(argv)}\n\nSTDOUT\n{stdout}\nSTDERR\n{stderr}\n", encoding="utf-8"
    )
    return stdout, stderr, code, kind, failure or {}


def collect_package(
    root: Path,
    target: Any,
    output: Path,
    timeout_s: int,
    run: Callable[..., tuple[str, str, int | None, str | None, dict[str, Any]]] | None = None,
) -> dict[str, Any]:
    """对一个 cangjie 包执行 cjpm test --coverage + cjcov，返回摘要记录。"""
    run = run or _run
    package_root = (root / target.root).resolve()
    safe_id = _safe_id(target.id)
    log_dir = output / "logs"
    record: dict[str, Any] = {
        "id": target.id,
        "root": target.root,
        "status": "passed",
        "exit_code": 0,
        "duration_ms": 0,
        "percent": None,
        "percent_source": None,
        "html": None,
        "failures": [],
    }
    combined_output = ""

    # 第零步：cjpm build -i --coverage（issue #34 校准：1.2.0 的 `cjpm test
    # --coverage` 要求先完成插桩构建，否则报 "please execute
    # 'cjpm build -i --coverage' successfully first"。coverage.yml 首跑也会
    # 踩这个坑，故在此固化前置步骤；不用 --parallel，与 §7.1 一致）
    build_argv = ["cjpm", "build", "-i", "--coverage"]
    started = time.monotonic()
    stdout, stderr, code, kind, failure = run(
        build_argv, package_root, timeout_s, log_dir / f"{safe_id}-build-cov.log"
    )
    record["duration_ms"] += int((time.monotonic() - started) * 1000)
    combined_output += stdout + stderr
    if failure:
        record["failures"].append({"test_id": target.id, **failure})
    if kind == "config":
        record.update(status="config_error", exit_code=2)
        return record
    if kind == "timeout":
        record.update(status="infra_error", exit_code=3)
        return record
    if code != 0:
        record.update(status="failed", exit_code=1, failures=record["failures"] or [
            {"test_id": target.id, "kind": "process", "message": f"cjpm build -i --coverage exited {code}", "file": None, "line": None}
        ])
        return record

    # 第一步：cjpm test --coverage（roadmap §7.1：v1 不用 --parallel）
    argv = [
        "cjpm",
        "test",
        "--coverage",
        "--no-color",
        "--timeout-each",
        f"{timeout_s}s",
    ]
    started = time.monotonic()
    stdout, stderr, code, kind, failure = run(argv, package_root, timeout_s, log_dir / f"{safe_id}-cjpm.log")
    record["duration_ms"] += int((time.monotonic() - started) * 1000)
    combined_output += stdout + stderr
    if failure:
        record["failures"].append({"test_id": target.id, **failure})
    if kind == "config":
        record.update(status="config_error", exit_code=2)
        return record
    if kind == "timeout":
        record.update(status="infra_error", exit_code=3)
        return record
    if code != 0:
        record.update(status="failed", exit_code=1, failures=record["failures"] or [
            {"test_id": target.id, "kind": "process", "message": f"cjpm test exited {code}", "file": None, "line": None}
        ])
        return record

    # 第二步：cjcov 生成 HTML 报告（roadmap §7.1 的 v1 命令形态）
    html_dir = output / safe_id / "html"
    cov_argv = ["cjcov", f"--root={package_root}", "--html-details", "-o", str(html_dir)]
    started = time.monotonic()
    stdout, stderr, code, kind, failure = run(cov_argv, package_root, timeout_s, log_dir / f"{safe_id}-cjcov.log")
    record["duration_ms"] += int((time.monotonic() - started) * 1000)
    combined_output += stdout + stderr
    if failure:
        record["failures"].append({"test_id": target.id, **failure})
    if kind == "config":
        record.update(status="config_error", exit_code=2)
        return record
    if kind == "timeout":
        record.update(status="infra_error", exit_code=3)
        return record
    if code != 0:
        record.update(status="failed", exit_code=1, failures=record["failures"] or [
            {"test_id": target.id, "kind": "coverage", "message": f"cjcov exited {code}", "file": None, "line": None}
        ])
        return record

    percent = extract_percent(combined_output)
    if percent is not None:
        record["percent"] = percent
        record["percent_source"] = "stdout"
    else:
        record["failures"].append({
            "test_id": target.id,
            "kind": "coverage",
            "message": "未能从输出解析总覆盖率（置 null，不编造数字）；详见 HTML 报告",
            "file": None,
            "line": None,
        })
    record["html"] = str(html_dir)
    return record


_STATUS_PRIORITY = {"config_error": 2, "infra_error": 3, "failed": 1}


def _overall(statuses: list[str]) -> tuple[str, int]:
    for candidate in ("config_error", "infra_error", "failed"):
        if candidate in statuses:
            return candidate, _STATUS_PRIORITY[candidate]
    if statuses and all(status == "passed" for status in statuses):
        return "passed", 0
    return "not_configured", 0


def run_coverage(
    root: Path,
    *,
    packages: list[str] | None = None,
    output: Path | None = None,
    baseline: Path | None = None,
    write_baseline: Path | None = None,
    ratchet: bool = False,
    timeout_override: str | None = None,
) -> tuple[int, dict[str, Any]]:
    root = root.resolve()
    output = (root / output) if output and not output.is_absolute() else (output or root / "target/coverage")
    output.mkdir(parents=True, exist_ok=True)
    timeout_s = parse_duration(timeout_override, 900)

    graph = build_graph(root)
    targets = [
        target for target in graph.targets.values()
        if target.ecosystem == "cjpm" and target.tests
    ]
    if packages:
        missing = sorted(set(packages) - set(graph.targets))
        if missing:
            raise ConfigError(f"unknown package target(s): {', '.join(missing)}")
        targets = [target for target in targets if target.id in set(packages)]
        without_tests = sorted(set(packages) - {target.id for target in targets})
        if without_tests:
            raise ConfigError(
                f"no cangjie tests configured for: {', '.join(without_tests)}"
            )
    if not targets:
        raise ConfigError("no cangjie packages with tests found")

    records = [collect_package(root, target, output, timeout_s) for target in targets]
    status, exit_code = _overall([record["status"] for record in records])
    payload: dict[str, Any] = {
        "version": 1,
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "status": status,
        "output": str(output),
        "packages": records,
        "warnings": list(graph.warnings),
        "errors": [],
        "ratchet": {},
    }

    if write_baseline is not None:
        baseline_path = (root / write_baseline) if not write_baseline.is_absolute() else write_baseline
        write_json_atomic(
            baseline_path,
            {
                "version": 1,
                "generated_at": payload["generated_at"],
                "packages": [
                    {"id": record["id"], "percent": record["percent"], "status": record["status"]}
                    for record in records
                ],
            },
        )
        payload["baseline_written"] = str(baseline_path)

    if ratchet:
        baseline_path = (root / baseline) if baseline and not baseline.is_absolute() else (baseline or root / DEFAULT_BASELINE)
        if not baseline_path.exists():
            raise ConfigError(
                f"ratchet 基线不存在: {baseline_path}（先跑一次 --write-baseline 并提交入库）"
            )
        baseline_data = _read_json(baseline_path)
        drops, notes = compare_baseline(payload, baseline_data)
        payload["ratchet"] = {"baseline": str(baseline_path), "drops": drops, "notes": notes}
        if drops:
            status = "failed"
            exit_code = max(exit_code, 1)
        payload["status"] = status

    write_json_atomic(output / "merged.json", payload)
    return exit_code, payload


def _read_json(path: Path) -> dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise ConfigError(f"invalid baseline JSON: {path}: {exc}") from exc
