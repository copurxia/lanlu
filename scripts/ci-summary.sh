#!/usr/bin/env bash
# issue #23：CI job 统一产出 summary.json 并上传（Packages API，soft-fail）。
#
# 用法: ci-summary.sh <target-id> <marker-file> [summary-dir]
#
# 约定：job 的所有测试/门禁步骤成功后创建 marker 文件；marker 缺失即判 failed。
# 这样不依赖 `steps.<id>.outcome` / `job.status` 等 Actions 表达式上下文，
# Gitea act_runner 版本差异不会把绿 job 误判成红。
set -uo pipefail

target="${1:?usage: $0 <target-id> <marker-file> [summary-dir]}"
marker="${2:?usage: $0 <target-id> <marker-file> [summary-dir]}"
out_dir="${3:-target/test-results}"
mkdir -p "$out_dir"

message=""
if [ -f "$marker" ]; then
  status=passed
else
  status=failed
  message="marker missing: $marker（job 的测试或前置步骤失败/被取消）"
fi

python3 -m tools.xtask summary --target "$target" --status "$status" \
  --out "$out_dir/summary.json" --message "$message"
rc=$?

bash scripts/upload-artifact.sh "summary-$target" --soft-fail "$out_dir/summary.json" || true

if [ "$rc" -ne 0 ]; then
  exit "$rc"
fi
[ "$status" = passed ] || exit 1
exit 0
