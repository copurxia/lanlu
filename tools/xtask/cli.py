from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Sequence

from .affected import (
    affected,
    build_github_matrix,
    build_plan,
    collect_changed,
    git_head,
    is_doc_path,
)
from .context import find_root
from .contract import (
    contract_breaking,
    contract_check,
    default_spec,
    write_contract,
)
from .coverage import DEFAULT_BASELINE, run_coverage
from .doctor import run_doctor
from .errors import ConfigError, XtaskError
from .gate import evaluate_gate
from .graph import build_graph
from .report import build_summary, read_summary, summary_exit_code, write_json_atomic
from .runner import execute_plan
from .schemas import TARGET_STATUSES


def _json(value: object) -> None:
    print(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True))


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="python3 -m tools.xtask")
    parser.add_argument("--root", type=Path, default=None)
    parser.add_argument("--version", action="version", version="xtask 0.1.0")
    subparsers = parser.add_subparsers(dest="command", required=True)

    doctor = subparsers.add_parser("doctor")
    doctor.add_argument("--strict", action="store_true")
    doctor.add_argument("--json", action="store_true")

    affected_parser = subparsers.add_parser("affected")
    affected_parser.add_argument("--base", default="HEAD")
    affected_parser.add_argument("--include-worktree", dest="include_worktree", action="store_true", default=True)
    affected_parser.add_argument("--no-include-worktree", dest="include_worktree", action="store_false")
    affected_parser.add_argument("--json", action="store_true")

    plan_parser = subparsers.add_parser("plan")
    plan_parser.add_argument("--github-matrix", action="store_true", required=True)
    plan_parser.add_argument("--base", default=None)
    plan_parser.add_argument("--full", action="store_true")
    plan_parser.add_argument("--fallback-reason", default=None)
    plan_parser.add_argument("--write-plan", type=Path, default=None)
    plan_parser.add_argument("--github-output", type=Path, default=None)
    plan_parser.add_argument("--include-worktree", dest="include_worktree", action="store_true", default=True)
    plan_parser.add_argument("--no-include-worktree", dest="include_worktree", action="store_false")

    test = subparsers.add_parser("test")
    test.add_argument("--changed", action="store_true")
    test.add_argument("--base", default="HEAD")
    test.add_argument("--package", action="append", default=[])
    test.add_argument("--dry-run", action="store_true")
    test.add_argument("--timeout-each", default=None)
    test.add_argument("--summary-out", type=Path, default=Path("target/test-results/summary.json"))
    test.add_argument("--json", action="store_true")

    gate = subparsers.add_parser("gate-result")
    gate.add_argument("--summary", action="append", required=True)
    gate.add_argument("--require", action="append", default=[])
    gate.add_argument("--needs", type=Path, default=None)
    gate.add_argument("--plan", type=Path, default=None)
    gate.add_argument("--require-job", action="append", default=[])
    gate.add_argument("--allow-empty-summaries", action="store_true")
    gate.add_argument("--json", action="store_true")

    summary = subparsers.add_parser("summary")
    summary.add_argument("--target", required=True)
    summary.add_argument(
        "--status",
        required=True,
        choices=sorted(TARGET_STATUSES - {"planned", "not_configured"}),
    )
    summary.add_argument("--out", type=Path, required=True)
    summary.add_argument("--duration-ms", type=int, default=0)
    summary.add_argument("--total", type=int, default=0)
    summary.add_argument("--passed", type=int, default=0)
    summary.add_argument("--failed", type=int, default=0)
    summary.add_argument("--skipped", type=int, default=0)
    summary.add_argument("--message", default=None)
    summary.add_argument("--json", action="store_true")

    coverage = subparsers.add_parser("coverage")
    coverage.add_argument("--package", action="append", default=[])
    coverage.add_argument("--output", type=Path, default=Path("target/coverage"))
    coverage.add_argument(
        "--write-baseline",
        nargs="?",
        const=DEFAULT_BASELINE,
        default=None,
        help=f"把摘要固化为基线（默认 {DEFAULT_BASELINE}），需人工提交",
    )
    coverage.add_argument("--baseline", type=Path, default=None, help="ratchet 对比的基线路径")
    coverage.add_argument("--ratchet", action="store_true", help="对比基线，覆盖率下降则失败")
    coverage.add_argument("--timeout-each", default=None)
    coverage.add_argument("--json", action="store_true")

    contract = subparsers.add_parser("contract", help="OpenAPI 契约导出物校验（issue #24）")
    contract_sub = contract.add_subparsers(dest="contract_command", required=True)

    contract_write = contract_sub.add_parser("write", help="规范化导出的 OpenAPI 并写入/比对")
    contract_write.add_argument("--raw", type=Path, required=True, help="服务端导出的原始 JSON")
    contract_write.add_argument("--spec", type=Path, default=None, help="入库的契约路径")
    contract_write.add_argument("--check", action="store_true", help="只比对不写入，过期则 exit 1")
    contract_write.add_argument("--json", action="store_true")

    contract_check_parser = contract_sub.add_parser("check", help="P0 覆盖 / schema / fixture / breaking")
    contract_check_parser.add_argument("--spec", type=Path, default=None)
    contract_check_parser.add_argument("--fixtures", type=Path, default=None)
    contract_check_parser.add_argument("--base", default=None, help="git ref：对比 base 的契约做 v1 breaking 检查")
    contract_check_parser.add_argument("--oasdiff", default=None, help="oasdiff 二进制路径；缺省用内置检查")
    contract_check_parser.add_argument("--json", action="store_true")

    contract_breaking_parser = contract_sub.add_parser("breaking", help="v1 只追加 / oasdiff breaking")
    contract_breaking_parser.add_argument("--base", type=Path, required=True)
    contract_breaking_parser.add_argument("--head", type=Path, required=True)
    contract_breaking_parser.add_argument("--oasdiff", default=None)
    contract_breaking_parser.add_argument("--json", action="store_true")
    return parser


def _rooted(root: Path, path: Path) -> Path:
    return path if path.is_absolute() else root / path


def _summary_paths(values: list[str], root: Path, *, allow_empty: bool = False) -> list[Path]:
    paths: list[Path] = []
    for value in values:
        path = Path(value)
        if not path.is_absolute():
            path = root / path
        if path.is_dir():
            paths.extend(sorted(path.rglob("summary.json")))
        elif path.exists():
            paths.append(path)
        else:
            raise ConfigError(f"summary path not found: {path}")
    if not paths and not allow_empty:
        raise ConfigError("no summary.json found")
    return list(dict.fromkeys(paths))


def _load_json_object(path: Path) -> dict:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ConfigError(f"JSON file not found: {path}") from exc
    except json.JSONDecodeError as exc:
        raise ConfigError(f"invalid JSON: {path}: {exc}") from exc
    if not isinstance(payload, dict):
        raise ConfigError(f"JSON object expected: {path}")
    return payload


def _load_job_results(path: Path) -> dict[str, object]:
    """接受 ``toJSON(needs)``（{job: {result, outputs}}）或扁平 {job: result}。

    保留 outputs（至少 ``ran``），因为 Gitea 会把被跳过的 job 报成
    commit status success；gate 用 marker step 写入的 ran=true 区分"真跑过"。
    """
    payload = _load_json_object(path)
    results: dict[str, object] = {}
    for name, value in payload.items():
        if isinstance(value, dict):
            outputs = value.get("outputs")
            results[str(name)] = {
                "result": value.get("result") or value.get("status") or "unknown",
                "outputs": dict(outputs) if isinstance(outputs, dict) else {},
            }
        else:
            results[str(name)] = value
    return results


def _run(args: argparse.Namespace, root: Path) -> int:
    if args.command == "doctor":
        code, payload = run_doctor(root, strict=args.strict)
        if args.json:
            _json(payload)
        else:
            print(f"doctor: {payload['status']}")
            for warning in payload["warnings"]:
                print(f"WARN  {warning}")
            for error in payload["errors"]:
                print(f"ERROR {error}")
        return code

    if args.command == "affected":
        graph = build_graph(root)
        changed = collect_changed(root, args.base, args.include_worktree)
        selected = affected(graph, changed)
        plan = build_plan(graph, selected, changed=changed, base=args.base, head=git_head(root))
        if args.json:
            _json(plan)
        else:
            for target in plan["targets"]:
                print(f"{target['id']}\t{target['ecosystem']}\t{target['status']}")
        return 0

    if args.command == "plan":
        if not args.full and not args.base:
            raise ConfigError("plan requires --base or --full")
        graph = build_graph(root)
        full = bool(args.full)
        fallback = args.fallback_reason or ("requested_full" if full else None)
        if full:
            changed: list[str] = []
            selected = list(graph.targets.values())
        else:
            changed = collect_changed(root, args.base, args.include_worktree)
            selected = affected(graph, changed)
            if not selected and any(not is_doc_path(path) for path in changed):
                full = True
                fallback = "empty_non_docs"
                selected = list(graph.targets.values())
        plan = build_plan(
            graph,
            selected,
            changed=changed,
            base=args.base,
            head=git_head(root),
            full=full,
            fallback=fallback,
        )
        matrix = build_github_matrix(plan)
        if args.write_plan:
            out_dir = _rooted(root, args.write_plan)
            write_json_atomic(out_dir / "plan.json", plan)
            write_json_atomic(out_dir / "matrix.json", matrix)
        if args.github_output:
            output_path = _rooted(root, args.github_output)
            output_path.parent.mkdir(parents=True, exist_ok=True)
            lines = [
                f"{key}={'true' if value else 'false'}"
                for key, value in plan["ci"].items()
            ]
            lines.append(f"full={'true' if full else 'false'}")
            lines.append(f"mode={plan['mode']}")
            with output_path.open("a", encoding="utf-8") as handle:
                handle.write("\n".join(lines) + "\n")
        for warning in plan["warnings"]:
            print(f"WARN  {warning}", file=sys.stderr)
        _json(matrix)
        return 0

    if args.command == "test":
        graph = build_graph(root)
        changed = collect_changed(root, args.base, True) if args.changed else []
        selected = affected(graph, changed) if changed else []
        if args.package:
            missing = sorted(set(args.package) - set(graph.targets))
            if missing:
                raise ConfigError(f"unknown package target(s): {', '.join(missing)}")
            allowed = set(args.package)
            if args.changed:
                selected = [target for target in selected if target.id in allowed]
            else:
                selected = [graph.targets[name] for name in sorted(allowed)]
        plan = build_plan(graph, selected, changed=changed, base=args.base, head=git_head(root))
        if args.dry_run:
            _json(plan)
            return 0
        summary = execute_plan(root, plan, timeout_override=args.timeout_each)
        write_json_atomic(root / args.summary_out, summary)
        if args.json:
            _json(summary)
        else:
            print(f"test: {summary['status']} ({summary['duration_ms']} ms)")
            for target in summary["targets"]:
                print(f"{target['id']}\t{target['status']}\t{target['passed']}/{target['total']}")
        return summary_exit_code(summary)

    if args.command == "coverage":
        output = args.output if args.output.is_absolute() else root / args.output
        baseline = args.baseline if args.baseline else Path(DEFAULT_BASELINE)
        baseline = baseline if baseline.is_absolute() else root / baseline
        code, payload = run_coverage(
            root,
            packages=args.package,
            output=output,
            baseline=baseline,
            write_baseline=Path(args.write_baseline) if args.write_baseline else None,
            ratchet=args.ratchet,
            timeout_override=args.timeout_each,
        )
        if args.json:
            _json(payload)
        else:
            print(f"coverage: {payload['status']}")
            for pkg in payload["packages"]:
                percent = "-" if pkg.get("percent") is None else f"{pkg['percent']:.2f}%"
                print(f"{pkg['id']}\t{pkg['status']}\t{percent}")
            for warning in payload["warnings"]:
                print(f"WARN  {warning}")
            for item in payload.get("ratchet", {}).get("drops", []):
                print(
                    f"DROP  {item['id']}: {item['baseline']:.2f}% -> {item['current']:.2f}%"
                )
        return code

    if args.command == "contract":
        if args.contract_command == "write":
            raw = _rooted(root, args.raw)
            spec = _rooted(root, args.spec) if args.spec else default_spec(root)
            code, payload = write_contract(raw, spec, check=args.check)
            if args.json:
                _json(payload)
            else:
                print(f"contract write: {payload['status']} ({payload['spec']})")
                if payload.get("diff"):
                    print(payload["diff"])
                if payload.get("hint"):
                    print(payload["hint"])
            return code

        if args.contract_command == "check":
            spec = _rooted(root, args.spec) if args.spec else None
            fixtures = _rooted(root, args.fixtures) if args.fixtures else None
            oasdiff = args.oasdiff or os.environ.get("OASDIFF_BIN")
            code, payload = contract_check(
                root,
                spec_path=spec,
                fixtures_dir=fixtures,
                base_ref=args.base,
                oasdiff=oasdiff,
            )
            if args.json:
                _json(payload)
            else:
                print(
                    f"contract check: {payload['status']} "
                    f"(P0={payload['p0_operations']}, fixtures={payload['fixtures']}, "
                    f"breaking={payload['breaking'].get('tool', 'skipped')})"
                )
                for warning in payload["warnings"]:
                    print(f"WARN  {warning}")
                for error in payload["errors"]:
                    print(f"ERROR {error}")
            return code

        if args.contract_command == "breaking":
            oasdiff = args.oasdiff or os.environ.get("OASDIFF_BIN")
            code, payload = contract_breaking(
                root,
                base_path=_rooted(root, args.base),
                head_path=_rooted(root, args.head),
                oasdiff=oasdiff,
            )
            if args.json:
                _json(payload)
            else:
                print(f"contract breaking: {payload['status']} ({payload['tool']})")
                for change in payload.get("changes", []):
                    print(f"BREAK {change}")
                if payload.get("report"):
                    print(payload["report"])
            return code

        raise ConfigError(f"unknown contract command: {args.contract_command}")

    if args.command == "gate-result":
        if args.plan and not args.needs:
            raise ConfigError("--plan requires --needs")
        if args.require_job and not args.needs:
            raise ConfigError("--require-job requires --needs")
        needs = _load_job_results(_rooted(root, args.needs)) if args.needs else None
        plan = _load_json_object(_rooted(root, args.plan)) if args.plan else None
        paths = _summary_paths(
            args.summary, root, allow_empty=args.allow_empty_summaries
        )
        summaries = [read_summary(path) for path in paths]
        code, merged = evaluate_gate(
            summaries,
            args.require,
            needs=needs,
            plan=plan,
            require_jobs=tuple(args.require_job),
        )
        if args.json:
            _json(merged)
        else:
            print(f"gate: {merged['status']}")
            for item in merged.get("gate", {}).get("missing", []):
                print(f"MISSING {item}")
            for item in merged.get("gate", {}).get("failed_jobs", []):
                print(f"JOB-FAIL {item}")
            for item in merged.get("gate", {}).get("required_jobs_not_passed", []):
                print(f"JOB-NOT-PASSED {item}")
        return code

    if args.command == "summary":
        summary = build_summary(
            args.target,
            args.status,
            duration_ms=args.duration_ms,
            total=args.total,
            passed=args.passed,
            failed=args.failed,
            skipped=args.skipped,
            message=args.message,
        )
        write_json_atomic(_rooted(root, args.out), summary)
        if args.json:
            _json(summary)
        else:
            print(f"{args.target}\t{args.status}")
        return summary_exit_code(summary)

    raise ConfigError(f"unsupported command: {args.command}")


def main(argv: Sequence[str] | None = None) -> int:
    parser = _parser()
    args = parser.parse_args(argv)
    try:
        root = args.root.resolve() if args.root else find_root()
        return _run(args, root)
    except XtaskError as exc:
        print(f"xtask: {exc}", file=sys.stderr)
        return exc.exit_code
