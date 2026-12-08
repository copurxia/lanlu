#!/usr/bin/env bash
# 取回 scripts/upload-artifact.sh 上传的 {name}.tar.gz 并解包到目标目录
# （替代 actions/download-artifact@v3，原因见 upload-artifact.sh）。
#
# 与上传侧对称，两条通道按可用凭证自动选择：
#   1) 原生 artifact 服务：run 级临时凭证 ACTIONS_RUNTIME_TOKEN，无需 secret；
#      v3 协议：GET 列出 run 的 artifacts → GET 取该 artifact 的文件清单
#      （每个文件带 contentLocation）→ 逐个 GET 下载。
#   2) Generic Packages API 回退：GET /api/packages/{owner}/generic/{name}/{version}/{name}.tar.gz
#
# 用法: download-artifact.sh <name> <dest-dir>
# 环境变量:
#   ACTIONS_RUNTIME_TOKEN / ACTIONS_RUNTIME_URL / GITHUB_RUN_ID  通道 1（runner 注入）
#   ARTIFACT_TOKEN（PAT, package:write）/ CLONE_TOKEN            通道 2
set -euo pipefail

name="${1:?usage: $0 <name> <dest-dir>}"
dest="${2:?usage: $0 <name> <dest-dir>}"

artifact_base_url() {
  local base="${ACTIONS_RUNTIME_URL:-}"
  if [ -z "$base" ]; then
    base="${GITHUB_SERVER_URL%/}/api/actions_pipeline"
  fi
  printf '%s' "${base%/}"
}

# 通道 1：原生 artifact 服务。
native_download() {
  local token="${ACTIONS_RUNTIME_TOKEN:-}"
  local run="${GITHUB_RUN_ID:-}"
  [ -n "$token" ] || { echo "native: ACTIONS_RUNTIME_TOKEN 为空" >&2; return 1; }
  [ -n "$run" ] || { echo "native: GITHUB_RUN_ID 为空" >&2; return 1; }

  local api list container meta
  api="$(artifact_base_url)/_apis/pipelines/workflows/${run}/artifacts"

  # 2.1 列出本 run 的 artifacts，按名字挑出目标（同名多文件共用一个入口）。
  list="$(curl -sS -f --retry 3 --connect-timeout 15 --max-time 120 \
    -H "Authorization: Bearer ${token}" \
    "${api}?api-version=6.0-preview")" || {
    echo "native: 列出 run ${run} 的 artifacts 失败" >&2
    return 1
  }
  container="$(printf '%s' "$list" | python3 -c '
import json, sys
target = sys.argv[1]
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for item in data.get("value") or []:
    if item.get("name") == target:
        print(item.get("fileContainerResourceUrl", ""))
        break
' "$name" 2>/dev/null)" || container=""
  [ -n "$container" ] || {
    echo "native: run ${run} 中没有 artifact ${name}" >&2
    return 1
  }

  # 2.2 取文件清单：每项含 path 与 contentLocation。
  meta="$(curl -sS -f --retry 3 --connect-timeout 15 --max-time 120 \
    -H "Authorization: Bearer ${token}" \
    "${container}?itemPath=${name}")" || {
    echo "native: 取 artifact ${name} 的文件清单失败" >&2
    return 1
  }

  mkdir -p "$dest"
  local tmpdir count=0 path url base f
  tmpdir="$(mktemp -d)"
  while IFS=$'\t' read -r path url; do
    [ -n "${url:-}" ] || continue
    base="$(basename "$path")"
    [ -n "$base" ] || continue
    f="$tmpdir/$base"
    if ! curl -sS -f --retry 3 --connect-timeout 15 --max-time 600 \
        -H "Authorization: Bearer ${token}" -o "$f" "$url"; then
      echo "native: 下载 ${path} 失败" >&2
      rm -rf "$tmpdir"
      return 1
    fi
    # 上传侧固定打 tar.gz；其它形态按文件名落到目标目录。
    case "$f" in
      *.tar.gz|*.tgz) tar -xzf "$f" -C "$dest" ;;
      *) cp -f "$f" "$dest/" ;;
    esac
    count=$((count + 1))
  done < <(printf '%s' "$meta" | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for item in data.get("value") or []:
    print("%s\t%s" % (item.get("path", ""), item.get("contentLocation", "")))
')
  rm -rf "$tmpdir"

  [ "$count" -gt 0 ] || {
    echo "native: artifact ${name} 没有可下载的文件" >&2
    return 1
  }

  ls -lah "$dest"
  echo "artifact 下载解包完成（native）: ${name}@run ${run} -> $dest"
}

# 通道 2：Generic Packages API（回退，需 PAT）。
packages_download() {
  local token="$1"
  local owner version url tmp
  owner="${GITHUB_REPOSITORY%%/*}"
  version="${GITHUB_SHA::7}"
  url="${GITHUB_SERVER_URL}/api/packages/${owner}/generic/${name}/${version}/${name}.tar.gz"

  tmp="$(mktemp)"
  trap 'rm -f "$tmp"' EXIT
  curl -sfS --retry 3 --connect-timeout 15 \
    -H "Authorization: token ${token}" -o "$tmp" "$url"

  mkdir -p "$dest"
  tar -xzf "$tmp" -C "$dest"
  ls -lah "$dest"
  echo "artifact 下载解包完成（packages）: ${owner}/${name}@${version} -> $dest"
}

if [ -n "${ACTIONS_RUNTIME_TOKEN:-}" ]; then
  native_download
else
  legacy_token="${ARTIFACT_TOKEN:-${CLONE_TOKEN:-}}"
  [ -n "$legacy_token" ] || {
    echo "需要 ACTIONS_RUNTIME_TOKEN（原生 artifact 服务），或 ARTIFACT_TOKEN / CLONE_TOKEN" >&2
    exit 2
  }
  packages_download "$legacy_token"
fi
