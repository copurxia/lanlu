# Issue #31 审查记录

审查范围：`tools/check-lint.py`、`tools/lint-baseline.toml`、`tests/test_lint_gate.py`、
`.gitea/workflows/build.yaml` 的 lint 接线、`docs/testing-roadmap.md` §9.3。

## 自查结论

| 维度 | 结论 |
| --- | --- |
| 变更范围 | 只动 lint 门禁、其测试、CI 接线与对应文档；未改产品源码、依赖、锁文件 |
| 正确性 | 基线持平不判红；新增文件格式/lint 违规判红。存量计数只报告（Phase 3 ratchet 暂缓） |
| 错误处理 | 工具缺失/非零退出/超时/报告缺失/baseline 缺失/版本不符/TOML 非法均 exit 2 并写 config_error 报告；base 不可解析显式告警并跳过新增文件规则（fail-open） |
| 安全 | 无密钥；`subprocess` 传参数组、无 `shell=True`；不写源码（cjfmt 只改临时副本）；报告只含仓库内文件路径与工具输出 |
| 性能 | 本机真实运行约 30–60s（cjlint 为主）；报告归一化改为纯字符串路径处理，避免 FUSE 上逐条 `Path.resolve()`（实测挂住数分钟） |
| 兼容性 | 纯 stdlib、Python ≥3.11（`tomllib`）；CI 为 3.12；命令/版本与 GitHub quality job 对齐（cjfmt 1.2.0 / cjlint 1.2.0） |
| CI 门禁 | `client-next-test` 已有 SDK，新增文件违规 → marker 不写 → `ci-summary` failed → `ci-required` 红；报告 `if: always()` 上传 soft-fail |

## 关键设计取舍

1. **为什么不在 guards**：issue 依赖项允许"装 SDK 或挪到已有 SDK 的 job"。guards 是
   always 运行、10 分钟预算的 L0 门禁，国内 SDK 下载会拖红所有 PR；`client-next-test`
   只在 `plan.desktop` 时运行，而新增/修改 `apps/desktop/**/*.cj` 必然触发该分组。
2. **范围与 GitHub 一致**：只 lint `apps/desktop/src` + `build.cj`，避免在 Phase 2
   引入全仓 945 个 `.cj` 的 10 分钟级任务；服务端/`packages/**` 扩展点已在 design
   记录。
3. **计数基线而非逐文件基线**：按 issue 要求"按包计数冻结"，但存量计数只报告。
   实测 cjlint 1.2.0 的跨文件规则输出顺序相关（G.FUN.03 在 `net/` 与 `img/` 的
   孪生测试文件间移动），G_NAM/G_EXP 也受绝对路径/文件集影响；Phase 3 ratchet
   若按精确计数判红会误伤，故暂缓并在 roadmap 记录。
4. **基线必须来自干净树**：主 worktree 的 `apps/desktop/src/ui/embedded_logo.cj`
   是 gitignore 的生成物，会多 2 条 lint；baseline 用 `git archive HEAD` 的干净
   导出生成，CI checkout（`git clean -ffdxq` 后、构建前）与之对应。
5. **fail-open 只用于 base 不可用**：与 `tools/check-new-tests.py` 的仓库惯例一致；
   存量计数仍会出现在报告里。baseline 缺失/版本不符则 fail-closed，避免静默放行。

## 测试证据

- `python3 -m unittest tests.test_lint_gate -v`：28 例通过（纯逻辑、baseline 往返、
  临时 git 仓新增/删除/改名、fake 工具端到端、workflow 静态契约、版本对齐）。
- `python3 -m unittest discover -s tests`：140 例通过（含 test_ci_plan /
  test_ci_china / test_ci_wait_statuses 等既有策略守卫）。
- `python3 -m unittest discover -s tools/xtask/tests -t .`：99 例通过。
- `python3 tools/check-docs-consistency.py`、`python3 tools/check-deps.py`、
  `python3 tools/check-new-tests.py`、`check-layering.sh`、`check-no-sdl.sh`、
  `check-no-file-bridge.sh`：全部通过。
- `python3 -m tools.xtask doctor --json`：errors 0（2 条环境 warning）。
- `python3 -m tools.xtask plan --github-matrix --base HEAD --include-worktree`：
  `.gitea/**` 属 CONFIG_PREFIXES → 全量矩阵，desktop=true，因此本 PR 的 CI 会实际
  执行 lint 步骤（若 runner 可用）。
- 真实工具链（1.2.0）：
  - 干净树（`git archive HEAD`，排除 gitignore 生成物）基线持平：exit 0，
    `status=passed`，format 67 / lint 1345 与 baseline 逐项相等；
  - 同一干净树连续跑两次 cjlint：两次均 1345 条、issue 集合零差异（同树可复现）；
  - `/tmp` 临时 git 仓新增脏文件（格式坏 + `public let` 未声明类型）：exit 1，
    `new_file_format` 与 `new_file_lint` 同时命中，存量计数变化只出现在 notes；
  - 工具版本与 baseline 不符：exit 2，`status=config_error`（fake 工具用例）。
- 未运行 `cjpm test` / `xtask test --changed`：本 lane 不改产品源码；改动
  `.gitea/**` 会触发 xtask 全量矩阵，重型 Cangjie 测试由正常 PR CI 承担。不把
  未执行的测试写成通过。

## 未完成 / 风险

- Gitea 首次真实 run 尚未发生（本 lane 未 push）；若 CI 的 `vars.CANGJIE_URL` 指向
  不同的工具链版本，脚本以 exit 2 显式失败并上传报告（按报告重跑 `--write-baseline`）；
  若是同版本号的不同构建，计数差异只进 notes，不影响门禁。
- 新增文件规则依赖 base 可解析；分支首次 push（before 全零）会跳过该规则并告警，
  PR run 仍会执行。
- 目录改名会让旧 baseline 条目变 stale、新目录计数从 0 起算；由于存量只报告，
  只产生 note，不判红，但建议重生成 baseline。
- 全仓 lint（server/packages）不在本 issue 范围，属后续 Phase 2 扩展项。

## 后续建议

1. 观察首次 Gitea run 的 `lint-report`，确认 CI 工具构建与 baseline 一致。
2. Phase 3 按 package ratchet 暂未启用（cjlint 1.2.0 跨文件输出顺序相关）；待规则白名单
   或指纹归一化后再收紧，需同步更新 baseline 与本文档。
3. 视桌面 lint 稳定性，把 GitHub quality job 也切到同一脚本，消除双份命令。
