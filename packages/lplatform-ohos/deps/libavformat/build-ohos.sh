#!/usr/bin/env bash
# Cross-compile the FFmpeg probe/extract bridge C shim for aarch64-linux-ohos.
# 产物落到 ohos-stubs（build-ohos.sh 随后把它打进 HAP），不再写入 x86 宿主共用的 native/ 目录。
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common-ohos.sh"
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
SRC="$ROOT/packages/libavformat_ffi/native/lanlu_avformat_bridge.c"
OUT=${1:-${OHOS_STUBS:?}/liblanlu_avformat_bridge.so}
FFSRC=${FFMPEG_SRC:-/workspace/tmp/ffsrc}
FFLIB=${FFMPEG_LIB_DIR:-${OHOS_STUBS:?}/ffmpeg}
if [ ! -f "$FFSRC/libavformat/avformat.h" ]; then
  echo "ERROR: 找不到 ffmpeg 头目录 $FFSRC（设置 FFMPEG_SRC）" >&2
  exit 1
fi
mkdir -p "$(dirname "$OUT")"
"$OHOS_CLANG" --target=aarch64-linux-ohos --sysroot="$OHOS_SYSROOT" -O2 -fPIC \
  -I"$FFSRC" -shared "$SRC" -o "$OUT" \
  -L"$FFLIB" -lavformat -lavcodec -lavutil \
  -Wl,-soname,liblanlu_avformat_bridge.so
echo "built $OUT"
