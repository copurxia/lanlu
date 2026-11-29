#!/usr/bin/env bash
# 替代 actions/download-artifact@v3（原因同 scripts/upload-artifact.sh）。
# 从 Forgejo Generic Packages API 取回 scripts/upload-artifact.sh 打包的
# {name}.tar.gz 并解包到目标目录。
#
# 用法: download-artifact.sh <name> <dest-dir>
# 凭证: 优先 ARTIFACT_TOKEN，回退 CLONE_TOKEN。
set -euo pipefail

name="${1:?usage: $0 <name> <dest-dir>}"
dest="${2:?usage: $0 <name> <dest-dir>}"

token="${ARTIFACT_TOKEN:-${CLONE_TOKEN:-}}"
[ -n "$token" ] || { echo "需要 ARTIFACT_TOKEN 或 CLONE_TOKEN" >&2; exit 2; }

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
echo "artifact 下载解包完成: ${owner}/${name}@${version} -> $dest"
