#!/usr/bin/env bash
# apt 前置：带重试的 apt-get update；镜像源损坏时切国内镜像重试。
#
# 背景（2026-11-29 nightly run 1586 mcp job）：runner 镜像的 apt 源指向
# mirrors.cloud.aliyuncs.com（阿里云内网 mirror），索引偶发 "File has
# unexpected size / Mirror sync in progress"，apt-get update 直接非零退出，
# 把整个安装步骤拖死。这里先带 Acquire::Retries 重试，仍失败则把源切到
# 清华 TUNA（兼容 deb822 与传统 sources.list 两种格式）再试。
set -eux

if command -v sudo >/dev/null 2>&1; then
  SUDO=sudo
else
  SUDO=
fi

APT_OPTS=(-o Acquire::Retries=3 -o Acquire::http::Timeout=20)

apt_update() {
  $SUDO apt-get update "${APT_OPTS[@]}"
}

switch_to_tuna() {
  # 只换 Ubuntu 官方源与 aliyun 内网源；其他自定义源不动。
  for f in /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list \
           /etc/apt/sources.list.d/*.list; do
    [ -f "$f" ] || continue
    $SUDO cp -n "$f" "$f.bak-apt-prepare" 2>/dev/null || true
    $SUDO sed -i \
      -e 's#http://mirrors\.cloud\.aliyuncs\.com/ubuntu#https://mirrors.tuna.tsinghua.edu.cn/ubuntu#g' \
      -e 's#https://mirrors\.cloud\.aliyuncs\.com/ubuntu#https://mirrors.tuna.tsinghua.edu.cn/ubuntu#g' \
      -e 's#http://archive\.ubuntu\.com/ubuntu#https://mirrors.tuna.tsinghua.edu.cn/ubuntu#g' \
      -e 's#http://security\.ubuntu\.com/ubuntu#https://mirrors.tuna.tsinghua.edu.cn/ubuntu#g' \
      -e 's#http://cn\.archive\.ubuntu\.com/ubuntu#https://mirrors.tuna.tsinghua.edu.cn/ubuntu#g' \
      "$f"
  done
}

if ! apt_update; then
  echo "::warning::apt-get update 首次失败（疑似 mirror 索引损坏/抖动），切换 TUNA 镜像重试"
  switch_to_tuna
  apt_update
fi
