#!/usr/bin/env python3
"""等待一次 Build workflow 的全部 job 得出结论，输出 gate 可消费的 needs.json。

背景：job 的 ``needs`` 指向被 ``if`` 跳过的 job 时，``if: always()`` 的聚合 job
可能长时间停在 "Blocked by required conditions"（go-gitea#27906 有同类报告；
本实例 run 1678 实测旧版聚合 job 在所有 need 结束后约 19 分钟才被调度，因果未
证实）。因此 ci-required 不使用
``needs``：自己轮询 commit status，把结果写成扁平 {job: result} 交给
``xtask gate-result --needs``。

用法:
  ci_wait_statuses.py --server URL --repo owner/name --sha SHA \
    --out target/ci/needs.json [--timeout 2100] [--interval 20]

token 从环境变量 CLONE_TOKEN / GITEA_TOKEN / ARTIFACT_TOKEN 依次读取。
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

JOBS = (
    "plan",
    "orm-test",
    "server-test",
    "build",
    "package",
    "mcp",
    "client-next-test",
    "wayland-test",
    "guards",
)
CONTEXT_PREFIX = "Build / "


def classify(status: str, description: str) -> str:
    if status == "success":
        # Gitea 把被跳过的 job 报成 success，description 含 "skipped"。
        return "skipped" if "skip" in (description or "").lower() else "success"
    if status == "pending":
        return "pending"
    return "failure"


def collect(statuses: list[dict], jobs=JOBS) -> dict[str, str]:
    found: dict[str, str] = {}
    for item in statuses:
        context = str(item.get("context") or "")
        if not context.startswith(CONTEXT_PREFIX):
            continue
        name = context[len(CONTEXT_PREFIX) :].split(" (", 1)[0].strip()
        if name not in jobs or name in found:
            continue
        found[name] = classify(
            str(item.get("status") or "pending"),
            str(item.get("description") or ""),
        )
    return found


def http_get(url: str, token: str, timeout: int = 20) -> list[dict]:
    request = urllib.request.Request(url, headers={"Authorization": f"token {token}"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        payload = json.load(response)
    statuses = payload.get("statuses")
    return statuses if isinstance(statuses, list) else []


def wait_for_statuses(
    fetch,
    *,
    timeout: float,
    interval: float,
    jobs=JOBS,
    sleep=time.sleep,
    clock=time.monotonic,
) -> dict[str, str]:
    deadline = clock() + timeout
    while True:
        try:
            found = collect(fetch(), jobs)
        except Exception as exc:  # 网络/服务端抖动：继续等到超时
            print(f"warning: status fetch failed: {exc}", file=sys.stderr)
            found = {}
        missing = [job for job in jobs if job not in found]
        pending = [job for job in jobs if found.get(job) == "pending"]
        if not missing and not pending:
            return found
        if clock() >= deadline:
            for job in missing:
                found[job] = "timed_out"
            for job in pending:
                found[job] = "timed_out"
            return found
        print(
            f"waiting: missing={','.join(missing) or '-'} pending={','.join(pending) or '-'}",
            flush=True,
        )
        sleep(interval)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--server", required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--sha", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--timeout", type=float, default=2100)
    parser.add_argument("--interval", type=float, default=20)
    args = parser.parse_args(argv)

    token = (
        os.environ.get("CLONE_TOKEN")
        or os.environ.get("GITEA_TOKEN")
        or os.environ.get("ARTIFACT_TOKEN")
        or ""
    )
    if not token:
        print("error: CLONE_TOKEN/GITEA_TOKEN is required", file=sys.stderr)
        return 2
    url = f"{args.server.rstrip('/')}/api/v1/repos/{args.repo}/commits/{args.sha}/status"
    results = wait_for_statuses(
        lambda: http_get(url, token),
        timeout=args.timeout,
        interval=args.interval,
    )
    with open(args.out, "w", encoding="utf-8") as handle:
        json.dump(results, handle, ensure_ascii=False, indent=2, sort_keys=True)
        handle.write("\n")
    print(json.dumps(results, ensure_ascii=False, sort_keys=True))
    return 0 if all(result != "timed_out" for result in results.values()) else 3


if __name__ == "__main__":
    raise SystemExit(main())
