#!/usr/bin/env python3
"""服务端包布局静态守卫（issue #53）。

`apps/server` 的根包 `lanlu` 是 `output-type = "executable"`：

- `cjpm build` 把根包编译成可执行文件，`.cjo` 落在 `target/release/bin/`，
  不会作为可 import 的包暴露给子包；
- 子包一旦 `import lanlu.<符号>` 或 `import lanlu.*`，`cjpm build` 直接报
  `error: can not find package 'lanlu'`；
- `cjpm test` 以库方式编译根包，所以同一条 import 在测试里能过，缺陷只在
  build 模式暴露（GitHub Build 2026-11-30 的失败形态）。

规则（扫描 `apps/server/src/**/*.cj`）：

- `import lanlu`、`import lanlu.*`、`import lanlu.{...}` 一律违规；
- `import lanlu.<seg>...` 的 `<seg>` 必须是 `src/` 下的子包目录
  （`bootstrap` / `contexts` / `infrastructure` / `integration` / `routes` /
  `shared`，按实际目录动态发现），否则视为导入了根包符号，违规。

根包文件（`package lanlu`）同样适用：同包文件共享作用域，不需要 import 根包
符号。依赖方向只能是 root → subpackage。

用法：

    python3 tools/check-server-package-layout.py [--root .]

退出码：0 无违规；1 有违规；2 用法/路径错误。
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys
from typing import Iterator, NamedTuple

SERVER_SRC = pathlib.Path("apps", "server", "src")
IMPORT_RE = re.compile(r"^(?:public\s+)?import\s+(.+)$")


class Violation(NamedTuple):
    path: str
    line: int
    statement: str

    def render(self) -> str:
        return f"{self.path}:{self.line}: {self.statement}"


def code_segments(source: str) -> Iterator[tuple[int, str]]:
    """逐行产出剥掉注释后的代码片段。

    只需要正确处理行注释与块注释；导入语句所在行不含字符串。字符串状态跨行
    保留，避免块注释里的引号干扰。
    """
    in_block = False
    in_string = False
    escaped = False
    for line_no, line in enumerate(source.splitlines(), 1):
        buf: list[str] = []
        i = 0
        while i < len(line):
            ch = line[i]
            nxt = line[i + 1] if i + 1 < len(line) else ""
            if in_block:
                if ch == "*" and nxt == "/":
                    in_block = False
                    i += 2
                else:
                    i += 1
                continue
            if in_string:
                if escaped:
                    escaped = False
                elif ch == "\\":
                    escaped = True
                elif ch == '"':
                    in_string = False
                buf.append(ch)
                i += 1
                continue
            if ch == "/" and nxt == "/":
                break
            if ch == "/" and nxt == "*":
                in_block = True
                i += 2
                continue
            if ch == '"':
                in_string = True
            buf.append(ch)
            i += 1
        yield line_no, "".join(buf)


def subpackage_names(src_root: pathlib.Path) -> set[str]:
    """`src/` 下的一级目录即 `lanlu.<name>` 子包。"""
    return {entry.name for entry in src_root.iterdir() if entry.is_dir()}


def scan_source(source: str, packages: set[str]) -> list[tuple[int, str]]:
    """返回 (行号, 语句) 形式的违规列表。"""
    violations: list[tuple[int, str]] = []
    for line_no, code in code_segments(source):
        statement = code.strip()
        match = IMPORT_RE.match(statement)
        if not match:
            continue
        rest = match.group(1).strip()
        target = rest.split()[0] if rest else ""
        if target == "lanlu":
            violations.append((line_no, statement))
            continue
        if not target.startswith("lanlu."):
            continue
        suffix = target[len("lanlu."):]
        first = suffix.split(".", 1)[0]
        if first == "" or first.startswith("*") or first.startswith("{"):
            violations.append((line_no, statement))
        elif first not in packages:
            # 首段不是子包目录：import lanlu.buildLanluApp 形态。
            violations.append((line_no, statement))
    return violations


def scan_tree(root: pathlib.Path) -> list[Violation]:
    src_root = root / SERVER_SRC
    if not src_root.is_dir():
        raise FileNotFoundError(f"not a server source tree: {src_root}")
    packages = subpackage_names(src_root)
    violations: list[Violation] = []
    for path in sorted(src_root.rglob("*.cj")):
        text = path.read_text(encoding="utf-8")
        rel = path.relative_to(root).as_posix()
        for line_no, statement in scan_source(text, packages):
            violations.append(Violation(rel, line_no, statement))
    return violations


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="服务端包布局静态守卫（issue #53）")
    parser.add_argument("--root", default=".", help="仓库根目录（默认当前目录）")
    args = parser.parse_args(argv)
    root = pathlib.Path(args.root)
    try:
        violations = scan_tree(root)
    except FileNotFoundError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    if not violations:
        print("server package layout ok: no subpackage imports the root package 'lanlu'")
        return 0

    print("FAIL: apps/server 子包不得 import 根包 lanlu 的符号（issue #53）", file=sys.stderr)
    print("根包是 executable，cjpm build 时子包无法解析根包；请把共享代码移入子包", file=sys.stderr)
    print("（如 lanlu.bootstrap），依赖方向只能是 root → subpackage。", file=sys.stderr)
    for violation in violations:
        print(f"  {violation.render()}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
