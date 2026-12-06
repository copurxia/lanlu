# AGENTS.md — AI 代理协作条款

> 本文件是 AI 代理（Codex / Claude / Cursor 等）在本仓库工作的**提交前条款**单一事实源。
> `CLAUDE.md` 在 `.gitignore` 中（个人配置不入库）；本机有 CLAUDE.md 的代理请让它
> 指向本文件，仓库不维护共享的 CLAUDE.md 副本。
> 条款全文见 `docs/testing-roadmap.md` §9.2 / §9.4。

## 提交前必须（六条）

提交前必须：

1. 改动后运行 `python3 -m tools.xtask fmt --check`、`lint --changed`、`test --changed`。
2. 触碰 workflow、xtask、contracts、toolchain、依赖规则时，必须运行 `just ci`。
3. 失败先读 `target/test-results/*.xml` 与 `summary.json`，按 test_id/file/line 定位。
4. 禁止用 skip、注释断言、降低阈值来"修复"失败；quarantine 必须带 owner 和到期日。
5. 不得修改 `.gitignore` 隐藏必需依赖，不得新增嵌套 Git 仓库。
6. 不能确认基础设施失败时，不得把断言失败归因于 flaky。

## flaky / quarantine 规则（§9.4）

- **flaky 复跑**：同一用例 24 小时内最多自动复跑一次；**连续 2 次同结果**才允许隔离。
  单次失败不得作为隔离依据。
- **quarantine 标记**：Cangjie 侧用 `@Tag("Quarantine")`，其他语言用等价机制（vitest
  `describe.skip` + `TODO(quarantine)` 注释、pytest `@pytest.mark.quarantine`）。
  **必须同时给出**：
  - owner（人名/账号，不能写 "ai"）；
  - 到期日（`YYYY-MM-DD`，逾期未修复应解除隔离让失败重新可见）；
  - 关联 issue（跟踪修复）。
- 隔离不是修复：到期日到了必须恢复用例并面对失败，或由 owner 决定延长并说明理由。

## 修改受保护路径

以下路径的改动需要 owner 审批（见 `CODEOWNERS`；分支保护未开启前至少要在 PR/说明里
@owner 确认）：

- `.github/workflows/**`、`.gitea/workflows/**`
- `tools/xtask/**`
- `contracts/**`
- `toolchain/**`
- `justfile`
- `tools/deps-rules.toml`

## 其他约束

- `cjpm.lock` 必须入库；CI 中 `cjpm update` 仅作为依赖获取步骤保留，其后必须跑
  `git diff --exit-code -- cjpm.lock`，漂移即失败。
- 工具链以 `toolchain/` 为单一事实源；workflow、manifest、lock 由 `doctor` 校验。
- 覆盖率 ratchet：`xtask coverage --ratchet` 只允许上升或持平；下降需显式
  `--allow-drop` 并记录理由。
