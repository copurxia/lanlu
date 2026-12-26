#!/usr/bin/env bash
# Cross-compile the libass bridge C shim for aarch64-linux-ohos.
# 产物落到 ohos-stubs（build-ohos.sh 随后把它打进 HAP），不再写入 x86 宿主共用的 native/ 目录。
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common-ohos.sh"
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
SRC="$ROOT/packages/libass_ffi/native/lanlu_ass_bridge.c"
OUT=${1:-${OHOS_STUBS:?}/liblanlu_ass_bridge.so}
RES=${CN_OHOS_RES:-/workspace/lanlu/.research-ohos}
FT_INC=${FREETYPE_INCLUDE_DIR:-$(_lp_first_dir \
  "$RES/sdl3_ttf-src/external/freetype/include" \
  "$RES/sdl3-ohos/prefix-single/include/freetype2" || true)}
if [ -z "$FT_INC" ]; then
  echo "ERROR: 找不到 FreeType 头（设置 FREETYPE_INCLUDE_DIR）" >&2
  exit 1
fi
mkdir -p "$(dirname "$OUT")"
"$OHOS_CLANG" --target=aarch64-linux-ohos --sysroot="$OHOS_SYSROOT" -O2 -fPIC \
  -I"$FT_INC" -shared "$SRC" -o "$OUT" \
  -L"${OHOS_STUBS:?}" -lass -lfreetype -lfribidi -lharfbuzz \
  -Wl,-soname,liblanlu_ass_bridge.so
echo "built $OUT"
