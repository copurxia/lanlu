#!/usr/bin/env bash
# 安装 lanlu-mcp 静态 musl 构建所需的工具链。
#
# CI 与本地手动搭建共用此脚本（issue #18）：Debian/Ubuntu 镜像不带 Rust
# 工具链，musl-tools 只提供 musl libc/musl-gcc，rustup/cargo 必须单独引导安装。
# 注意：PATH 不跨 shell，每个新 shell（含 CI 的后续 step）都要重新执行
#   . "$HOME/.cargo/env"
set -eux

# CI runner 有 sudo；root 容器（issue #18 的复现环境）通常没有。
if command -v sudo >/dev/null 2>&1; then
  SUDO=sudo
else
  SUDO=
fi

$SUDO apt-get update
$SUDO apt-get install -y --no-install-recommends musl-tools curl

# runner/容器镜像不带 Rust 工具链，rustup/cargo 需自装（run 983/986 教训）。
# 已有 rustup 的镜像跳过安装，但继续走 source + target add，保证两种环境一致。
if ! command -v rustup >/dev/null 2>&1; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
fi

. "$HOME/.cargo/env"
rustup target add x86_64-unknown-linux-musl
