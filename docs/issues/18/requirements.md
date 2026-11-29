# Issue #18 需求分析：musl 构建环境准备失败（rustup: command not found）

## 问题描述

手动在容器内准备 `lanlu-mcp` 的 musl 构建环境时，按直觉只执行 `apt-get install musl-tools zip` 后直接运行 `rustup target add x86_64-unknown-linux-musl`，得到 `bash: rustup: command not found`。

**根因**：Debian/Ubuntu 容器镜像不带 Rust 工具链。`musl-tools` 只提供 musl libc 与 `musl-gcc` 包装器，不提供 `rustup`/`cargo`。CI 里正确的顺序是先通过 `https://sh.rustup.rs` 引导安装 rustup，再 `. "$HOME/.cargo/env"` 注入 PATH，最后添加 musl target。

## 真实失败点（2026-11-29 更正）

上述归因只覆盖「手动搭建 / 无 Rust 的裸 runner」。原始日志实际来自 CNB 的 `.cnb.yml`
mcp 流水线（命令为 `musl-tools zip`、无 `sudo`、`bash -lc`），而该流水线已经声明
`image: rust:1.98.1-slim`：

- 该镜像自带 rustup/cargo，位于 `/usr/local/cargo/bin`（`CARGO_HOME=/usr/local/cargo`）；
- 但它基于 Debian trixie，`/etc/profile` 会为 root 无条件重写 `PATH`，
  `bash -lc`（login shell）把 `/usr/local/cargo/bin` 丢掉，于是 `rustup`/`cargo`
  都找不到（exit 127）；
- 因此修复点还包括 `.cnb.yml`：mcp 流水线改用非 login shell，并显式补回
  `CARGO_HOME/bin`；共享脚本需兼容预装镜像，不再假设 `$HOME/.cargo/env` 一定存在。

## 验收标准

1. 手动搭建 musl 构建环境有一条**可直接复制执行**、顺序正确（先 rustup、后 target）的操作指引。
2. 指引覆盖关键注意点：每个新 shell 都要重新 `. "$HOME/.cargo/env"`（PATH 不跨 shell），构建命令对齐 CI（`CC_x86_64_unknown_linux_musl=musl-gcc cargo build --release --target x86_64-unknown-linux-musl`），rustup 默认安装位置。
3. 本地手动步骤与 CI 单一来源：CI 的 "Install musl toolchain" step 改为调用同一脚本，消除两处配方漂移风险。
4. CI 行为保持等价：仍安装 `musl-tools`+`curl`+`zip`、安装 rustup、添加 musl target；不改变后续 Build/Test/Package 步骤。
5. 所有持有 musl 安装步骤的 workflow（Gitea `cli.yaml`/`build.yaml`，GitHub `cli.yml`/`build.yml`）保持一致。
6. 校验脚本语法与指引内容的可测试断言（静态测试）通过，不提交产物/凭证。
7. CNB `.cnb.yml` 的 mcp 流水线不再依赖 login shell 的 `PATH`：Install/Build step 能直接使用镜像自带的 rustup/cargo，且只改脚本或 `.cnb.yml` 时也会触发该流水线。

## 边界与非目标

- 不修改 `apps/mcp` 的 Rust 源码、`Cargo.toml`、`Cargo.lock`。
- 不改变 CI 触发方式、runner 镜像、artifact 内容。
- 不执行破坏性命令；脚本仅安装工具链，不清理用户环境。
- 不在本 lane 中合并分支、部署或触发额外 CI run。

## 风险

- 脚本在 CI 中用 `sudo apt-get`；本地容器常以 root 运行且无 `sudo`（issue 正文的手动命令无 `sudo`）。脚本需兼容两种场景。
- 若脚本用 `curl | sh` 安装 rustup，需保留 `--proto '=https' --tlsv1.2` 安全参数，与现有 CI 一致。
- 验证受环境限制：当前沙箱 `cargo`/`rustup`/`cjc` 均缺失，无法真正跑完整 musl 编译；以静态测试（bash -n、内容断言）+ CI 实跑为准，并明确记录。

## 假设

1. issue 的两个建议选项可同时采纳（脚本 + README 指引），因为二者互补：脚本提供单一来源，README 提供可发现性。
2. 以 `apps/mcp/README.md` 增补「手动搭建 musl 构建环境」小节作为用户入口；不改动根 README。
3. 脚本路径选择仓库根 `scripts/setup-musl-toolchain.sh`（issue 建议路径），CI 从仓库根以 `bash scripts/setup-musl-toolchain.sh` 调用。
4. 脚本需支持 `sudo` 不存在时的 root 直接调用，并允许 `CARGO_HOME`/`RUSTUP_HOME` 已由环境指定时保持用户设置。
5. 沙箱无外网/工具链时只做静态验证，不伪造编译结果。
