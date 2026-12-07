#!/usr/bin/env bash
# 安装仓颉 SDK 与 stdx（替代 Zxilly/setup-cangjie@v3）。
#
# 原 action 本体与 SDK 都要从境外拉取，国内自托管 runner 上经常把整个 job
# 拖死在 Setup Cangjie。URL 改走仓库变量 vars.CANGJIE_URL / vars.STDX_URL
# （国内源，与 client-next job 的手动安装样板同源）。
#
# 对 setup-cangjie 的调用方契约：
#   - cjc/cjpm 进入 PATH（写 GITHUB_PATH）；
#   - 注入 CANGJIE_STDX_PATH_STATIC（指向 <stdx 根>/linux_x86_64_cjnative/static，
#     其下是 stdx/ 扁平目录）与 CANGJIE_STDX_PATH（写 GITHUB_ENV，直接指向该扁平
#     目录），原 "Export CANGJIE_STDX_PATH" step 的 ${CANGJIE_STDX_PATH_STATIC}/stdx
#     继续可用且与 setup-cangjie 同层级。
set -eux

CANGJIE_URL="${CANGJIE_URL:?需要仓库变量 CANGJIE_URL}"
STDx_URL="${STDx_URL:?需要仓库变量 STDx_URL}"
PREFIX="${CANGJIE_INSTALL_PREFIX:-/opt}"

if command -v sudo >/dev/null 2>&1; then
  SUDO=sudo
else
  SUDO=
fi
# apt 源走 aliyun 内网 mirror，索引偶发损坏；apt-prepare.sh 带重试与切源。
bash "$(dirname "${BASH_SOURCE[0]}")/apt-prepare.sh"
command -v wget >/dev/null 2>&1 || $SUDO apt-get install -y --no-install-recommends wget
command -v unzip >/dev/null 2>&1 || $SUDO apt-get install -y --no-install-recommends unzip

fetch() {
  # cangjie-lang.cn 鉴权下载链路很慢：900s 窗口 ×2 次都不够，且 -qO 每次重试
  # 从头下载、进度不作数（run 1607 orm-test/server-test 实测 17m 失败）。
  # 改用 wget -c 断点续传：4 个 900s 窗口累计最多 60 分钟，进度跨窗口累积。
  # 关键：先清掉上一轮 job 残留在共享 /tmp 的半包——runner 复用工作区，
  # -c 续到陈旧文件会拼出损坏 tar（run 1609 orm-test 实测 tar 解包失败）。
  rm -f "$2"
  for i in 1 2 3 4; do
    if timeout 900 wget -c -qO "$2" "$1"; then
      return 0
    fi
    echo "::warning::下载 $1 第 $i 次窗口超时/失败（断点续传，继续下一个窗口）"
    sleep 5
  done
  echo "::error::下载 $1 连续 4 个窗口（共约 60 分钟）未完成"
  return 1
}

verify_tarball() {
  # 续传/截断都可能产出损坏包：解包前先验证一次，坏则删掉重新整包下载一轮。
  case "$2" in
    *.zip) verify_cmd=(unzip -tqq "$2") ;;
    *)     verify_cmd=(tar -tzf "$2") ;;
  esac
  if ! "${verify_cmd[@]}" >/dev/null 2>&1; then
    echo "::warning::$2 完整性校验失败（疑似损坏的续传包），删除后重新下载"
    rm -f "$2"
    timeout 900 wget -c -qO "$2" "$1"
  fi
}

rm -rf "$PREFIX/cangjie" "$PREFIX/stdx-root"
mkdir -p "$PREFIX"

fetch "$CANGJIE_URL" /tmp/lanlu-cangjie.tar.gz
verify_tarball "$CANGJIE_URL" /tmp/lanlu-cangjie.tar.gz
tar --no-same-owner --no-same-permissions -xzf /tmp/lanlu-cangjie.tar.gz -C "$PREFIX"
# tar 根含 cangjie/（envsetup.sh、bin/ 等），对齐 client-next 的解包布局。

fetch "$STDx_URL" /tmp/lanlu-stdx.zip
verify_tarball "$STDx_URL" /tmp/lanlu-stdx.zip
mkdir -p "$PREFIX/stdx-root/.extract"
unzip -q /tmp/lanlu-stdx.zip -d "$PREFIX/stdx-root/.extract"
# zip 根布局未知（有的带 stdx/ 顶层目录，有的直接是 linux_x86_64_cjnative/），
# 统一归一成 $PREFIX/stdx-root/stdx/...，保证 ${STATIC}/stdx 恒成立。
if [ -d "$PREFIX/stdx-root/.extract/stdx" ]; then
  mv "$PREFIX/stdx-root/.extract/stdx" "$PREFIX/stdx-root/stdx"
  rm -rf "$PREFIX/stdx-root/.extract"
else
  mkdir -p "$PREFIX/stdx-root/stdx"
  mv "$PREFIX/stdx-root/.extract/"* "$PREFIX/stdx-root/stdx/"
  rmdir "$PREFIX/stdx-root/.extract"
fi

test -x "$PREFIX/cangjie/bin/cjc"
test -d "$PREFIX/stdx-root/stdx/linux_x86_64_cjnative/static/stdx"

if [ -n "${GITHUB_ENV:-}" ]; then
  # 层级必须与 Zxilly/setup-cangjie 一致（.github/workflows/build.yml 的
  # "Export CANGJIE_STDX_PATH" 注释）：CANGJIE_STDX_PATH_STATIC 指向 .../static，
  # 调用方 step 取 ${CANGJIE_STDX_PATH_STATIC}/stdx 得到含 stdx.*.cjo / libstdx*.a
  # 的扁平目录。manifest 的 bin-dependencies.path-option = ["${CANGJIE_STDX_PATH}"]
  # 与 ignite 的同名配置都按这一层级解析 stdx 二进制依赖。
  # 此前写成 $PREFIX/stdx-root，CI 实际得到 /opt/stdx-root/stdx（其下才是
  # linux_x86_64_cjnative/static/stdx），高出两级，cjpm 解析不到 stdx：
  # server-test 报 "root package 'ignite' imports package 'stdx.compress.zlib'
  # in its source code, but it is not added as a dependency"（run 1839/1843）。
  STDX_STATIC="$PREFIX/stdx-root/stdx/linux_x86_64_cjnative/static"
  echo "CANGJIE_STDX_PATH_STATIC=$STDX_STATIC" >> "$GITHUB_ENV"
  echo "CANGJIE_STDX_PATH=$STDX_STATIC/stdx" >> "$GITHUB_ENV"
  # 与 setup-cangjie / envsetup.sh 对齐：SDK 自带可执行文件（cjpm/cjc 等）运行时
  # 需要 libcangjie-runtime.so 等共享库（在 runtime/lib/<target>），cjfmt/cjlint
  # 需要 tools/lib。原 Zxilly/setup-cangjie 会注入 CANGJIE_HOME 与 LD_LIBRARY_PATH；
  # 国内化替换脚本只写了 PATH，导致 server-test/orm-test 的 `cjpm update` 直接报
  # "cjpm: error while loading shared libraries: libcangjie-runtime.so"（run 1839）。
  # 保留步骤内已有的 LD_LIBRARY_PATH（如 client-next 的 lwp 路径）。
  SDK_ROOT="$PREFIX/cangjie"
  lib_path=""
  for d in "$SDK_ROOT/runtime/lib/linux_x86_64_cjnative" "$SDK_ROOT/tools/lib"; do
    if [ -d "$d" ]; then
      lib_path="${lib_path:+$lib_path:}$d"
    fi
  done
  if [ -n "${LD_LIBRARY_PATH:-}" ]; then
    lib_path="${lib_path:+$lib_path:}$LD_LIBRARY_PATH"
  fi
  echo "CANGJIE_HOME=$SDK_ROOT" >> "$GITHUB_ENV"
  echo "LD_LIBRARY_PATH=$lib_path" >> "$GITHUB_ENV"
fi
if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$PREFIX/cangjie/bin" >> "$GITHUB_PATH"
  # cjpm/cjdb/cjfmt 在 <sdk>/tools/bin，不在 <sdk>/bin：只导出 bin 会让后续步骤
  # 报 "cjpm: command not found"（exit 127）。实测 Gitea run 3167/3169 的
  # orm-test「Run csorm tests」与 server-test「Resolve dependencies and guard lock」
  # 都是这句。
  echo "$PREFIX/cangjie/tools/bin" >> "$GITHUB_PATH"
fi
"$PREFIX/cangjie/bin/cjc" --version
