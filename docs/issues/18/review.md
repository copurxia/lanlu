# Issue #18 审查记录

## 自查范围

- 变更 diff（4 个 workflow、README、新脚本、新测试、issue 文档）
- AGENTS.md / docs/worktree.md / scripts/worktree.sh：仓库中不存在（已按 `docs/issue-pipeline.md` skill 使用 `.agents/worktrees/issue-18` lane 隔离）
- 错误处理、安全性、性能、兼容性

## 发现与处置

| 检查项 | 结论 |
| --- | --- |
| 安装顺序（rustup 先于 target add） | ✅ 脚本中先引导安装，再 `. "$HOME/.cargo/env"`，再 `rustup target add`；测试用 `text.index` 断言顺序 |
| PATH 跨 shell | ✅ 脚本内 source 仅影响自身进程；Build/Test step 原有 `. "$HOME/.cargo/env"` 全部保留，测试断言保留 |
| sudo 兼容 | ✅ `command -v sudo` 探测；CI runner 用 sudo，root 容器直接 apt-get；无硬编码 sudo |
| 幂等性 | ✅ rustup 已存在时跳过引导，仍 source + add target；重复运行安全 |
| 失败即停 | ✅ `set -eux`，与既有 CI 一致；不会“半装”后继续 |
| 传输安全 | ✅ 保留 `curl --proto '=https' --tlsv1.2`，未降级；无可信上下文外的 token/password |
| Git checkout 工作目录 | ✅ 四个 workflow 的 checkout step 均在仓库根（Gitea `git checkout` 到 `$GITHUB_WORKSPACE`，GitHub `actions/checkout@v4` 默认仓库根），`bash scripts/...` 相对路径可解析 |
| workflow YAML 结构 | ✅ 只替换 `run` 块内容，缩进与 step 结构未变；无其他 Rust 步骤被误改（Gitea build.yaml 的 lgpu native rustup 是独立配方，保留） |
| 路径过滤触发 | ⚠️ `cli.yaml/cli.yml` 的 `paths: ["apps/mcp/**"]`，本 PR 改动 `scripts/**`/workflows/README，可能不触发 cli PR run；Gitea/GitHub build 为 `on: [push]`，push 时会跑含 mcp job 的 build，可验证脚本。需在 PR/issue 说明 |
| 测试覆盖 | ✅ 7 例静态测试覆盖顺序、单一来源、PATH、sudo、README、脚本语法；沙箱无 Rust 工具链，编译验证留给 CI，不伪造 |
| 与 issue 无关文件 | ✅ 未改 Rust 源码/Cargo 文件；未提交产物、凭证、SQLite、日志 |
| 回滚 | ✅ 单 commit 可 revert；脚本不改动用户既有工具链之外的系统状态 |

## 追加修复审查（2026-11-29）

原始日志来自 `.cnb.yml` 的 mcp 流水线，之前的四处 workflow 并非失败点。追加审查：

| 检查项 | 结论 |
| --- | --- |
| 真实失败点 | ✅ 日志命令（`musl-tools zip`、无 sudo、`bash -lc`）与 `.cnb.yml` mcp stage 一致；已核对 `rust:1.98.1-slim` 的 base layer `/etc/profile` 会为 root 重写 PATH |
| 非 login shell | ✅ Install/Build 改 `bash -c`；Package 只做 cp/zip，无工具链依赖，保持原样 |
| 预装镜像兼容 | ✅ 脚本探测 `${CARGO_HOME}/bin` 等路径；`$HOME/.cargo/env` 改为存在才 source |
| 触发条件 | ✅ `ifModify` 增加 `.cnb.yml`、`scripts/setup-musl-toolchain.sh` |
| 测试 | ✅ 新增 2 例 CNB 静态断言；脚本断言增加 CARGO_HOME 兼容 |

## 审查结论

通过（无阻塞问题）。风险项只有「cli path filter 可能不触发 PR run」和「沙箱无法本地编译验证」，均已在 PR/issue 中明示。

## 可运行的检查命令

```bash
bash -n scripts/setup-musl-toolchain.sh          # 通过
python3 -m unittest discover -s tests -v         # 7/7 OK
python3 -m unittest discover -s tools/xtask/tests -v  # 30/30 OK（基线）
```
