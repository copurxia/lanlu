# Issue #31 需求分析：lint advisory 接入 Gitea 并建存量 baseline

来源：`docs/testing-roadmap.md` §9.3（Phase 1 → Phase 2）。上游 issue：
<https://git.copur.xyz/copur/lanlu/issues/31>。

## 问题

- `cjfmt`/`cjlint` 目前只在 GitHub 桌面侧 `client-next.yml` 的 quality job 里
  advisory 运行（`continue-on-error`），Gitea 侧完全没有 lint。
- GitHub 侧只统计 issue 数、不落 baseline；`apps/desktop` 存量格式偏差与 lint
  issue 无法区分"存量"与"本次新增"，因此 §9.3 的 Phase 2 无法落地。
- Gitea 的 `guards` job 没有仓颉工具链，且 `timeout-minutes: 10`；直接在其中安装
  SDK 会把 L0 门禁拖成 SDK 下载时长（国内链路单次可达数十分钟）。

## 验收标准（来自 issue，逐条落地口径）

1. **guards 产出 lint 报告 artifact 且不红 CI**
   - 产出机器可读报告：cjfmt 逐文件 diff + cjlint 原始 JSON + 汇总 JSON。
   - 存量问题（baseline 内）只报告、不判红。
   - 工具链落在本 issue 允许的"挪到已有 SDK 的 job"：`client-next-test` 已有
     1.2.0 SDK，lint 步骤前置于编译/测试；不新增 job，也不再装一套 SDK。
   - artifact 名 `lint-report`，`if: always()` 上传，上传失败不影响 job（soft-fail）。
2. **baseline 入库；新增文件违规 → 红，存量不计**
   - `tools/lint-baseline.toml` 按仓颉包（目录）冻结 `format` / `lint` 计数。
   - 相对 base 新增的 `.cj` 文件：任何格式 diff 或 lint issue → 失败（红）。
   - 存量只报告不判红：当前计数与 baseline 的差异写入报告和 summary，但不影响
     退出码。Phase 3 的按包 ratchet 暂缓——实测 cjlint 1.2.0 的跨文件规则
     （G.FUN.03 在 `net/` 与 `img/` 的孪生测试文件之间移动）与 G_NAM/G_EXP
     规则对目录绝对路径敏感，计数不可稳定复现；强行 ratchet 会误红。
   - 只修不减分不要求更新 baseline（避免无意义 churn）；可选提示收紧。
3. **命令/版本与 GitHub 桌面侧对齐**
   - cjfmt：`-d <staging> -c apps/desktop/cangjie-format.toml`，与 GitHub 的
     "复制到临时目录再格式化 + diff" 完全同款。
   - cjlint：`-f apps/desktop/src -r json -o <report>`。
   - 版本：`toolchain/versions.toml` 的 desktop 值（1.2.0），与 GitHub quality job
     的 `setup-cangjie` 版本、baseline 的 `toolchain` 字段三方一致（测试锁定）。

## 边界 / 非目标

- Phase 2 的 lint 范围与 GitHub 一致：`apps/desktop/src` + `apps/desktop/build.cj`。
  服务端/`packages/**` 的 lint 覆盖是后续项，不在本 issue 伪造"已全局门禁"。
- 不修改 GitHub workflow：两者共享同一套命令/版本，靠静态契约测试防漂移。
- 不自动格式化源码、不修改存量代码、不把 baseline 数字当"修复"。
- 不新增 workflow、不新增 job、不引入新的 runner 资源。

## 假设

- `client-next-test` 由 `plan.desktop` 门控；只要 PR 新增/修改 `apps/desktop/**`
  的 `.cj` 文件，xtask 包图就会选中 `lanlu_client_next`，lint 必然执行。
- SDK 压缩包的 `cjfmt`/`cjlint` 可能位于 `cangjie/tools/bin`（本地 1.2.0 SDK 实测），
  不一定在 `PATH` 上；脚本从 `cjc` 位置反推 SDK 根目录并补齐 `PATH`/`LD_LIBRARY_PATH`。
- `cjlint` 在固定 1.2.0 下对同一源码输出稳定；计数基线只在工具链升级时重算。
- PR 事件可用 `github.event.pull_request.base.sha`；push 事件可用
  `github.event.before`（全零表示新分支，跳过新增文件判定并告警）。

## 风险

- baseline 与工具链版本强绑定：升级 1.2.0 → 新版本必须重跑
  `--write-baseline` 并提交，否则脚本以 config error（exit 2）拒绝比较。
- cjlint 1.2.0 的跨文件规则输出顺序相关（同一份源码换文件系统/文件集后，
  同一条 G.FUN.03 可能在孪生测试文件间移动）；因此存量计数只报告，Phase 3
  ratchet 需等工具输出可复现。新增文件规则不受此影响。
- 本机主 worktree 的 `apps/desktop/src/ui/embedded_logo.cj` 是 gitignore 的生成物，
  不进入干净 checkout；baseline 必须从 `git archive` 的干净树生成，避免冻结生成物
  的计数。
- `cjlint` 对 98 个桌面源文件约 30–60s（本机 1.2.0 实测）；client-next-test 预算内，
  但会让该 job 在 lint 通过后继续原有 13 分钟级流程。
- 新增文件判定依赖 base 可解析；基础设施拿不到 base 时 fail-open（告警 + 跳过
  新增文件规则），与 `tools/check-new-tests.py` 的仓库惯例一致，不阻断整条 CI。
