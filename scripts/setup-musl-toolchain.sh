#!/usr/bin/env bash
# 安装 lanlu-mcp 静态 musl 构建所需的工具链。
#
# CI 与本地手动搭建共用此脚本（issue #18）。需要兼容两类环境：
#   - 裸 runner（Gitea/GitHub）：没有 Rust 工具链，rustup 装到 $HOME/.cargo；
#   - 预装镜像（CNB 的 rust:*-slim）：CARGO_HOME=/usr/local/cargo，rustup 在
#     /usr/local/cargo/bin，且不保证存在 $HOME/.cargo/env。
# 注意：PATH 不跨 shell，每个新 shell（含 CI 的后续 step）仍要自行加载
#   . "$HOME/.cargo/env"
set -eux

# CI runner 有 sudo；root 容器（issue #18 的复现环境）通常没有。
if command -v sudo >/dev/null 2>&1; then
  SUDO=sudo
else
  SUDO=
fi

# apt 源走 aliyun 内网 mirror，索引偶发损坏（run 1586 mcp job 实测）；
# apt-prepare.sh 带重试并在损坏时切 TUNA 镜像。
bash "$(dirname "${BASH_SOURCE[0]}")/apt-prepare.sh"
$SUDO apt-get install -y --no-install-recommends musl-tools curl zip

# 预装 Rust 的镜像先把工具链 bin 补回 PATH：调用方若经 `bash -lc` 启动（例如
# 旧的 CNB stage 或交互式 shell），Debian 的 /etc/profile 会为 root 重写 PATH，
# 把 /usr/local/cargo/bin 丢掉，于是报 rustup: command not found（issue #18）。
# 这里不依赖 login shell，也不依赖 env 文件里的内容。
for dir in "${CARGO_HOME:-}" "$HOME/.cargo" /usr/local/cargo; do
  if [ -n "$dir" ] && [ -x "$dir/bin/rustup" ]; then
    export PATH="$dir/bin:$PATH"
    break
  fi
done

# runner/容器镜像不带 Rust 工具链，rustup/cargo 需自装（run 983/986 教训）。
# 已有 rustup 的镜像跳过安装，但继续走 source + target add，保证两种环境一致。
if ! command -v rustup >/dev/null 2>&1; then
  # CI 服务器在国内：优先 rsproxy（字节）镜像拉 rustup-init 与工具链，
  # 镜像不可达时回退官方源（GitHub runner 上同样可用，只是稍慢）。
  rsproxy_install() {
    curl --proto '=https' --tlsv1.2 -fsSL --max-time 20 \
      -o /tmp/lanlu-rustup-init.sh https://rsproxy.cn/rustup-init.sh || return 1
    export RUSTUP_DIST_SERVER="${RUSTUP_DIST_SERVER:-https://rsproxy.cn}"
    # rsproxy 镜像的是 static.rust-lang.org 整站布局：/dist/... 与 /rustup/dist/...
    # （写成 /rustup/update 会 404，rustup-init 拉不到安装器，2026-11-29 实测）
    export RUSTUP_UPDATE_ROOT="${RUSTUP_UPDATE_ROOT:-https://rsproxy.cn/rustup}"
    sh /tmp/lanlu-rustup-init.sh -y --profile minimal
  }
  official_install() {
    echo "回退官方源安装 rustup"
    unset RUSTUP_DIST_SERVER RUSTUP_UPDATE_ROOT
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
  }
  rsproxy_install || official_install
  # 注意顺序：先把工具链 bin 加进 PATH 再校验——否则刚装好的 rustup 找不到，
  # 会误触发 official_install 重复安装（run 1597 cli job 实测：rsproxy 装好
  # 却被误判失败，回退官方源后被墙挂死）。
  export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
  command -v rustup >/dev/null 2>&1 || official_install
fi

# crates.io 国内镜像（rsproxy sparse index）。仅当没有任何 cargo 配置时写入，
# 不覆盖镜像预装（rust:*-slim）或本机/GitHub runner 上已有的源配置。
if [ ! -f "${CARGO_HOME:-$HOME/.cargo}/config.toml" ] \
   && [ ! -f "${CARGO_HOME:-$HOME/.cargo}/config" ]; then
  mkdir -p "${CARGO_HOME:-$HOME/.cargo}"
  cat > "${CARGO_HOME:-$HOME/.cargo}/config.toml" <<'TOML'
[source.crates-io]
replace-with = 'rsproxy-sparse'

[source.rsproxy-sparse]
registry = "sparse+https://rsproxy.cn/index/"

[net]
git-fetch-with-cli = true
TOML
fi

# rustup 默认把 env 写到 $HOME/.cargo/env；预装镜像用的是 ${CARGO_HOME}/env 且
# 不保证存在，上面已显式补过 PATH，这里只在文件存在时 source。
if [ -f "$HOME/.cargo/env" ]; then
  . "$HOME/.cargo/env"
fi

rustup target add x86_64-unknown-linux-musl
