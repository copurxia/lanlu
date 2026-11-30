#!/usr/bin/env python3
"""新增产品代码测试守卫：新增的产品源码文件必须伴随同区域测试。

规则见 docs/testing-roadmap.md §7.2：
- 基线 = merge-base(HEAD, origin/main)，可用 --base 覆盖。检查基线到 HEAD
  之间"新增"的产品源码文件（净视图：加了又删的文件不计算）。
- 每个新增产品文件必须在同一区域满足任一证据：
  1) 同区域新增/修改了测试文件（*_test.cj / *.spec.* / *.test.* / __tests__/）；
  2) 新增文件自身含内联测试（仅 Rust：#[cfg(test)] / #[test]）；
  3) 基线范围内的提交信息含 `No-Test-Needed: <理由>`（显式豁免，须写理由）。
- 判定失败列出违规文件与期望位置，exit 1；无法确定基线时 fail-open
  （警告 exit 0），避免基础设施问题误伤整条 CI。

用法：python3 tools/check-new-tests.py [--base REF] [--json]
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Callable

ROOT = Path(__file__).resolve().parents[1]

CODE_SUFFIXES_CJ = ".cj"
CODE_SUFFIXES_NODE = (".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs")
CODE_SUFFIXES_RUST = ".rs"

# 这些前缀下的改动不要求测试（文档 / CI 配置 / 脚本 / 策略测试自身 / 工具链）
EXEMPT_PREFIXES = (
    "docs/",
    ".gitea/",
    ".github/",
    "scripts/",
    "tests/",
    "tools/",
    "apps/web/dist/",
    "apps/web/.next/",
    "apps/web/public/",
)

# Next.js 约定文件（路由壳/入口），单测价值低，豁免
WEB_CONVENTION_FILES = re.compile(
    r"(^|/)(page|layout|route|loading|error|not-found|template|default|globals|middleware)\.[mc]?[jt]sx?$"
)

INLINE_TEST_MARKERS = ("#[cfg(test)]", "#[test]")
TEST_NAME_MARKERS = ("_test.cj", ".test.", ".spec.")
TEST_DIR_MARKERS = ("/__tests__/", "/tests/")

ESCAPE_MARKER = "no-test-needed:"

AREA_RULES: tuple[tuple[str, str], ...] = (
    ("apps/server/", "cj"),
    ("apps/desktop/", "cj"),
    ("packages/", "cj"),
    ("apps/web/", "node"),
    ("apps/mobile/", "node"),
    ("apps/extension/", "node"),
    ("apps/mcp/", "rust"),
)

EXPECTED_HINTS = {
    "cj": "新增/修改 *_test.cj（仓颉测试只允许 src/**/*_test.cj）",
    "node": "新增/修改 *.spec.ts(x) / *.test.ts(x) / __tests__/",
    "rust": "新增/修改 tests/*.rs 或在文件内写 #[cfg(test)]",
}


def _posix(path: str) -> str:
    return path.replace("\\", "/").lstrip("./")


def is_exempt(path: str) -> bool:
    p = _posix(path)
    return any(p.startswith(prefix) for prefix in EXEMPT_PREFIXES)


def is_test_file(path: str) -> bool:
    p = _posix(path)
    if any(p.endswith(marker) or marker in p for marker in TEST_NAME_MARKERS):
        return True
    return any(("/" + p).find(marker) >= 0 for marker in TEST_DIR_MARKERS)


def _area_for_prefix(p: str) -> str | None:
    if p.startswith("apps/server/"):
        return "apps/server"
    if p.startswith("apps/desktop/"):
        return "apps/desktop"
    if p.startswith("packages/"):
        parts = p.split("/")
        if len(parts) >= 2 and parts[1]:
            return f"packages/{parts[1]}"
        return None
    for prefix in ("apps/web/", "apps/mobile/", "apps/extension/", "apps/mcp/"):
        if p.startswith(prefix):
            return prefix.rstrip("/")
    return None


def area_of(path: str) -> tuple[str, str] | None:
    """返回 (区域, 区域类型)；非产品源码文件返回 None。"""
    p = _posix(path)
    if is_test_file(p) or is_exempt(p):
        return None
    if p.endswith(CODE_SUFFIXES_CJ):
        area = _area_for_prefix(p)
        return (area, "cj") if area else None
    if p.endswith(CODE_SUFFIXES_NODE):
        if p.endswith(".d.ts"):
            return None
        if p.startswith("apps/web/") and WEB_CONVENTION_FILES.search(p):
            return None
        area = _area_for_prefix(p)
        return (area, "node") if area else None
    if p.endswith(CODE_SUFFIXES_RUST):
        area = _area_for_prefix(p)
        return (area, "rust") if area else None
    return None


def _evidence_area(path: str) -> str | None:
    return _area_for_prefix(_posix(path))


def _default_reader(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8", errors="replace")


def file_has_inline_tests(path: str, read_text: Callable[[str], str]) -> bool:
    try:
        text = read_text(path)
    except OSError:
        return False
    return any(marker in text for marker in INLINE_TEST_MARKERS)


def collect_exemptions(commit_messages: Iterable[str]) -> list[str]:
    reasons: list[str] = []
    for message in commit_messages:
        for line in message.splitlines():
            if ESCAPE_MARKER in line.lower():
                reasons.append(line.strip())
    return list(dict.fromkeys(reasons))


def evaluate(
    added: list[str],
    changed: list[str],
    read_text: Callable[[str], str] | None = None,
) -> list[dict[str, object]]:
    """返回违规列表：[{area, kind, files}]；豁免与跳过由调用方处理。"""
    read_text = read_text or _default_reader
    evidence: dict[str, bool] = {}
    products: dict[str, list[str]] = {}
    product_kinds: dict[str, str] = {}
    rust_self_tested: set[str] = set()

    for path in changed:
        if is_test_file(path):
            area = _evidence_area(path)
            if area:
                evidence[area] = True

    for path in added:
        info = area_of(path)
        if info is None:
            continue
        area, kind = info
        products.setdefault(area, []).append(path)
        product_kinds[area] = kind
        if kind == "rust" and file_has_inline_tests(path, read_text):
            rust_self_tested.add(path)

    violations: list[dict[str, object]] = []
    for area in sorted(products):
        kind = product_kinds[area]
        files = products[area]
        if kind == "rust":
            offending = [f for f in files if not (evidence.get(area) or f in rust_self_tested)]
        else:
            offending = [] if evidence.get(area) else list(files)
        if offending:
            violations.append(
                {"area": area, "kind": kind, "files": sorted(offending)}
            )
    return violations


def _git(root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args], cwd=root, capture_output=True, text=True, check=False
    )


def resolve_base(root: Path, explicit: str | None) -> tuple[str | None, str | None]:
    """返回 (基线, 失败原因)。显式 --base 解析失败按错误处理。"""
    if explicit:
        result = _git(root, "rev-parse", "--verify", "--quiet", f"{explicit}^{{commit}}")
        if result.returncode != 0:
            return None, f"base 不存在: {explicit}"
        return result.stdout.strip(), None
    verify = _git(root, "rev-parse", "--verify", "--quiet", "origin/main")
    if verify.returncode != 0 or not verify.stdout.strip():
        return None, "未找到 origin/main（浅克隆或未 fetch）"
    merge = _git(root, "merge-base", "HEAD", "origin/main")
    if merge.returncode != 0:
        return None, "HEAD 与 origin/main 无共同祖先"
    return merge.stdout.strip(), None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="新增产品代码测试守卫")
    parser.add_argument("--base", default=None, help="覆盖基线 ref（默认 merge-base HEAD origin/main）")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)

    def emit(payload: dict[str, object]) -> int:
        if args.json:
            print(json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True))
        return int(payload["exit_code"])  # type: ignore[arg-type]

    base, reason = resolve_base(ROOT, args.base)
    if base is None:
        if args.base:
            payload = {"status": "error", "reason": reason, "exit_code": 2}
            if args.json:
                print(json.dumps(payload, ensure_ascii=False))
            else:
                print(f"test-guard: ERROR {reason}", file=sys.stderr)
            return 2
        payload = {"status": "skipped", "reason": reason, "exit_code": 0}
        if args.json:
            print(json.dumps(payload, ensure_ascii=False))
        else:
            print(f"test-guard: SKIP {reason}（fail-open）")
        return 0

    head = _git(ROOT, "rev-parse", "HEAD").stdout.strip() or "HEAD"
    if base == head:
        payload = {"status": "ok", "base": base, "reason": "与基线一致，无新增产品代码", "exit_code": 0}
        if not args.json:
            print("test-guard: OK 与基线一致，无新增产品代码")
        return emit(payload)

    added = [
        line
        for line in _git(ROOT, "diff", "--name-only", "--diff-filter=A", f"{base}..{head}").stdout.splitlines()
        if line.strip()
    ]
    changed = [
        line
        for line in _git(ROOT, "diff", "--name-only", f"{base}..{head}").stdout.splitlines()
        if line.strip()
    ]
    messages = _git(ROOT, "log", "--format=%B", f"{base}..{head}").stdout.split("\n\n")
    exemptions = collect_exemptions(messages)

    violations = evaluate(added, changed)
    if exemptions:
        violations = []

    if not args.json:
        print(f"test-guard: base={base[:12]} added={len(added)} exemptions={len(exemptions)}")
        for reason_line in exemptions:
            print(f"  豁免: {reason_line}")
        if violations:
            for item in violations:
                print(
                    f"ERROR 区域 {item['area']} 新增产品代码缺少测试证据 "
                    f"（期望：{EXPECTED_HINTS[str(item['kind'])]}）："
                )
                for path in item["files"]:  # type: ignore[union-attr]
                    print(f"  - {path}")
            print(
                "处理：补测试，或在提交信息中注明 `No-Test-Needed: <理由>`（CI 不再拦截，"
                "但理由会留痕）。"
            )
        else:
            print("test-guard: OK 新增产品代码均有测试证据")

    status = "violation" if violations else "ok"
    return emit(
        {
            "status": status,
            "base": base,
            "head": head,
            "added": len(added),
            "exemptions": exemptions,
            "violations": violations,
            "exit_code": 1 if violations else 0,
        }
    )


if __name__ == "__main__":
    sys.exit(main())
