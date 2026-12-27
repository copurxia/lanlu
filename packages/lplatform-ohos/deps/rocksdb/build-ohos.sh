#!/usr/bin/env bash
# 交叉编译真实 RocksDB（v8.9.1，C++ 库 + C API）与 lanlu_rocksdb_bridge（版本探测桥）
# 供 OHOS/aarch64 引擎使用。产物落到 ohos-stubs/（build-ohos.sh 会打进 HAP）。
#
# 历史：这里曾经是自写的 in-memory/file-backed C API 模拟层；现已删除，
# 改为直接交叉编译上游 RocksDB 源码（与宿主 Ubuntu 24.04 的 8.9.1 对齐）。
#
# 用法：bash packages/lplatform-ohos/deps/rocksdb/build-ohos.sh [bridge.so 输出路径]
# 依赖：OHOS 命令行工具（common-ohos.sh 解析）与 curl/tar；源码与构建缓存在
#       $CN_OHOS_RES/rocksdb-src，可重复执行（增量构建）。
set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common-ohos.sh"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../../../.." && pwd)
RES=${CN_OHOS_RES:-/workspace/lanlu/.research-ohos}
SRC=${ROCKSDB_SRC:-$RES/rocksdb-src}
VER=8.9.1
ROCKSDB_DIR=$SRC/rocksdb-$VER
BUILD=$ROCKSDB_DIR/build-ohos
STUBS=${OHOS_STUBS:-$RES/ohos-stubs}
OUT=${1:-$STUBS/liblanlu_rocksdb_bridge.so}
CMAKE_BIN=$OHOS_NATIVE_SDK/build-tools/cmake/bin
NINJA=$CMAKE_BIN/ninja
JOBS=${JOBS:-$(nproc 2>/dev/null || echo 4)}

mkdir -p "$SRC" "$STUBS" "$(dirname "$OUT")"
export PATH="$CMAKE_BIN:$PATH"

# ── 1) 上游 RocksDB 源码（缓存在 $SRC，缺失才下载）────────────────────────
if [ ! -d "$ROCKSDB_DIR" ]; then
  TARBALL=$SRC/rocksdb-$VER.tar.gz
  [ -f "$TARBALL" ] || curl -fsSL --max-time 180 -o "$TARBALL" \
    "https://github.com/facebook/rocksdb/archive/refs/tags/v$VER.tar.gz"
  tar xzf "$TARBALL" -C "$SRC"
fi

# ── 2) 交叉编译 librocksdb.so（aarch64-linux-ohos，真实 RocksDB 8.9.1）──────
# 只启用引擎实际用到的能力：默认列族/自定义列族、WriteBatch/DeleteRange、
# 迭代器、快照、乐观事务、Bloom Filter。桌面 openBalanced 用 NO_COMPRESSION，
# 因此关闭所有压缩库，避免额外交叉编译依赖。关闭测试/工具/JNI 以缩短构建。
"$CMAKE_BIN/cmake" -S "$ROCKSDB_DIR" -B "$BUILD" -G Ninja \
  -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
  -DCMAKE_C_COMPILER="$OHOS_LLVM_BIN/clang" \
  -DCMAKE_CXX_COMPILER="$OHOS_LLVM_BIN/clang++" \
  -DCMAKE_AR="$OHOS_LLVM_BIN/llvm-ar" \
  -DCMAKE_RANLIB="$OHOS_LLVM_BIN/llvm-ranlib" \
  -DCMAKE_STRIP="$OHOS_LLVM_BIN/llvm-strip" \
  -DCMAKE_SYSROOT="$OHOS_SYSROOT" \
  -DCMAKE_C_FLAGS="--target=aarch64-linux-ohos --sysroot=$OHOS_SYSROOT -O2 -fPIC" \
  -DCMAKE_CXX_FLAGS="--target=aarch64-linux-ohos --sysroot=$OHOS_SYSROOT -O2 -fPIC" \
  -DCMAKE_SHARED_LINKER_FLAGS="--target=aarch64-linux-ohos --sysroot=$OHOS_SYSROOT" \
  -DCMAKE_EXE_LINKER_FLAGS="--target=aarch64-linux-ohos --sysroot=$OHOS_SYSROOT" \
  -DCMAKE_BUILD_TYPE=Release \
  -DPORTABLE=1 -DFAIL_ON_WARNINGS=OFF \
  -DWITH_GFLAGS=OFF -DWITH_JEMALLOC=OFF -DWITH_LIBURING=OFF -DWITH_NUMA=OFF -DWITH_TBB=OFF \
  -DWITH_SNAPPY=OFF -DWITH_LZ4=OFF -DWITH_ZLIB=OFF -DWITH_BZ2=OFF -DWITH_ZSTD=OFF \
  -DROCKSDB_BUILD_SHARED=ON -DUSE_RTTI=1 \
  -DWITH_TESTS=OFF -DWITH_BENCHMARK_TOOLS=OFF -DWITH_CORE_TOOLS=OFF -DWITH_TOOLS=OFF \
  -DWITH_TRACE_TOOLS=OFF -DWITH_EXAMPLES=OFF -DWITH_JNI=OFF -DWITH_ALL_TESTS=OFF >/dev/null
"$NINJA" -C "$BUILD" rocksdb-shared -j "$JOBS"

ROCKSDB_SO=$BUILD/librocksdb.so.$VER
[ -f "$ROCKSDB_SO" ] || { echo "ERROR: RocksDB 构建未产出 $ROCKSDB_SO" >&2; exit 1; }
cp -f "$ROCKSDB_SO" "$STUBS/librocksdb.so.$VER"
ln -sf "librocksdb.so.$VER" "$STUBS/librocksdb.so.8"
ln -sf "librocksdb.so.$VER" "$STUBS/librocksdb.so"
"$OHOS_LLVM_BIN/llvm-strip" --strip-unneeded "$STUBS/librocksdb.so.$VER" 2>/dev/null || true

# ── 3) 真实版本桥：编译 rocksdb_ffi 的 lanlu_rocksdb_bridge.c ─────────────
# 桥只读 <rocksdb/version.h> 暴露版本宏，并在 RocksDB < 9 时为 Cangjie 侧
# 提供快照序列号兜底；不再在 OHOS 侧伪造任何 RocksDB C API 符号。
BRIDGE_SRC=$REPO/packages/rocksdb_ffi/native/lanlu_rocksdb_bridge.c
[ -f "$BRIDGE_SRC" ] || { echo "ERROR: 缺少版本桥源码 $BRIDGE_SRC" >&2; exit 1; }
"$OHOS_LLVM_BIN/clang++" --target=aarch64-linux-ohos --sysroot="$OHOS_SYSROOT" \
  -std=c++17 -O2 -fPIC -shared \
  -I"$ROCKSDB_DIR/include" \
  -x c++ "$BRIDGE_SRC" -L"$STUBS" -Wl,-rpath-link,"$STUBS" -lrocksdb \
  -o "$OUT" -Wl,-soname,liblanlu_rocksdb_bridge.so

echo "built $STUBS/librocksdb.so.$VER (RocksDB $VER)"
echo "built $OUT"
