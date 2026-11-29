# Issue #23 方案设计

## 总体

沿用 `tools/xtask` 既有契约，把"计划 → 执行 → 汇总"拆成 CI 的三个层次，全部落在
`.gitea/workflows/build.yaml` 内，不新增 workflow、不复制测试命令：

| 层 | 载体 | 职责 |
| --- | --- | --- |
| plan | `plan` job + `xtask plan` | 计算 affected 闭包、输出 per-job 布尔、写 `plan.json` / `matrix.json` artifact |
| execute | 既有 job（按 plan 门控） | 跑原生测试命令；成功打标记；`if: always()` 写 `summary.json` 并上传 |
| aggregate | `ci-required` job + `xtask gate-result` | 聚合 `needs` 结果、`summary.json` 与 plan，单一退出码 |

## 文件清单

| 文件 | 变更 |
| --- | --- |
| `tools/xtask/affected.py` | 新增 `CI_GROUPS`、`ci_groups()`；`build_plan` 增加 `mode` / `fallback` / `ci`；matrix 输出增加 `ci` / `mode` / `fallback`；空计划（非 docs 改动）自动回退全量 |
| `tools/xtask/cli.py` | `plan` 增加 `--full`、`--write-plan DIR`、`--github-output FILE`；`gate-result` 增加 `--needs`、`--plan`、`--require-job`、`--allow-empty-summaries`；新增 `summary` 子命令 |
| `tools/xtask/gate.py` | `evaluate_gate()` 支持 needs / plan / required jobs；输出 `failed_jobs` / `required_jobs_not_passed` |
| `tools/xtask/graph.py` | 注册 `lanlu-platform-wayland`（cargo test）与 `lplatform-ohos`（静态 selftest）目标 |
| `tools/xtask/tests/test_plan.py` | 覆盖 `--full` / `--write-plan` / `--github-output` / 空计划回退 |
| `tools/xtask/tests/test_gate.py` | 覆盖 needs 失败、plan 要求但 job 跳过、summary + job 双通道 |
| `tools/xtask/tests/test_real_repo_closure.py`（新） | 用真实仓库包图验证 10 个曾漏包的闭包与 docs/无关改动 |
| `.gitea/workflows/build.yaml` | `on` 改为 `push(main,nightly)` + `pull_request(paths-ignore docs)`；新增 `plan` / `wayland-test` / `ci-required` job；既有 job 加 plan 门控与 summary |
| `tests/test_ci_plan.py`（新） | 静态契约：触发、plan 门控、summary、ci-required 聚合、wayland 测试、无境外 action |
| `docs/issues/23/*` | 需求 / 设计 / 测试 / 审查记录 |

## plan 契约

`python3 -m tools.xtask plan --github-matrix --base <sha>` 保持 stdout 只输出 matrix JSON
（warnings 仍走 stderr），新增：

```json
{
  "cangjie": [{"pkg": "lbase", "root": "packages/lbase", "status": "planned"}],
  "clients": [{"target": "web:frontend", "root": "apps/web", "status": "not_configured"}],
  "ci": {
    "orm": false, "server": false, "build": true, "desktop": true, "mcp": false,
    "web": true, "mobile": false, "extension": false, "wayland": false, "guards": true
  },
  "mode": "affected",
  "fallback": null
}
```

- `--full`：选中包图全部目标，`mode=full`，`fallback="requested_full"`
  （workflow 可传 `--fallback-reason base_unavailable|planner_error` 区分原因）。
- 空计划回退：changed 非空、无 docs 改动、affected 为空（包图漂移/未知路径）→
  自动全量，`fallback="empty_non_docs"`。纯 docs / `*.md` 保持空计划。
- `--write-plan DIR`：原子写 `plan.json`（完整计划）与 `matrix.json`（stdout 同款）。
- `--github-output FILE`：写 `orm=true`…`guards=true`、`full=`、`mode=`，供
  `$GITHUB_OUTPUT` 消费。workflow 先写临时文件，成功后才 append 到 `$GITHUB_OUTPUT`，
  避免失败回退时留下半截输出。

`CI_GROUPS` 与 job 的映射（`gate.py` 的 `PLAN_JOB_MAP`）：

| 分组 | 归属目标 | job |
| --- | --- | --- |
| `orm` | `csorm`, `csorm_macros`, `postgresql_driver` | `orm-test` |
| `server` | `lanlu` | `server-test` |
| `build` | `lanlu`, `lcodec`, `web:frontend` | `build` |
| `desktop` | `lanlu_client_next` | `client-next-test` |
| `mcp` | `mcp` | `mcp` |
| `wayland` | `lanlu-platform-wayland` | `wayland-test` |
| `web` / `mobile` / `extension` | 各自 target | 独立 workflow（信息输出） |
| `guards` | `lplatform-ohos`, `lwp`, `ohos`, `sdl_stub_ffi`, `xtask` | `guards`（L0 始终运行） |

依赖闭包保证 10 个漏包落到门控：`lbase`/`lcodec`/`lwindow`/`lwp`/`lgpu`/`portcheck`/
`sdl_stub_ffi` → 反向闭包含 `lanlu_client_next`（`desktop`）或 `lcodec`/`lanlu`（`build`）；
`lplatform-ohos` → guards（始终）；`lplatform-wayland` → 新增 wayland job；
`lpack-ohos`（target id `ohos`）→ guards 平台守卫（无包内测试，见 requirements 边界）。

## 包图补齐

- `packages/lplatform-wayland`：此前只有 `Cargo.toml`，`build_graph` 只注册 `apps/mcp`。
  新增 cargo target `lanlu-platform-wayland`，tests 为 `cargo test --quiet`（cwd 包内）。
- `packages/lplatform-ohos`：没有 manifest。新增静态 target `lplatform-ohos`，
  tests 为 `bash packages/lplatform-ohos/selftest/run-tests.sh`（cwd 根，和 guards 一致）。
- 其余 8 个包原本就在 `cjpm` 包图中；`lpack-ohos` 无测试文件，状态保持
  `not_configured`，但会出现在 matrix / plan 中。

## summary 契约

新命令：

```bash
python3 -m tools.xtask summary \
  --target server-test --status passed|failed|infra_error|config_error|skipped \
  --out target/test-results/summary.json [--message ...]
```

输出与 `xtask test` 相同的 schema（`version/run_id/status/targets/warnings/errors`），
`status` 由 `summary_exit_code()` 统一推导，退出码同 schema。

workflow 模式（不依赖 `steps.*.outcome` 等表达式上下文）：

1. 测试步骤全部成功后在测试步骤末尾 `touch target/test-results/.<job>-ok`
   （或单独一个默认 `if: success()` 的标记步骤），并把 `ran=true` 写入
   `$GITHUB_OUTPUT`，作为 job output 暴露给 `ci-required`
   （Gitea 把 skipped job 报成 success，需要执行证据）。
2. 最终 `if: always()` 的 "Write and upload summary" 步骤读标记文件；
   有标记 → `passed`，否则 → `failed`（job 已经红了，summary 只做取证）。
3. 同一 job 上传 `summary-<job>` artifact（Packages API，soft-fail）。

`git clean -ffdxq` 在每次 checkout 清掉旧标记，避免复用工作区串状态。

## ci-required 契约

**不使用 `needs`**。Gitea/Forgejo 已知问题：job 的 `needs` 指向被 `if` 跳过的 job
时，即使本 job 写 `if: always()` 也不会被调度（go-gitea#27906；修复
PR #29464/#31070 未覆盖本实例；run 1678 实测永远 Blocked by required conditions）。

```text
ci-required (无 needs，timeout 40m)
  1. checkout + 自己重算 plan（与 plan job 相同的 base 逻辑，失败回退全量）
  2. python3 scripts/ci_wait_statuses.py --sha $GITHUB_SHA --out target/ci/needs.json
     - 轮询 GET /api/v1/repos/{repo}/commits/{sha}/status
     - 只取 "Build / <job>" 上下文（9 个 job，排除 ci-required 自身）
     - success + description 含 skipped → result=skipped；failure/error → failure
     - 全部非 pending 才返回；超时（2100s）→ timed_out（fail-closed）
  3. 下载 summary-*（缺失只 warning）
  4. xtask gate-result --summary target/ci-summaries --needs needs.json
       --plan plan.json --require-job plan --require-job guards --allow-empty-summaries
```

1. 判定优先级：summary `config_error`(2) > `infra_error`(3) > failed/必要 job 未成功(1)
   > quarantine_only(4) > passed(0)。job 结果 `failure/cancelled/timed_out/startup_failure`
   一律 1；plan 要求但 job `skipped` 一律 1（防止 `if` 写错导致静默漏测）。
2. `package`（镜像构建）不在 `PLAN_JOB_MAP` 中，PR push 都只由 workflow 总结果体现
   失败；快速门禁不等待镜像构建。
3. 聚合结果（needs/plan/gate）上传为 `ci-gate` artifact，便于审计。
4. 各测试 job 的 `ran=true` job output 仍保留：它是"真跑过"的第二证据，未来若
   恢复 needs 模式可直接使用；当前 gate 以 commit status 为主。

## 触发模型

```yaml
on:
  push:
    branches: [main, nightly]
  pull_request:
```

- 分支 push 不再跑重型 build（改由 PR run 承担）；`nightly` / `main` push 保持全量。
- **不用 `paths-ignore` 跳过 docs-only PR**：required check 若整个 workflow 被跳过会长期
  pending。docs-only PR 照常进入 plan，输出空矩阵后只跑 plan / guards / ci-required。
- extension/cli/client 三个 workflow 的触发不变（各自已有 path 过滤或独立队列）。

## 回滚

- 代码层：`git revert` 本分支 commit；xtask 新增参数均为可选，旧命令行为不变
  （`plan --base` 仍可用）。
- CI 层：把 `build.yaml` 的 `on` 恢复为 `[push]`，删除 `ci-required` / `plan` /
  `wayland-test` 的 `needs`/`if` 即可回到"全量 + 各自 job"模式。
- summary / plan artifact 是附带产物，rollback 不依赖它们。

## 替代方案与取舍

- **新开 `pr-gate.yml`**：隔离性好，但 issue 明确要求受现有 guards/job 聚合，且会与
  build.yaml 重复克隆/工具链；否决。
- **plan 输出完整矩阵、GitHub `fromJSON` 消费**：Gitea 单 runner 不需要多机矩阵，
  且 job 级 `if` 用扁平 `outputs` 更稳；矩阵仍作为 artifact 入库供审计。
- **每 job 直接 `gate-result` 自判**：无法看到其它 job 结论；否决。
