#!/usr/bin/env bash
# 替代 actions/upload-artifact@v3：action 本体需从境外拉取，国内自托管 runner
# 经常整体挂在 Set up job（2026-11-29 全线复现）。产物打成单个 tar.gz，经
# Forgejo Generic Packages API 上传：
#   PUT /api/packages/{owner}/generic/{name}/{version}/{name}.tar.gz
# 下载配套 scripts/download-artifact.sh。注意 retention-days 不再生效
# （generic 包无保留期），需要清理时手动删包或后续加清理 job。
#
# 用法: upload-artifact.sh <name> [--soft-fail] [--allow-empty] <path>...
#   path 可为文件、目录（递归打包）或 glob（如 dist/*.zip）。
#   --allow-empty 对齐 if-no-files-found: warn：无匹配文件时告警退出 0。
#   --soft-fail 上传失败（如 401 reqPackageAccess，需配 ARTIFACT_TOKEN）时打
#     ::error:: 标注但退出 0——产物是锦上添花，不烧掉整条 CI；要严格模式
#     去掉该参数即可。
# 凭证: 优先 ARTIFACT_TOKEN（带 package:write 的 PAT）；未配置回退
#   CLONE_TOKEN（Actions 默认 token，若 scope 不够会 401 reqPackageAccess）。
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

token="${ARTIFACT_TOKEN:-${CLONE_TOKEN:-}}"
if [ -z "$token" ]; then
  echo "需要 ARTIFACT_TOKEN 或 CLONE_TOKEN（401 reqPackageAccess 时配置带 package:write 的 PAT secret）" >&2
  exit 2
fi
owner="${GITHUB_REPOSITORY%%/*}"
version="${GITHUB_SHA::7}"
url="${GITHUB_SERVER_URL}/api/packages/${owner}/generic/${name}/${version}/${name}.tar.gz"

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

# 测试/本地演练用：只验证打包（含多文件同目录），不访问 Packages API。
if [ "${UPLOAD_ARTIFACT_DRY_RUN:-0}" = "1" ]; then
  echo "dry-run: 跳过上传 $name（$(basename "$out")）"
  exit 0
fi

# --max-time 600：单次 PUT 硬上限；--connect-timeout 15；重试 2 次。
# run 1607 mcp job 实测无总超时的 PUT 会磨 15 分钟然后失败。
if curl -sfS --retry 2 --connect-timeout 15 --max-time 600 -X PUT \
    -H "Authorization: token ${token}" \
    --upload-file "$out" "$url"; then
  echo "artifact 上传完成: ${owner}/${name}@${version}"
elif [ "$soft_fail" -eq 1 ]; then
  echo "::error::artifact $name 上传失败（多为 401 reqPackageAccess：给仓库配 secrets.ARTIFACT_TOKEN，PAT 带 package:write）。本次 CI 继续通过，产物未保留。"
  exit 0
else
  echo "::error::artifact $name 上传失败" >&2
  exit 1
fi
