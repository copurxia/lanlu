#!/usr/bin/env python3
"""按分支通道发布 Android APK 到 Gitea Releases（issue #22）。

通道语义：
- nightly：tag 固定 ``nightly``，prerelease；重复触发原地更新（release id 不变，
  同名 asset 先删后传）。
- version：tag ``v<version>``，非 prerelease；release 与 asset 都已存在则跳过
  （版本未变化不重复发布），不触碰既有 release；release 已建但缺 asset（上次
  发布中途被取消/失败）则补传 asset，保证损坏 release 可自愈。

错误处理：GET release 的 404 视为"不存在"，其他状态码（401/403/5xx/网络错误）
一律终止并以退出码 2 结束，workflow 步骤随之变红——不得把鉴权/网络错误
误判为"release 不存在"。

token 只从环境变量 ``TOKEN`` 读取，不进入 argv 与日志；HTTP 客户端绕过
``http_proxy``/``https_proxy`` 直连本实例（内网 Gitea 不应走代理）。

用法::

    TOKEN=... python3 scripts/gitea-release-publish.py \
        --server https://git.example.com --repository owner/repo \
        --channel nightly --tag nightly \
        --asset-name lanlu-client-nightly.apk --apk path/to/app-release.apk \
        --sha <commit sha> --run-url <actions run url>

    # 仅查询（workflow 判重跳过用）：退出码 0=已发布(含 asset)，3=未完成发布，2=错误
    TOKEN=... python3 scripts/gitea-release-publish.py --check-only \
        --server https://git.example.com --repository owner/repo --tag v1.2.3 \
        --asset-name lanlu-client-1.2.3.apk
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path

RETRIES = 3
RETRY_BACKOFF_SECONDS = 2
UPLOAD_TIMEOUT_SECONDS = 600
EXIT_NOT_FOUND = 3  # --check-only：release 不存在（404）
DEBUG_NOTE = (
    "签名：仓库内 debug.keystore（debug 签名），非商店分发产物，仅供测试安装；"
    "versionCode 按 yymmddnn 递增，可覆盖安装。"
)


def log(message: str) -> None:
    print(f"release-publish: {message}", flush=True)


def die(message: str) -> "NoReturn":  # noqa: F821 (仅类型标注)
    print(f"::error::release-publish: {message}", file=sys.stderr, flush=True)
    sys.exit(2)


def snippet(body: bytes, limit: int = 300) -> str:
    text = body.decode("utf-8", "replace").strip()
    return text[:limit] if text else "<空响应>"


class ApiError(RuntimeError):
    pass


class Api:
    """Gitea/Forgejo Releases API 的最小客户端。"""

    def __init__(self, server: str, repository: str, token: str) -> None:
        self.base = f"{server.rstrip('/')}/api/v1/repos/{repository}"
        self.token = token
        # 直连本实例：即使 runner 环境设置了 http_proxy，也不代理内网 Gitea。
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def request(
        self,
        method: str,
        path: str,
        *,
        payload: dict | None = None,
        body_file=None,
        content_type: str | None = None,
        timeout: int = 60,
    ) -> tuple[int, bytes]:
        """返回 (status, body)。网络错误/5xx 重试 RETRIES 次，耗尽抛 ApiError。"""
        headers = {
            "Authorization": f"token {self.token}",
            "Accept": "application/json",
        }
        data = None
        if payload is not None:
            data = json.dumps(payload).encode()
            headers["Content-Type"] = "application/json"
        elif body_file is not None:
            data = body_file
            headers["Content-Type"] = content_type
            headers["Content-Length"] = str(os.fstat(body_file.fileno()).st_size)

        last_error = ""
        for attempt in range(1, RETRIES + 1):
            if body_file is not None:
                body_file.seek(0)
            req = urllib.request.Request(
                self.base + path, data=data, headers=headers, method=method
            )
            try:
                with self.opener.open(req, timeout=timeout) as resp:
                    return resp.status, resp.read()
            except urllib.error.HTTPError as err:
                body = err.read()
                if err.code >= 500 and attempt < RETRIES:
                    last_error = f"HTTP {err.code}: {snippet(body)}"
                    time.sleep(RETRY_BACKOFF_SECONDS * attempt)
                    continue
                return err.code, body
            except (urllib.error.URLError, TimeoutError, ConnectionError, OSError) as err:
                last_error = f"{type(err).__name__}: {err}"
                if attempt < RETRIES:
                    time.sleep(RETRY_BACKOFF_SECONDS * attempt)
                    continue
        raise ApiError(f"{method} {path} 连续 {RETRIES} 次失败：{last_error}")

    def get_release(self, tag: str) -> tuple[dict | None, int]:
        quoted = urllib.parse.quote(tag, safe="")
        status, body = self.request("GET", f"/releases/tags/{quoted}")
        if status == 200:
            try:
                return json.loads(body), status
            except json.JSONDecodeError:
                die(f"release {tag} 的响应不是合法 JSON：{snippet(body)}")
        return None, status


def build_body(channel: str, tag: str, sha: str, run_url: str) -> str:
    kind = "nightly" if channel == "nightly" else "release"
    return "\n".join(
        [
            f"Android {kind} build for commit {sha[:7]}.",
            f"- Run: {run_url}",
            f"- Tag: {tag}",
            f"- {DEBUG_NOTE}",
        ]
    )


def upload_asset(api: Api, release_id: int, asset_name: str, apk: Path) -> None:
    if not apk.is_file():
        die(f"APK 不存在：{apk}")
    boundary = "----lanlu" + uuid.uuid4().hex
    with tempfile.NamedTemporaryFile() as multipart:
        head = (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="attachment"; filename="{asset_name}"\r\n'
            "Content-Type: application/octet-stream\r\n\r\n"
        ).encode()
        multipart.write(head)
        with apk.open("rb") as src:
            while True:
                chunk = src.read(1024 * 1024)
                if not chunk:
                    break
                multipart.write(chunk)
        multipart.write(f"\r\n--{boundary}--\r\n".encode())
        multipart.flush()

        quoted = urllib.parse.quote(asset_name, safe="")
        status, body = api.request(
            "POST",
            f"/releases/{release_id}/assets?name={quoted}",
            body_file=multipart,
            content_type=f"multipart/form-data; boundary={boundary}",
            timeout=UPLOAD_TIMEOUT_SECONDS,
        )
    if status not in (200, 201):
        die(f"上传 asset {asset_name} 失败：HTTP {status}: {snippet(body)}")
    log(f"已上传 asset {asset_name}（{apk.stat().st_size} 字节）到 release {release_id}")


def replace_asset(api: Api, tag: str, release_id: int, asset_name: str, apk: Path) -> None:
    release, status = api.get_release(tag)
    if status != 200 or release is None:
        die(f"更新 asset 前重新查询 release {tag} 失败：HTTP {status}")
    for asset in release.get("assets", []):
        if asset.get("name") != asset_name:
            continue
        status, body = api.request(
            "DELETE", f"/releases/{release_id}/assets/{asset['id']}"
        )
        if status not in (200, 204) and status != 404:
            die(f"删除旧 asset {asset_name} 失败：HTTP {status}: {snippet(body)}")
        log(f"已删除旧 asset {asset_name}（id={asset['id']}）")
    upload_asset(api, release_id, asset_name, apk)


def update_nightly(api: Api, release: dict, body: str, asset_name: str, apk: Path) -> int:
    release_id = release["id"]
    log(f"release nightly 已存在（id={release_id}），原地更新 body 与 asset")
    status, resp = api.request("PATCH", f"/releases/{release_id}", payload={"body": body})
    if status not in (200, 201):
        die(f"更新 release nightly（id={release_id}）失败：HTTP {status}: {snippet(resp)}")
    replace_asset(api, "nightly", release_id, asset_name, apk)
    return release_id


def create_release(api: Api, args: argparse.Namespace, body: str) -> tuple[dict | None, int]:
    payload = {
        "tag_name": args.tag,
        "target_commitish": args.sha,
        "name": args.tag,
        "body": body,
        "draft": False,
        "prerelease": args.channel == "nightly",
    }
    status, resp = api.request("POST", "/releases", payload=payload)
    if status in (200, 201):
        try:
            return json.loads(resp), status
        except json.JSONDecodeError:
            die(f"创建 release 的响应不是合法 JSON：{snippet(resp)}")
    if status in (409, 422):
        return None, status  # 交给调用方按竞态降级处理
    die(f"创建 release {args.tag} 失败：HTTP {status}: {snippet(resp)}")


def run(args: argparse.Namespace) -> int:
    api = Api(args.server, args.repository, os.environ["TOKEN"])
    body = build_body(args.channel, args.tag, args.sha, args.run_url)
    apk = Path(args.apk)

    release, status = api.get_release(args.tag)
    if status == 200 and release is not None:
        if args.channel == "version":
            published = args.asset_name in [a.get("name") for a in release.get("assets", [])]
            if published:
                log(
                    f"release {args.tag} 已存在（id={release['id']}）且 asset 齐全："
                    "版本未变化，跳过发布，不覆盖既有 release"
                )
                return 0
            # release 已建但 asset 缺失：上次发布可能在中途被取消/失败。补传即可，
            # 不重建 release，也不删除任何东西——否则损坏的 release 永远无法自愈。
            log(
                f"release {args.tag} 已存在（id={release['id']}）但缺少 asset "
                f"{args.asset_name}：视为未完成发布，补传 asset 并更新 body"
            )
            status, resp = api.request(
                "PATCH", f"/releases/{release['id']}", payload={"body": body}
            )
            if status not in (200, 201):
                die(f"补传前更新 release {args.tag} 失败：HTTP {status}: {snippet(resp)}")
            upload_asset(api, release["id"], args.asset_name, apk)
            log(f"补传完成：release id={release['id']} asset={args.asset_name}")
            return 0
        update_nightly(api, release, body, args.asset_name, apk)
        log(f"nightly 发布完成（原地更新，release id={release['id']}）")
        return 0

    if status != 404:
        die(
            f"查询 release {args.tag} 返回 HTTP {status}（仅 404 视为不存在）："
            "请检查 TOKEN 权限与实例连通性"
        )

    release, status = create_release(api, args, body)
    if release is None:
        # 竞态：GET 404 后另一运行创建了同名 release（409/422）。
        raced, raced_status = api.get_release(args.tag)
        if raced_status != 200 or raced is None:
            die(f"创建 release {args.tag} 冲突（HTTP {status}）且重新查询失败：HTTP {raced_status}")
        if args.channel == "version":
            log(
                f"release {args.tag} 已存在（由并发运行创建，id={raced['id']}）："
                "跳过发布，不覆盖既有 release"
            )
            return 0
        update_nightly(api, raced, body, args.asset_name, apk)
        log(f"nightly 发布完成（竞态后原地更新，release id={raced['id']}）")
        return 0

    release_id = release["id"]
    upload_asset(api, release_id, args.asset_name, apk)
    log(
        f"发布完成：tag={args.tag} release id={release_id} "
        f"prerelease={args.channel == 'nightly'} asset={args.asset_name}"
    )
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="发布 Android APK 到 Gitea Releases")
    parser.add_argument("--server", required=True, help="实例地址，如 https://git.example.com")
    parser.add_argument("--repository", required=True, help="owner/repo")
    parser.add_argument("--channel", choices=("nightly", "version"))
    parser.add_argument("--tag", required=True, help="nightly 或 v<version>")
    parser.add_argument("--asset-name", help="release asset 文件名")
    parser.add_argument("--apk", help="APK 路径")
    parser.add_argument("--sha", help="构建 commit 完整 sha")
    parser.add_argument("--run-url", help="本次 Actions run 链接")
    parser.add_argument(
        "--check-only", action="store_true",
        help="仅查询 release 是否已发布（0=已发布，3=不存在或缺 asset，2=错误）",
    )
    args = parser.parse_args(argv)
    if args.check_only:
        return args
    missing = [
        flag for flag, value in (
            ("--channel", args.channel),
            ("--asset-name", args.asset_name),
            ("--apk", args.apk),
            ("--sha", args.sha),
            ("--run-url", args.run_url),
        ) if not value
    ]
    if missing:
        parser.error(f"缺少参数：{' '.join(missing)}")
    if args.channel == "nightly" and args.tag != "nightly":
        parser.error("nightly 通道的 tag 必须是 nightly")
    if args.channel == "version" and not args.tag.startswith("v"):
        parser.error("version 通道的 tag 必须以 v 开头")
    if not args.asset_name or "/" in args.asset_name or args.asset_name in (".", ".."):
        parser.error("asset 名称不合法")
    return args


def check_only(api: Api, tag: str, asset_name: str | None) -> int:
    release, status = api.get_release(tag)
    if status == 200 and release is not None:
        if asset_name:
            names = [a.get("name") for a in release.get("assets", [])]
            if asset_name not in names:
                log(
                    f"release {tag} 已存在（id={release['id']}）但缺少 asset "
                    f"{asset_name}：视为未完成发布"
                )
                return EXIT_NOT_FOUND
        log(f"release {tag} 已存在（id={release['id']}）")
        return 0
    if status == 404:
        log(f"release {tag} 不存在（HTTP 404）")
        return EXIT_NOT_FOUND
    die(f"查询 release {tag} 返回 HTTP {status}（仅 404 视为不存在）")
    return 2


def main() -> int:
    args = parse_args(sys.argv[1:])
    token = os.environ.get("TOKEN", "")
    if not token:
        die("缺少 TOKEN 环境变量（需要 repo contents write 权限）")
    if args.check_only:
        return check_only(Api(args.server, args.repository, token), args.tag, args.asset_name)
    try:
        return run(args)
    except ApiError as err:
        die(str(err))
        return 2  # 不可达，die 已 exit


if __name__ == "__main__":
    sys.exit(main())
