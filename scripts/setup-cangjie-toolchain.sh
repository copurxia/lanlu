#!/usr/bin/env bash
# 安装仓颉 SDK 与 stdx（cjv 版本管理器，https://github.com/Zxilly/cjv）。
#
# 替代 Zxilly/setup-cangjie@v3 与 vars.CANGJIE_URL/vars.STDX_URL 直链下载：
# 版本固定进仓库根的 cangjie-sdk.toml（channel = "nightly-1.3.0-alpha.20261226001009" +
# components = ["stdx"]），与 toolchain/versions.toml 的 server/desktop = 1.3.0
# 对齐。升级 SDK 时改 cangjie-sdk.toml 并提交，不再依赖仓库变量
# （仓库变量只有 owner 能改，且历史上漂移到 1.1.0-beta.24 导致 lint 门禁必红）。
#
# 对调用方的契约保持不变：
#   - cjc/cjpm 进入 PATH（写 GITHUB_PATH）；
#   - 注入 CANGJIE_HOME、LD_LIBRARY_PATH，以及 CANGJIE_STDX_PATH_STATIC（指向
#     <stdx 根>/static，其下是 stdx/ 扁平目录）与 CANGJIE_STDX_PATH（直接指向该
#     扁平目录）。manifest 的 bin-dependencies.path-option = ["${CANGJIE_STDX_PATH}"]
#     与 ignite 的同名配置都按这一层级解析 stdx 二进制依赖。
#
# 为什么固定 cjv 本体版本：GitCode 镜像的 latest/download 不提供制品，
# install.sh 只有带 --version（→ download/<tag>）才可用；固定版本也让 CI 可复现。
# 镜像不可用时回退 GitHub 源（runner 可 clone github.com/WasmEdge，说明 GitHub
# 出口可用，只是偶发抖动）。
set -euxo pipefail

CJV_VERSION="${CJV_VERSION:-v0.5.1}"
# CJV_HOME 必须为绝对路径。默认放 $HOME/.cjv：宿主直跑的串行 job 可复用已下载
# 的 SDK；容器 job 的 HOME 是临时的，等价于每次重新下载（与旧脚本解包到 /opt
# 的行为一致，无回归）。
CJV_HOME="${CJV_HOME:-$HOME/.cjv}"
export CJV_HOME
export CJV_CONFIG_FILE="${CJV_CONFIG_FILE:-$CJV_HOME/settings.toml}"
# 由脚本自己写 PATH（GITHUB_PATH），不要让安装器改 shell profile。
export CJV_NO_PATH_SETUP=1
# cangjie-lang.cn 是慢链路：旧脚本用 4×900s 的 wget -c 窗口兜底。cjv 默认
# 180s×3 太短，放宽到 900s×4（与旧预算同量级；job 自身的 timeout 仍是上限）。
export CJV_DOWNLOAD_TIMEOUT="${CJV_DOWNLOAD_TIMEOUT:-900}"
export CJV_MAX_RETRIES="${CJV_MAX_RETRIES:-4}"
mkdir -p "$CJV_HOME"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [ ! -f "$REPO_ROOT/cangjie-sdk.toml" ]; then
  echo "::error::缺少 $REPO_ROOT/cangjie-sdk.toml（SDK 版本固定文件）" >&2
  exit 1
fi

# wget/unzip 仅在缺失时安装；apt 源走 aliyun 内网 mirror（apt-prepare.sh 带重试与切源）。
if ! command -v wget >/dev/null 2>&1 || ! command -v unzip >/dev/null 2>&1; then
  bash "$REPO_ROOT/scripts/apt-prepare.sh"
  if command -v sudo >/dev/null 2>&1; then SUDO=sudo; else SUDO=; fi
  $SUDO apt-get install -y --no-install-recommends wget unzip
fi

# 1) 安装 cjv 本体（固定版本）。runner 出口对 GitCode/GitHub 的 release 资源域名
#    偶发 "Recv failure: Connection reset by peer"（run 1847：build 容器内两源在
#    10 秒内相继被重置），单次失败不代表源不可用——两源交替，最多 4 次。
#    容器 job 的 HOME 是临时的，每次都要重新下载 cjv 本体，这里必须稳。
if [ ! -x "$CJV_HOME/bin/cjv" ]; then
  installed=0
  for attempt in 1 2 3 4; do
    if [ $((attempt % 2)) -eq 1 ]; then
      source_args="--mirror"; source_name=GitCode
    else
      source_args=""; source_name=GitHub
    fi
    echo "cjv 安装第 $attempt 次（源：$source_name）"
    if wget -qO- https://cjv.zxilly.com/install.sh \
         | sh -s -- $source_args --version "$CJV_VERSION" -y --default-toolchain none --no-modify-path; then
      installed=1
      break
    fi
    echo "::warning::cjv 安装失败（$source_name），$((attempt * 10))s 后换源重试"
    sleep $((attempt * 10))
  done
  if [ "$installed" -ne 1 ]; then
    echo "::error::cjv 本体安装失败（GitCode/GitHub 各重试 2 次）" >&2
    exit 1
  fi
fi
export PATH="$CJV_HOME/bin:$PATH"
cjv --version

# 2) 按 cangjie-sdk.toml 安装工具链与 stdx（幂等；缺包立即失败，而不是拖到
#    第一次 cjpm 调用时才隐式下载）。镜像构建默认从 GitCode 取版本清单；
#    清单源不可用时回退 GitHub raw（CJV_DIST_SERVER 的清单路径为 <base>/versions.json）。
if ! cjv install -c stdx; then
  echo "::warning::GitCode 清单不可用，回退 GitHub 清单源"
  export CJV_DIST_SERVER="https://raw.githubusercontent.com/Zxilly/cangjie-version-manifest/refs/heads/master"
  cjv install -c stdx
fi
# doctor 要在 envsetup 之前跑：envsetup 会把 SDK 直连目录放到 PATH 最前，
# 而 doctor 期望 PATH 命中 <CJV_HOME>/bin 的代理入口（这里两者都合法，
# 只是 doctor 的检查口径按代理入口设计）。
cjv doctor

# 3) 导出运行环境。envsetup 输出 CANGJIE_HOME / PATH / LD_LIBRARY_PATH /
#    CANGJIE_STDX_PATH_DYNAMIC / CANGJIE_STDX_PATH_STATIC。
eval "$(cjv envsetup)"
test -x "$CANGJIE_HOME/bin/cjc"
test -d "$CANGJIE_STDX_PATH_STATIC/stdx"

if [ -n "${GITHUB_ENV:-}" ]; then
  {
    echo "CANGJIE_HOME=$CANGJIE_HOME"
    echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-}"
    echo "CANGJIE_STDX_PATH_STATIC=$CANGJIE_STDX_PATH_STATIC"
    echo "CANGJIE_STDX_PATH=$CANGJIE_STDX_PATH_STATIC/stdx"
  } >> "$GITHUB_ENV"
fi
if [ -n "${GITHUB_PATH:-}" ]; then
  # runner 逐行 prepend：最后写入的最先命中。直接 SDK 目录优先于 cjv 代理入口，
  # 与旧脚本行为一致（所有 job 使用同一固定版本）。
  {
    echo "$CJV_HOME/bin"
    echo "$CANGJIE_HOME/tools/bin"
    echo "$CANGJIE_HOME/bin"
  } >> "$GITHUB_PATH"
fi
"$CANGJIE_HOME/bin/cjc" --version
