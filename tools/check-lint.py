#!/usr/bin/env python3
"""cjfmt/cjlint 机器可读报告 + 存量基线门禁（issue #31）。

策略见 docs/testing-roadmap.md §9.3：
- Phase 1：cjfmt/cjlint 产出机器可读报告，存量问题建 baseline；
- Phase 2：新增文件必须通过格式/lint，存量按包计数冻结（只报告）。

命令与 `.github/workflows/client-next.yml` 的桌面 quality job 对齐：
  cjfmt -d <staging> -c apps/desktop/cangjie-format.toml
  cjlint -f apps/desktop/src -r json -o <report>

用法：
  python3 tools/check-lint.py [--base REF] [--report-dir DIR] [--baseline FILE]
  python3 tools/check-lint.py --write-baseline

退出码：0 通过；1 新增文件违规；2 配置或工具错误。

存量计数只报告不判红：cjlint 1.2.0 的跨文件规则输出顺序相关（G.FUN.03 等），
按包计数 ratchet（Phase 3）待工具输出可复现后再启用。
"""

from __future__ import annotations

import argparse
import difflib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, Sequence

ROOT = Path(__file__).resolve().parents[1]

DEFAULT_BASELINE = "tools/lint-baseline.toml"
DEFAULT_REPORT_DIR = "target/lint"

# 与 .github/workflows/client-next.yml 的 "Check formatting"/"Run cjlint" 保持一致。
FORMAT_PATHS: tuple[str, ...] = ("apps/desktop/src", "apps/desktop/build.cj")
FORMAT_CONFIG = "apps/desktop/cangjie-format.toml"
LINT_PATHS: tuple[str, ...] = ("apps/desktop/src",)

SCOPE_PATHS: tuple[str, ...] = tuple(dict.fromkeys(FORMAT_PATHS + LINT_PATHS))

TOOL_TIMEOUT_S = 900
SEMVER = re.compile(r"(\d+\.\d+\.\d+)")
ZERO_SHA = "0" * 40
SKIP_DIRS = {"target", ".git", "node_modules", "build-script-cache"}


class LintConfigError(RuntimeError):
    """配置/工具链问题：无法可信地比较计数（exit 2）。"""


@dataclass
class Toolchain:
    cjfmt: str
    cjlint: str
    cjc: str | None
    sdk_home: Path | None
    versions: dict[str, str] = field(default_factory=dict)
    env: dict[str, str] = field(default_factory=dict)


@dataclass
class LintRun:
    format_dirty: set[str] = field(default_factory=set)
    format_diff: str = ""
    lint_issues: list[dict[str, Any]] = field(default_factory=list)
    lint_by_file: dict[str, list[dict[str, Any]]] = field(default_factory=dict)
    logs: dict[str, str] = field(default_factory=dict)


def package_of(path: str) -> str:
    """仓颉一个目录即一个包；文件所在目录就是包标识。"""
    parent = str(Path(path).parent.as_posix())
    return parent if parent not in {"", "."} else "."


def _under(path: str, prefix: str) -> bool:
    prefix = prefix.rstrip("/")
    return path == prefix or path.startswith(prefix + "/")


def is_scope_cj(path: str) -> bool:
    return path.endswith(".cj") and any(_under(path, prefix) for prefix in SCOPE_PATHS)


def iter_scope_cj(root: Path) -> Iterable[str]:
    seen: set[str] = set()
    for rel in SCOPE_PATHS:
        base = root / rel
        if base.is_file():
            if base.suffix == ".cj":
                rel_posix = base.relative_to(root).as_posix()
                if rel_posix not in seen:
                    seen.add(rel_posix)
                    yield rel_posix
            continue
        if not base.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = sorted(name for name in dirnames if name not in SKIP_DIRS)
            for name in sorted(filenames):
                if not name.endswith(".cj"):
                    continue
                rel_posix = (Path(dirpath) / name).relative_to(root).as_posix()
                if rel_posix not in seen:
                    seen.add(rel_posix)
                    yield rel_posix


def counts_from(dirty: set[str], lint_by_file: dict[str, list[dict[str, Any]]]) -> dict[str, dict[str, int]]:
    counts: dict[str, dict[str, int]] = {}
    for path in dirty:
        counts.setdefault(package_of(path), {"format": 0, "lint": 0})["format"] += 1
    for path, issues in lint_by_file.items():
        if not issues:
            continue
        counts.setdefault(package_of(path), {"format": 0, "lint": 0})["lint"] += len(issues)
    return counts


def _tool_version(path: str, env: dict[str, str]) -> str:
    try:
        proc = subprocess.run(
            [path, "-v"],
            capture_output=True,
            text=True,
            timeout=60,
            env=env,
            check=False,
        )
    except OSError as exc:
        raise LintConfigError(f"无法执行 {path} -v: {exc}") from exc
    match = SEMVER.search(proc.stdout + proc.stderr)
    if proc.returncode != 0 or not match:
        raise LintConfigError(
            f"无法解析工具版本: {path} -v (rc={proc.returncode})\n"
            f"{proc.stdout}{proc.stderr}"
        )
    return match.group(1)


def _which_in(name: str, candidates: Sequence[Path]) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    for candidate in candidates:
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    return None


def discover_toolchain() -> Toolchain:
    """定位 cjfmt/cjlint，并补齐 cjlint 需要的 CANGJIE_HOME/LD_LIBRARY_PATH。

    SDK 压缩包的布局随来源不同：官方 bundle 可能把 cjpm/cjfmt/cjlint 放在
    cangjie/tools/bin，而 PATH 往往只注入了 cangjie/bin（见
    scripts/setup-cangjie-toolchain.sh）。这里从 cjc 反推 SDK 根目录。
    """
    cjc = _which_in("cjc", [])
    cangjie_home = os.environ.get("CANGJIE_HOME", "")
    sdk_home: Path | None = None
    if cjc:
        sdk_home = Path(cjc).resolve().parent.parent
    elif cangjie_home:
        sdk_home = Path(cangjie_home)

    candidates: list[Path] = []
    if sdk_home:
        candidates = [sdk_home / "bin", sdk_home / "tools" / "bin"]
        if cjc is None and (sdk_home / "bin" / "cjc").is_file():
            cjc = str(sdk_home / "bin" / "cjc")

    cjfmt = _which_in("cjfmt", [c / "cjfmt" for c in candidates])
    cjlint = _which_in("cjlint", [c / "cjlint" for c in candidates])
    missing = [name for name, value in (("cjfmt", cjfmt), ("cjlint", cjlint)) if not value]
    if missing:
        raise LintConfigError(
            "找不到仓颉 lint 工具: "
            + ", ".join(missing)
            + "（需要 1.2.0 SDK；本机可 source envsetup.sh 后重试）"
        )

    env = os.environ.copy()
    if sdk_home:
        env["CANGJIE_HOME"] = str(sdk_home)
        path_parts = [str(sdk_home / "bin"), str(sdk_home / "tools" / "bin")]
        env["PATH"] = os.pathsep.join(path_parts + [env.get("PATH", "")])
        lib_dirs = [
            sdk_home / "runtime" / "lib" / "linux_x86_64_cjnative",
            sdk_home / "tools" / "lib",
        ]
        existing = env.get("LD_LIBRARY_PATH", "")
        env["LD_LIBRARY_PATH"] = os.pathsep.join(
            [str(p) for p in lib_dirs if p.is_dir()]
            + ([existing] if existing else [])
        )

    toolchain = Toolchain(cjfmt=cjfmt or "", cjlint=cjlint or "", cjc=cjc, sdk_home=sdk_home, env=env)
    toolchain.versions = {
        "cjfmt": _tool_version(toolchain.cjfmt, env),
        "cjlint": _tool_version(toolchain.cjlint, env),
    }
    return toolchain


def _stage_format_tree(root: Path, staging: Path) -> None:
    for rel in FORMAT_PATHS:
        source = root / rel
        target = staging / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        if source.is_dir():
            shutil.copytree(source, target, symlinks=True)
        elif source.is_file():
            shutil.copy2(source, target)


def run_format(root: Path, report_dir: Path, toolchain: Toolchain, staging: Path) -> tuple[set[str], str, str]:
    config = root / FORMAT_CONFIG
    if not config.is_file():
        raise LintConfigError(f"缺少格式配置: {FORMAT_CONFIG}")
    cmd = [toolchain.cjfmt, "-d", str(staging)]
    cmd += ["-c", str(config)]
    proc = subprocess.run(
        cmd,
        cwd=root,
        capture_output=True,
        text=True,
        timeout=TOOL_TIMEOUT_S,
        env=toolchain.env,
        check=False,
    )
    log = (proc.stdout or "") + (proc.stderr or "")
    (report_dir / "cjfmt.log").write_text(log, encoding="utf-8")
    if proc.returncode != 0:
        raise LintConfigError(
            f"cjfmt 执行失败 (rc={proc.returncode})，详见 {report_dir / 'cjfmt.log'}"
        )

    dirty: set[str] = set()
    diff_chunks: list[str] = []
    for rel in iter_scope_cj(root):
        original = root / rel
        formatted = staging / rel
        try:
            original_bytes = original.read_bytes()
        except OSError:
            continue
        formatted_bytes = formatted.read_bytes() if formatted.is_file() else b""
        if original_bytes == formatted_bytes:
            continue
        dirty.add(rel)
        try:
            old_text = original_bytes.decode("utf-8", errors="replace")
            new_text = formatted_bytes.decode("utf-8", errors="replace")
        except Exception:  # pragma: no cover - decode(errors=replace) 不会抛
            continue
        diff_chunks.extend(
            difflib.unified_diff(
                old_text.splitlines(keepends=True),
                new_text.splitlines(keepends=True),
                fromfile=f"a/{rel}",
                tofile=f"b/{rel}",
            )
        )
    diff_text = "".join(diff_chunks)
    (report_dir / "cjfmt.diff").write_text(diff_text, encoding="utf-8")
    return dirty, diff_text, log


def _read_cjlint_report(base: Path) -> list[dict[str, Any]]:
    candidates = [Path(str(base) + ".json"), base]
    if base.is_dir():
        candidates.extend(sorted(base.glob("*.json")))
    for candidate in candidates:
        if candidate.is_file():
            try:
                payload = json.loads(candidate.read_text(encoding="utf-8"))
            except json.JSONDecodeError as exc:
                raise LintConfigError(f"cjlint 报告不是合法 JSON: {candidate}: {exc}") from exc
            if not isinstance(payload, list):
                raise LintConfigError(f"cjlint 报告格式不是数组: {candidate}")
            return [item for item in payload if isinstance(item, dict)]
    raise LintConfigError(f"cjlint 未生成报告（期望 {base}.json）")


def _normalize_report_path(raw_file: str, root: Path) -> str:
    """把 cjlint 的绝对路径转成仓库相对路径，不做任何 stat。

    FUSE 工作区上 Path.resolve() 会对 1346 条 issue 逐条 realpath（每次多次
    stat），实测可挂住数分钟；这里只做字符串前缀匹配。
    """
    path = raw_file.replace("\\", "/")
    prefix = str(root).replace("\\", "/").rstrip("/")
    if path.startswith(prefix + "/"):
        return path[len(prefix) + 1 :]
    if not os.path.isabs(path):
        return path.lstrip("./")
    return os.path.relpath(path, prefix).replace("\\", "/")


def run_lint(root: Path, report_dir: Path, toolchain: Toolchain) -> tuple[list[dict[str, Any]], dict[str, list[dict[str, Any]]], str]:
    merged: list[dict[str, Any]] = []
    logs: list[str] = []
    for index, rel in enumerate(LINT_PATHS):
        target = root / rel
        if not target.exists():
            raise LintConfigError(f"lint 路径不存在: {rel}")
        out_base = report_dir / f"cjlint-{index}"
        proc = subprocess.run(
            [toolchain.cjlint, "-f", str(target), "-r", "json", "-o", str(out_base)],
            cwd=root,
            capture_output=True,
            text=True,
            timeout=TOOL_TIMEOUT_S,
            env=toolchain.env,
            check=False,
        )
        logs.append((proc.stdout or "") + (proc.stderr or ""))
        if proc.returncode != 0:
            raise LintConfigError(
                f"cjlint 执行失败 (rc={proc.returncode}, scope={rel})，详见 {report_dir / 'cjlint.log'}"
            )
        merged.extend(_read_cjlint_report(out_base))

    normalized: list[dict[str, Any]] = []
    for issue in merged:
        raw_file = issue.get("file")
        if not isinstance(raw_file, str) or not raw_file:
            continue
        item = dict(issue)
        item["file"] = _normalize_report_path(raw_file, root)
        normalized.append(item)
    normalized.sort(
        key=lambda issue: (
            str(issue.get("file")),
            int(issue.get("line") or 0),
            int(issue.get("column") or 0),
            str(issue.get("defectType") or ""),
        )
    )

    by_file: dict[str, list[dict[str, Any]]] = {}
    for issue in normalized:
        by_file.setdefault(str(issue["file"]), []).append(issue)
    (report_dir / "cjlint.log").write_text("".join(logs), encoding="utf-8")
    (report_dir / "cjlint.json").write_text(
        json.dumps(normalized, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return normalized, by_file, "".join(logs)


def collect(root: Path, report_dir: Path, toolchain: Toolchain) -> LintRun:
    report_dir.mkdir(parents=True, exist_ok=True)
    # 清掉上一轮报告，避免工具异常时把陈旧结果当成本次结果上传。
    for stale in list(report_dir.glob("cjlint-*")) + [
        report_dir / name
        for name in ("cjfmt.diff", "cjfmt.log", "cjlint.json", "cjlint.log")
    ]:
        if stale.is_file():
            stale.unlink()
    staging = Path(tempfile.mkdtemp(prefix="lanlu-cjfmt-"))
    try:
        _stage_format_tree(root, staging)
        dirty, diff_text, fmt_log = run_format(root, report_dir, toolchain, staging)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    issues, by_file, lint_log = run_lint(root, report_dir, toolchain)
    return LintRun(
        format_dirty=dirty,
        format_diff=diff_text,
        lint_issues=issues,
        lint_by_file=by_file,
        logs={"cjfmt": fmt_log, "cjlint": lint_log},
    )


def resolve_base(root: Path, base: str | None) -> str | None:
    if not base:
        return None
    base = base.strip()
    if not base or base == ZERO_SHA or set(base) == {"0"}:
        return None
    proc = subprocess.run(
        ["git", "-C", str(root), "rev-parse", "--verify", "--quiet", f"{base}^{{commit}}"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return None
    return proc.stdout.strip()


def added_cj_files(root: Path, resolved_base: str | None) -> list[str] | None:
    if not resolved_base:
        return None
    proc = subprocess.run(
        [
            "git",
            "-C",
            str(root),
            "diff",
            "--name-only",
            "--diff-filter=A",
            "--find-renames",
            f"{resolved_base}...HEAD",
            "--",
            *SCOPE_PATHS,
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        return None
    files = [
        line.strip().replace("\\", "/")
        for line in proc.stdout.splitlines()
        if line.strip()
    ]
    return [path for path in dict.fromkeys(files) if is_scope_cj(path)]


def load_baseline(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise LintConfigError(
            f"baseline 不存在: {path}（先运行 python3 tools/check-lint.py --write-baseline 并提交）"
        )
    try:
        payload = tomllib.loads(path.read_text(encoding="utf-8"))
    except tomllib.TOMLDecodeError as exc:
        raise LintConfigError(f"baseline TOML 解析失败: {path}: {exc}") from exc
    toolchain = payload.get("toolchain")
    if not isinstance(toolchain, str) or not SEMVER.fullmatch(toolchain):
        raise LintConfigError(f"baseline 缺少合法 toolchain 版本: {path}")
    packages: dict[str, dict[str, int]] = {}
    raw_packages = payload.get("packages", {})
    if not isinstance(raw_packages, dict):
        raise LintConfigError(f"baseline [packages] 不是表: {path}")
    for name, entry in raw_packages.items():
        if not isinstance(entry, dict):
            raise LintConfigError(f"baseline 包条目不是表: {name}")
        values: dict[str, int] = {}
        for key in ("format", "lint"):
            value = entry.get(key, 0)
            if not isinstance(value, int) or isinstance(value, bool) or value < 0:
                raise LintConfigError(f"baseline {name}.{key} 必须是非负整数: {value!r}")
            values[key] = value
        packages[str(name)] = values
    return {"toolchain": toolchain, "packages": packages}


def render_baseline(toolchain: str, counts: dict[str, dict[str, int]], packages: Iterable[str]) -> str:
    lines = [
        "# tools/lint-baseline.toml — cjfmt/cjlint 存量基线（issue #31）。",
        "# Phase 2：新增文件必须干净；存量按包计数冻结，计数只报告（Phase 3 ratchet 未启用）。",
        "# 由 `python3 tools/check-lint.py --write-baseline` 生成，人工提交。",
        f'# scope: cjfmt={" + ".join(FORMAT_PATHS)}; cjlint={" + ".join(LINT_PATHS)}',
        f'toolchain = "{toolchain}"',
        "",
    ]
    for package in sorted(set(packages)):
        entry = counts.get(package, {"format": 0, "lint": 0})
        lines.append(f"[packages.{json.dumps(package)}]")
        lines.append(f"format = {int(entry.get('format', 0))}")
        lines.append(f"lint = {int(entry.get('lint', 0))}")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def write_baseline(path: Path, toolchain: str, counts: dict[str, dict[str, int]], packages: Iterable[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = render_baseline(toolchain, counts, packages)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    tmp.replace(path)


def evaluate(
    current: dict[str, dict[str, int]],
    baseline: dict[str, dict[str, int]],
    added_files: list[str] | None,
    dirty: set[str],
    lint_by_file: dict[str, list[dict[str, Any]]],
) -> tuple[list[dict[str, Any]], list[str]]:
    """Phase 2 门禁：只判新增文件；存量计数仅报告。

    cjlint 1.2.0 存在跨文件顺序相关输出（实测同一份源码换一个文件系统/文件集后，
    同一条 G.FUN.03 会在 net/ 与 img/ 的孪生测试文件之间移动；另有 G_NAM/G_EXP
    规则随目录绝对路径变化）。因此 Phase 3 的按包计数 ratchet 暂不启用：计数变化
    写入 notes，不判红；等工具输出可复现后再收紧。
    """
    violations: list[dict[str, Any]] = []
    notes: list[str] = []

    for package in sorted(set(current) | set(baseline)):
        cur = current.get(package, {"format": 0, "lint": 0})
        base = baseline.get(package, {"format": 0, "lint": 0})
        for kind in ("format", "lint"):
            if cur.get(kind, 0) > base.get(kind, 0):
                notes.append(
                    f"{package}: {kind} 计数高于 baseline "
                    f"{base.get(kind, 0)} → {cur.get(kind, 0)}（存量仅报告，Phase 3 ratchet 未启用）"
                )
            elif cur.get(kind, 0) < base.get(kind, 0):
                notes.append(
                    f"{package}: {kind} 由 {base.get(kind, 0)} 降到 {cur.get(kind, 0)}，"
                    "可运行 --write-baseline 收紧基线"
                )
        if package in baseline and package not in current:
            notes.append(f"{package}: baseline 条目在当前树中不存在（目录删除/改名？）")

    if added_files is not None:
        for path in added_files:
            if path in dirty:
                violations.append(
                    {
                        "kind": "new_file_format",
                        "file": path,
                        "package": package_of(path),
                        "message": f"新增文件未通过 cjfmt: {path}",
                    }
                )
            issues = lint_by_file.get(path, [])
            if issues:
                descriptions = [
                    str(issue.get("description") or issue.get("defectType") or "")
                    for issue in issues[:3]
                ]
                violations.append(
                    {
                        "kind": "new_file_lint",
                        "file": path,
                        "package": package_of(path),
                        "count": len(issues),
                        "message": (
                            f"新增文件有 {len(issues)} 个 cjlint issue: {path}"
                            + (f"（例如 {descriptions[0]}）" if descriptions else "")
                        ),
                    }
                )
    return violations, notes


def render_summary(
    *,
    status: str,
    toolchain: Toolchain,
    expected: str | None,
    base: str | None,
    new_file_check: str,
    added_files: list[str],
    current: dict[str, dict[str, int]],
    baseline: dict[str, dict[str, int]],
    violations: list[dict[str, Any]],
    notes: list[str],
    warnings: list[str],
) -> str:
    def total(counts: dict[str, dict[str, int]], kind: str) -> int:
        return sum(int(entry.get(kind, 0)) for entry in counts.values())

    lines = [
        "## cjfmt/cjlint 基线门禁（issue #31）",
        "",
        f"- 结果: **{status.upper()}**",
        f"- 工具链: cjfmt {toolchain.versions.get('cjfmt')} / cjlint {toolchain.versions.get('cjlint')}"
        + (f"（baseline {expected}）" if expected else ""),
        f"- base: `{base}`（新增文件检查: {new_file_check}）" if base else f"- base: 无（新增文件检查: {new_file_check}）",
        f"- 新增 .cj: {len(added_files)}",
        f"- 包计数: format {total(current, 'format')} / lint {total(current, 'lint')}"
        f"（baseline format {total(baseline, 'format')} / lint {total(baseline, 'lint')}；"
        "存量仅报告，Phase 3 ratchet 未启用）",
        f"- 新增文件违规: {len(violations)}",
    ]
    if warnings:
        lines.append("")
        lines.append("### 告警")
        lines.extend(f"- {warning}" for warning in warnings)
    if violations:
        lines.append("")
        lines.append("### 违规")
        for violation in violations:
            lines.append(f"- `{violation['kind']}`: {violation['message']}")
    if notes:
        lines.append("")
        lines.append("### 提示")
        lines.extend(f"- {note}" for note in notes)

    interesting = [
        package
        for package in sorted(set(current) | set(baseline))
        if any(current.get(package, {}).get(k, 0) or baseline.get(package, {}).get(k, 0) for k in ("format", "lint"))
    ]
    if interesting:
        lines.append("")
        lines.append("### 包计数")
        lines.append("")
        lines.append("| 包 | format | baseline | lint | baseline |")
        lines.append("| --- | ---: | ---: | ---: | ---: |")
        for package in interesting:
            cur = current.get(package, {"format": 0, "lint": 0})
            base = baseline.get(package, {"format": 0, "lint": 0})
            lines.append(
                f"| `{package}` | {cur.get('format', 0)} | {base.get('format', 0)} "
                f"| {cur.get('lint', 0)} | {base.get('lint', 0)} |"
            )
    return "\n".join(lines).rstrip() + "\n"


def write_json(path: Path, payload: dict[str, Any]) -> None:
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def _annotate(violations: list[dict[str, Any]], warnings: list[str]) -> None:
    for warning in warnings:
        print(f"::warning::{warning}")
    for violation in violations:
        file = violation.get("file")
        if file:
            print(f"::error file={file}::{violation['message']}")
        else:
            print(f"::error::{violation['message']}")


def _write_error_report(report_dir: Path, message: str) -> None:
    try:
        report_dir.mkdir(parents=True, exist_ok=True)
        write_json(
            report_dir / "lint-report.json",
            {"version": 1, "issue": 31, "status": "config_error", "exit_code": 2, "error": message},
        )
        (report_dir / "summary.md").write_text(
            "## cjfmt/cjlint 基线门禁（issue #31）\n\n"
            f"- 结果: **CONFIG_ERROR**\n- {message}\n",
            encoding="utf-8",
        )
    except OSError:
        pass


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=str(ROOT), help="仓库根目录（默认脚本上级）")
    parser.add_argument("--baseline", default=DEFAULT_BASELINE, help=f"baseline 路径（默认 {DEFAULT_BASELINE}）")
    parser.add_argument("--report-dir", default=DEFAULT_REPORT_DIR, help=f"报告目录（默认 {DEFAULT_REPORT_DIR}）")
    parser.add_argument("--base", default=None, help="新增文件判定基线（PR base.sha / push before）")
    parser.add_argument("--write-baseline", action="store_true", help="重算并写入 baseline")
    parser.add_argument("--json", action="store_true", help="把 lint-report.json 打到 stdout")
    args = parser.parse_args(argv)

    root = Path(args.root).resolve()
    report_dir = Path(args.report_dir)
    if not report_dir.is_absolute():
        report_dir = root / report_dir
    baseline_path = Path(args.baseline)
    if not baseline_path.is_absolute():
        baseline_path = root / baseline_path

    warnings: list[str] = []
    try:
        toolchain = discover_toolchain()
        run = collect(root, report_dir, toolchain)
        current = counts_from(run.format_dirty, run.lint_by_file)

        if args.write_baseline:
            packages = {package_of(path) for path in iter_scope_cj(root)}
            version = toolchain.versions["cjfmt"]
            if toolchain.versions["cjlint"] != version:
                raise LintConfigError(
                    f"cjfmt({version}) 与 cjlint({toolchain.versions['cjlint']}) 版本不一致，拒绝写 baseline"
                )
            write_baseline(baseline_path, version, current, packages)
            print(f"baseline written: {baseline_path} (toolchain {version}, {len(packages)} packages)")
            return 0

        baseline_data = load_baseline(baseline_path)
        expected = baseline_data["toolchain"]
        for tool, actual in toolchain.versions.items():
            if actual != expected:
                raise LintConfigError(
                    f"{tool} {actual} 与 baseline toolchain {expected} 不一致；"
                    "升级工具链后必须重新运行 --write-baseline 并提交"
                )

        resolved_base = resolve_base(root, args.base)
        requested_base = (args.base or "").strip()
        if requested_base and not resolved_base:
            warnings.append(
                f"base 不可解析（{args.base!r}）；跳过新增文件判定，仅执行存量包计数门禁"
            )
        added_files = added_cj_files(root, resolved_base) if resolved_base else None
        if resolved_base and added_files is None:
            warnings.append("无法计算新增文件（git diff 失败）；跳过新增文件判定")
            added_files = []
        elif added_files is None:
            added_files = []

        violations, notes = evaluate(
            current, baseline_data["packages"], added_files, run.format_dirty, run.lint_by_file
        )
        status = "failed" if violations else "passed"
        exit_code = 1 if violations else 0
        new_file_check = "checked" if resolved_base else "skipped"
        summary = render_summary(
            status=status,
            toolchain=toolchain,
            expected=expected,
            base=resolved_base,
            new_file_check=new_file_check,
            added_files=added_files,
            current=current,
            baseline=baseline_data["packages"],
            violations=violations,
            notes=notes,
            warnings=warnings,
        )
        (report_dir / "summary.md").write_text(summary, encoding="utf-8")
        report = {
            "version": 1,
            "issue": 31,
            "status": status,
            "exit_code": exit_code,
            "toolchain": {
                "expected": expected,
                "cjfmt": toolchain.versions.get("cjfmt"),
                "cjlint": toolchain.versions.get("cjlint"),
            },
            "scope": {
                "format_paths": list(FORMAT_PATHS),
                "format_config": FORMAT_CONFIG,
                "lint_paths": list(LINT_PATHS),
            },
            "base": resolved_base,
            "new_file_check": new_file_check,
            "new_files": added_files,
            "packages": [
                {
                    "package": package,
                    "format": int(current.get(package, {}).get("format", 0)),
                    "baseline_format": int(baseline_data["packages"].get(package, {}).get("format", 0)),
                    "lint": int(current.get(package, {}).get("lint", 0)),
                    "baseline_lint": int(baseline_data["packages"].get(package, {}).get("lint", 0)),
                }
                for package in sorted(set(current) | set(baseline_data["packages"]))
            ],
            "violations": violations,
            "warnings": warnings,
            "notes": notes,
        }
        write_json(report_dir / "lint-report.json", report)
        print(summary)
        _annotate(violations, warnings)
        if args.json:
            print(json.dumps(report, ensure_ascii=False, indent=2))
        return exit_code
    except LintConfigError as exc:
        message = str(exc)
        print(f"error: {message}", file=sys.stderr)
        _write_error_report(report_dir, message)
        print(f"::error::{message}")
        return 2
    except subprocess.TimeoutExpired as exc:
        message = f"工具执行超时: {exc.cmd}"
        print(f"error: {message}", file=sys.stderr)
        _write_error_report(report_dir, message)
        print(f"::error::{message}")
        return 2
    except OSError as exc:
        message = f"文件/进程操作失败: {exc}"
        print(f"error: {message}", file=sys.stderr)
        _write_error_report(report_dir, message)
        print(f"::error::{message}")
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
