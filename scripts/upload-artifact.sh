#!/usr/bin/env bash
# 在 job 之间传递产物（替代 actions/upload-artifact@v3：action 本体要从境外
# 拉取，国内自托管 runner 常在 Set up job 阶段整体挂掉，2026-11-29 全线复现）。
#
# 两条通道，按可用凭证自动选择：
#
# 1) 原生 artifact 服务（首选，无需任何 secret）
#    runner 会给每个 job 注入 run 级临时凭证 ACTIONS_RUNTIME_TOKEN 与
#    ACTIONS_RUNTIME_URL；服务端校验"该 task 属于该 run"，所以既能跨 job 取用，
#    又不涉及 package registry 的权限问题。协议见 Gitea
#    routers/api/actions/artifacts.go 顶部注释（v3 三段式：POST 取上传地址 →
#    PUT 传分块 → PATCH 确认合并）。
#
# 2) Generic Packages API（回退，需要 PAT）
#    PUT /api/packages/{owner}/generic/{name}/{version}/{name}.tar.gz。
#    仅当 ACTIONS_RUNTIME_TOKEN 不存在（老 runner / 非 Actions 环境）时使用。
#    注意：Actions 自动 token（${{ github.token }}）只覆盖本仓库的 git/API，
#    不含 package 写权限（forgejo/forgejo#3571，计划 v16 才支持），所以这条
#    通道必须配带 package:write 的 PAT（secrets.ARTIFACT_TOKEN），否则 401
#    reqPackageAccess。这也正是改走通道 1 的原因。
#
# 用法: upload-artifact.sh <name> [--soft-fail] [--allow-empty] <path>...
#   path 可为文件、目录（递归打包）或 glob（如 dist/*.zip）。
#   --allow-empty 对齐 if-no-files-found: warn：无匹配文件时告警退出 0。
#   --soft-fail   上传失败时打 ::error:: 标注但退出 0——产物是锦上添花，不烧掉
#                 整条 CI；要严格模式去掉该参数即可。
# 环境变量:
#   ACTIONS_RUNTIME_TOKEN / ACTIONS_RUNTIME_URL / GITHUB_RUN_ID  通道 1（runner 注入）
#   ARTIFACT_TOKEN（PAT, package:write）/ CLONE_TOKEN            通道 2
#   UPLOAD_ARTIFACT_DRY_RUN=1   只验证打包，不访问任何服务端（测试/本地演练用）
set -euo pipefail

name=""
allow_empty=0
soft_fail=0
paths=()
for a in "$@"; do
  case "$a" in
    --allow-empty) allow_empty=1 ;;
    --soft-fail) soft_fail=1 ;;
    *) if [ -z "$name" ]; then name="$a"; else paths+=("$a"); fi ;;
  esac
done
if [ -z "$name" ] || [ "${#paths[@]}" -eq 0 ]; then
  echo "usage: $0 <name> [--soft-fail] [--allow-empty] <path>..." >&2
  exit 2
fi

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT

# -C 是累积语义：`-C d a -C d b` 的第二个 d 会相对第一个 d 解析而失败。
# 统一转成绝对目录，多个文件同目录（如 target/ci/*.json）也能打包。
add_path() {
  local p="$1" dir base
  if ! dir="$(cd "$(dirname "$p")" 2>/dev/null && pwd)"; then
    echo "warning: 目录不存在，跳过: $p" >&2
    return 0
  fi
  base="$(basename "$p")"
  targs+=(-C "$dir" "$base")
  total=$((total+1))
}

targs=()
total=0
for p in "${paths[@]}"; do
  case "$p" in
    *[\*\?]*)
      # glob：逐个展开匹配项
      while IFS= read -r m; do
        add_path "$m"
      done < <(compgen -G "$p" | sort)
      ;;
    *)
      if [ -e "$p" ]; then
        add_path "$p"
      else
        echo "warning: 路径不存在，跳过: $p" >&2
      fi
      ;;
  esac
done

if [ "$total" -eq 0 ]; then
  if [ "$allow_empty" -eq 1 ]; then
    echo "warning: 无可上传文件（--allow-empty），跳过 $name"
    exit 0
  fi
  echo "没有可上传的文件: ${paths[*]}" >&2
  exit 1
fi

out="$staging/${name}.tar.gz"
tar -czf "$out" "${targs[@]}"
ls -lah "$out"

# 测试/本地演练用：只验证打包（含多文件同目录），不访问任何服务端。
# 必须早于通道选择——演练环境既没有 ACTIONS_RUNTIME_TOKEN，也没有真实 PAT。
if [ "${UPLOAD_ARTIFACT_DRY_RUN:-0}" = "1" ]; then
  echo "dry-run: 跳过上传 $name（$(basename "$out")）"
  exit 0
fi

# raw md5 的 base64：服务端 saveUploadChunk 用它校验分块内容，缺了会 500。
md5_b64() {
  local f="$1"
  if command -v openssl >/dev/null 2>&1; then
    openssl dgst -md5 -binary "$f" | base64 | tr -d '\n'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c '
import base64, hashlib, sys
h = hashlib.md5()
with open(sys.argv[1], "rb") as fh:
    for chunk in iter(lambda: fh.read(1 << 20), b""):
        h.update(chunk)
print(base64.b64encode(h.digest()).decode())
' "$f"
  elif command -v md5sum >/dev/null 2>&1 && command -v xxd >/dev/null 2>&1; then
    md5sum "$f" | cut -d' ' -f1 | xxd -r -p | base64 | tr -d '\n'
  else
    return 1
  fi
}

artifact_base_url() {
  local base="${ACTIONS_RUNTIME_URL:-}"
  if [ -z "$base" ]; then
    base="${GITHUB_SERVER_URL%/}/api/actions_pipeline"
  fi
  printf '%s' "${base%/}"
}

# 通道 1：原生 artifact 服务（v3 协议）。
native_upload() {
  local token="${ACTIONS_RUNTIME_TOKEN:-}"
  local run="${GITHUB_RUN_ID:-}"
  [ -n "$token" ] || { echo "native: ACTIONS_RUNTIME_TOKEN 为空" >&2; return 1; }
  [ -n "$run" ] || { echo "native: GITHUB_RUN_ID 为空" >&2; return 1; }

  local api size md5 container code
  api="$(artifact_base_url)/_apis/pipelines/workflows/${run}/artifacts"

  size="$(wc -c < "$out" | tr -d '[:space:]')"
  [ "${size:-0}" -gt 0 ] || { echo "native: 产物为空 $out" >&2; return 1; }
  md5="$(md5_b64 "$out")" || {
    echo "native: 无法计算 md5（需要 openssl / python3 / md5sum+xxd）" >&2
    return 1
  }

  # 1.1 取上传地址。artifact_hash 是 md5(artifact_name)，服务端按名字算，幂等。
  # 不用 -f：401 时要能看到状态码，否则只剩"没拿到 URL"这种没法定位的报错。
  code="$(curl -sS --retry 2 --connect-timeout 15 --max-time 120 -X POST \
      -o "$staging/resp.json" -w '%{http_code}' \
      "${api}?api-version=6.0-preview" \
      -H "Authorization: Bearer ${token}" \
      -H 'Content-Type: application/json' \
      --data "{\"Type\":\"actions_storage\",\"Name\":\"${name}\"}" 2>/dev/null)" || code=000
  container="$(python3 -c '
import json, sys
try:
    print(json.load(sys.stdin).get("fileContainerResourceUrl", ""))
except Exception:
    print("")
' < "$staging/resp.json" 2>/dev/null)" || container=""
  [ -n "$container" ] || {
    echo "native: POST ${api} 失败（HTTP ${code}）: $(head -c 200 "$staging/resp.json" 2>/dev/null)" >&2
    return 1
  }

  # 1.2 传分块。Content-Range 用 `bytes {start}-{end}/{total}`，服务端 Sscanf
  # 解析；content-length 必须等于实际写入字节数，所以单块一次传完最稳。
  if ! curl -sS -f --connect-timeout 15 --max-time 600 -X PUT \
      "${container}?itemPath=${name}%2F${name}.tar.gz" \
      -H "Authorization: Bearer ${token}" \
      -H 'Content-Type: application/octet-stream' \
      -H "x-tfs-filelength: ${size}" \
      -H "Content-Range: bytes 0-$((size - 1))/${size}" \
      -H "x-actions-results-md5: ${md5}" \
      --data-binary "@${out}" -o /dev/null; then
    echo "native: 分块上传失败（${name}）" >&2
    return 1
  fi

  # 1.3 确认上传：服务端把分块按 Start 排序合并成一个文件。
  if ! curl -sS -f --retry 2 --connect-timeout 15 --max-time 300 -X PATCH \
      "${api}?artifactName=${name}" \
      -H "Authorization: Bearer ${token}" -o /dev/null; then
    echo "native: 确认上传（合并分块）失败（${name}）" >&2
    return 1
  fi

  echo "artifact 上传完成（native）: ${name}@run ${run}（${size} bytes）"
}

# 通道 2：Generic Packages API（回退，需 PAT）。
packages_upload() {
  local token="$1"
  local owner version url
  owner="${GITHUB_REPOSITORY%%/*}"
  version="${GITHUB_SHA::7}"
  url="${GITHUB_SERVER_URL}/api/packages/${owner}/generic/${name}/${version}/${name}.tar.gz"

  # --max-time 600：单次 PUT 硬上限；--connect-timeout 15；重试 2 次。
  # run 1607 mcp job 实测无总超时的 PUT 会磨 15 分钟然后失败。
  curl -sfS --retry 2 --connect-timeout 15 --max-time 600 -X PUT \
    -H "Authorization: token ${token}" \
    --upload-file "$out" "$url" \
    && echo "artifact 上传完成（packages）: ${owner}/${name}@${version}"
}

if [ -n "${ACTIONS_RUNTIME_TOKEN:-}" ]; then
  backend=native
  upload() { native_upload; }
else
  legacy_token="${ARTIFACT_TOKEN:-${CLONE_TOKEN:-}}"
  if [ -n "$legacy_token" ]; then
    backend=packages
    upload() { packages_upload "$legacy_token"; }
  else
    echo "需要 ACTIONS_RUNTIME_TOKEN（原生 artifact 服务），或 ARTIFACT_TOKEN /" >&2
    echo "CLONE_TOKEN（回退 Packages API；401 reqPackageAccess 时须配带" >&2
    echo "package:write 的 PAT secret）" >&2
    exit 2
  fi
fi

if upload; then
  exit 0
elif [ "$soft_fail" -eq 1 ]; then
  if [ "$backend" = native ]; then
    echo "::error::artifact $name 上传失败（native artifact 服务）。本次 CI 继续通过，产物未保留。"
  else
    echo "::error::artifact $name 上传失败（多为 401 reqPackageAccess：给仓库配 secrets.ARTIFACT_TOKEN，PAT 带 package:write）。本次 CI 继续通过，产物未保留。"
  fi
  exit 0
else
  echo "::error::artifact $name 上传失败" >&2
  exit 1
fi
