# CI 国内化：runner 与流水线的境外依赖治理

CI 服务器位于国内，直连境外（github.com / nodejs.org / docker.io / sh.rustup.rs /
crates.io 等）不可靠：轻则下载慢，重则 job 在 `Set up job` 阶段整体失败
（2026-11-29 全线复现：三个 workflow 的所有 job 都挂在 Set up job，3s~1m30s 不等）。

本文记录两层治理：仓库内（已落地）与 runner 宿主机（需要运维操作）。

## 仓库内已落地（`.gitea` 侧）

| 境外依赖 | 原形式 | 现形式 |
| --- | --- | --- |
| `actions/upload-artifact@v3` ×5、`download-artifact@v3` ×1 | uses: 境外拉取 + GitHub Artifact API | `scripts/upload-artifact.sh` / `download-artifact.sh`，首选本实例**原生 artifact 服务**（`/api/actions_pipeline/...`，用 runner 注入的 `ACTIONS_RUNTIME_TOKEN`，无需 secret）；仅当该 token 缺失时回退 Generic Packages API（`/api/packages/{owner}/generic/...`） |
| `Zxilly/setup-cangjie@v3` ×3 | uses: 境外拉取 + SDK 境外下载 | `scripts/setup-cangjie-toolchain.sh`，URL 取仓库变量 `vars.CANGJIE_URL` / `vars.STDX_URL`（国内源，client-next job 已在用） |
| `actions/setup-node@v4` ×2 | uses: + nodejs.org | npmmirror（`npmmirror.com/mirrors/node/`）钉版本解包 |
| `actions/setup-python@v5` ×1 | uses: 境外拉取 | 系统 python3（guards 只用标准库），缺失时 apt 安装 |
| `sh.rustup.rs` + `static.rust-lang.org` | curl 境外 | rsproxy.cn 优先、官方源兜底（`scripts/setup-musl-toolchain.sh` 与 build.yaml lgpu job） |
| crates.io | 默认源 | rsproxy sparse index（脚本写 `~/.cargo/config.toml`，已有配置则不覆盖） |
| registry.npmjs.org（pnpm / corepack / npm -g） | 默认源 | `COREPACK_NPM_REGISTRY` / `npm_config_registry` = `registry.npmmirror.com` |

`.github/` 侧不动：GitHub 托管 runner 无此网络问题，保留官方 action 与默认源；
`scripts/setup-musl-toolchain.sh` 在 GitHub 上优先 rsproxy 也可用（不可达自动回退官方）。

## 仍残留的境外依赖（phase 2，待迁移）

- `docker/setup-buildx-action@v3` / `docker/login-action@v3` / `docker/build-push-action@v6`
  （build.yaml package job，共 4 个 uses:）：action 本体仍境外拉取。镜像层已由
  buildkitd-config-inline 指向国内 mirror（run 1680 教训）。迁移方向：改为本地
  `docker build` / `docker push` 脚本（需复刻 buildx builder 管理与 registry cache 语义）。
- `git clone https://github.com/WasmEdge/WasmEdge`（client-next job）：已有 300s
  看门狗 + 单次重试；可改为镜像仓库后移除。

## runner 宿主机 checklist（仓库外，需要运维）

1. **job 镜像国内可拉**：act_runner 的 labels（`ubuntu-latest` 等）若映射到 Docker
   Hub / ghcr 镜像，在宿主机 `dockerd` 配置 registry-mirrors（云厂商加速器或自建
   mirror），或把 label 改指国内/自建 registry：
   ```toml
   # act_runner config.yaml
   labels:
     - "ubuntu-latest:docker://registry.example.com/act/ubuntu:24.04"
   ```
2. **job container 镜像**：build.yaml `build` job 用
   `container: ubuntu:26.04@sha256:...`（docker.io 按 digest 拉取），同样依赖宿主机
   registry-mirrors；部分 mirror 不支持 digest 拉取，验证不通过时改为自建镜像引用。
3. **Actions 缓存目录**：act_runner 在 Set up job 阶段把 `uses:` 的 action 下载到
   本地 cache；磁盘清理或换盘后首次运行会重新全量拉取，避开高峰或提前预热。

## 需要配置的 secrets / 变量

| 名称 | 用途 | 权限要求 |
| --- | --- | --- |
| `ARTIFACT_TOKEN`（secret） | **仅回退通道**用：`ACTIONS_RUNTIME_TOKEN` 缺失时 upload/download-artifact.sh 才走 Packages API | package:write。**正常情况不需要配**：自动 token 没有 package 写权限（forgejo/forgejo#3571，v16 才计划支持），但原生 artifact 服务用的是 run 级临时凭证，不走 package registry |
| `NIGHTLY_SYNC_TOKEN`（secret） | merge-window workflow 每周回流 main | repo main 写权限 |
| `vars.CANGJIE_URL` / `vars.STDX_URL`（仓库变量） | setup-cangjie-toolchain.sh | 国内可直连的 SDK / STDx 下载地址 |
