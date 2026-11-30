# Issue #23 测试用例与执行记录

## 测试策略

分三层，全部不依赖仓颉/Node 工具链，可在沙箱与 CI 直接运行：

| 层 | 文件 | 覆盖 |
| --- | --- | --- |
| 计划 / 闭包 | `tools/xtask/tests/test_plan.py`、`test_real_repo_closure.py` | affected 输出、`--full`、`--write-plan`、`--github-output`、空计划回退、10 个曾漏包 |
| 聚合门禁 | `tools/xtask/tests/test_gate.py`、`test_summary.py` | needs 失败/取消、plan 要求但 job 跳过、summary schema、`--allow-empty-summaries` |
| workflow 契约 | `tests/test_ci_plan.py`、`tests/test_ci_china.py` | 触发模型、plan 门控、summary 步骤、`ci-required` 聚合、无境外 action |

先写测试并确认失败，再实现到全绿（红→绿顺序见下）。

## 用例清单

### 计划 / 闭包

1. `test_01_docs_change_yields_empty_arrays`：docs 改动 → 空 matrix。
2. `test_02_lbase_change_uses_downstream_closure`：`lbase` 改动 → 闭包含 `lanlu`? 否，
   含 `lbase/lcodec/lwindow/lanlu_client_next`，不含 `portcheck`（合成仓依赖不同）。
3. `test_03_toolchain_change_yields_full_matrix`：`toolchain/` → 全量。
4. `test_07_full_plan_selects_every_target`：`--full` → 全目标 + `ci` 全 true。
5. `test_08_write_plan_and_github_output`：原子写 `plan.json`/`matrix.json`，
   `$GITHUB_OUTPUT` 形式的 `orm=false` / `mode=affected` / `full=false`。
6. `test_09_unknown_non_doc_change_falls_back_to_full`：未知非 docs 路径 →
   `mode=full`、`fallback=empty_non_docs`。
7. `test_10_docs_only_change_stays_empty`：docs-only 不触发全量。
8. `test_11_platform_targets_are_registered`：`lanlu-platform-wayland`、
   `lplatform-ohos` 进入包图，改动只命中自己。
9. `test_real_repo_closure`：
   - 10 个曾漏包的占位文件都存在；
   - 每个路径都产生非空目标并命中预期 CI 分组
     （lbase/lcodec/lwindow/lwp/lgpu/portcheck/sdl_stub_ffi → desktop|build；
     lplatform-ohos/lpack-ohos → guards；lplatform-wayland → wayland）；
   - 6 个库包的闭包继续传播到 `lanlu_client_next`；
   - docs-only → 空；`.gitea/**` → 全目标；
   - `apps/web` 不触发 server/desktop/orm；`apps/mobile` 只触发 mobile。

### 聚合门禁

1. `test_job_failure_makes_gate_red`：`needs.build=failure` → exit 1，
   `failed_jobs=["build:failure"]`。
2. `test_cancelled_job_is_infrastructure_visible`：`cancelled` 同样判红。
3. `test_skipped_job_is_allowed`：非必需 job `skipped` 不红。
4. `test_plan_requirement_rejects_skipped_job`：plan 说 server 要跑，
   `server-test=skipped` → exit 1 且 `required_jobs_not_passed` 含 `server-test`。
5. `test_plan_requirement_accepts_successful_job`：成功则通过。
6. `test_required_job_missing_from_needs`：`--require-job guards` 缺失 → 红。
7. `test_summary_*`：`build_summary()` 的 passed/failed/skipped 状态与失败消息。
8. `test_gate_allows_empty_summaries_when_allowed`：artifact 上传 soft-fail 时
   （`ARTIFACT_TOKEN` 未配置）空 summary 不误红。
9. `test_plan_requires_needs_for_gate`：`--plan` 缺 `--needs` → config error(2)。

### workflow 契约

1. `test_triggers_cover_main_nightly_and_pull_requests`：`pull_request` 触发、
   不使用 `paths-ignore`（否则 required check 长期 pending）、`push.branches [main, nightly]`。
2. `test_plan_job_uses_xtask_and_publishes_artifacts`：plan 命令、`--write-plan`、
   `--github-output "$outfile"`、`--full` + `--fallback-reason` 兜底、全零 before、
   `ci-plan` artifact。
3. `test_gated_jobs_require_plan_outputs`：6 个 job 的
   `needs.plan.outputs.<group> == 'true'`。
4. `test_guards_runs_always_after_plan`、`test_package_is_excluded_from_pull_requests`。
5. `test_each_test_job_writes_summary`：7 个 job 的 marker + `ci-summary.sh <target>`。
6. `test_wayland_job_runs_cargo_tests`：rsproxy 工具链 + `cargo test`。
7. `test_ci_required_aggregates_statuses_summaries_and_plan`：**无 `needs`**、
   自己算 plan、`ci_wait_statuses.py` 轮询、下载 summary、`gate-result --needs
   --plan --require-job`、`ci-gate` artifact。
8. `test_summary_script_delegates_to_xtask` + `bash -n`（`test_ci_china`）。
9. `tests/test_ci_wait_statuses.py`：success/skipped/failure/pending 映射、
   `Build / ` 上下文过滤、等待到全部结论、超时 timed_out。

## 红基线（实现前）

```text
$ python3 -m unittest tools.xtask.tests.test_gate tools.xtask.tests.test_plan
Ran 22 tests
FAILED (failures=1, errors=11)   # matrix 缺 mode/ci；--full/--write-plan 未实现

$ python3 -m unittest tools.xtask.tests.test_real_repo_closure tests.test_ci_plan
Ran 11 tests
FAILED (failures=21, errors=1)   # workflow 无 plan/ci-required；两个平台包不在包图
```

## 绿基线（实现后）

```text
$ python3 -m unittest discover -s tools/xtask/tests -t .
Ran 74 tests in 2.362s
OK

$ python3 -m unittest discover -s tests
Ran 101 tests in 34.423s
OK

$ python3 tools/check-layering.sh && python3 tools/check-no-sdl.sh \
  && python3 tools/check-no-file-bridge.sh && python3 tools/check-deps.py \
  && python3 tools/check-platform-isolation.py && python3 tools/check-docs-consistency.py
全部 exit 0（PASS）

$ python3 -m tools.xtask doctor --json
status=warning, errors=[]（仅 cjc/cjpm 缺失与 pnpm 版本告警）
```

### summary / 门禁 CLI 冒烟

```text
$ env -u CLONE_TOKEN -u ARTIFACT_TOKEN bash scripts/ci-summary.sh demo ok /tmp/cistest
demo    passed
（artifact 上传因无 token 失败，soft-fail 后 exit 0）
exit=0
$ ... marker 缺失 → exit=1，summary 记录 marker missing
```

### workflow 语法

用 Go `gopkg.in/yaml.v3`（本机 module cache，不入库）解析
`.gitea/workflows/build.yaml`：`OK jobs=10`；逐 job 确认 needs/if 与步骤顺序
（plan → orm-test/server-test/build/package/mcp/client-next-test/wayland-test/guards
→ ci-required）。

## CI 实测回归（run 1675，2026-11-29/30）

首次 PR run 暴露 3 个真实问题，均已修复并加回归：

| 现象 | 根因 | 修复 / 回归 |
| --- | --- | --- |
| `plan` / `ci-required` upload 报 `tar: target/ci: Cannot open` | tar `-C` 累积语义，多文件同目录时第二个 `-C` 相对第一个目录解析 | `upload-artifact.sh` 先转绝对目录；`test_upload_script_packs_multiple_files_in_same_directory`（dry-run） |
| guards 报 `PermissionError: '/repo'` | `test_coverage.py` 硬编码 `/repo`，runner 上该目录不可写 | 改用 `TemporaryDirectory` |
| skipped job 的 commit status 是 `success (Has been skipped)` | Gitea 语义；只信 needs.result 会漏判 | marker step 写 `ran=true` job output；gate 对 plan 必需 job 检查 result + ran；单测覆盖 rich needs |
| wayland-test 链接 `-llwp_native` 失败 | `packages/lwp/lib/liblwp_native.so` 不入库，独立 job 没有 guards 的前置生成 | job 内先 `bash packages/lwp/native/build.sh` 并装 `build-essential` |
| ci-required 长时间 Blocked by required conditions | needs 含 skipped job 时框架调度延迟（go-gitea#27906 形态；run 1678 约 19 min 后才跑） | ci-required 去掉 `needs`，自己算 plan + `scripts/ci_wait_statuses.py` 轮询 commit status；`tests/test_ci_wait_statuses.py` 覆盖映射/超时 |
| wayland 单测 `Could not find wayland compositor` | 13 个 mock_compositor 用例需要真实 socket；GitHub 侧只跑 weston smoke | job 安装 weston，按 smoke 同款启动 headless backend 并设 `WAYLAND_DISPLAY` |

wayland 本地验证：`bash packages/lwp/native/build.sh` 后
`cargo test --no-run` 通过（链接修复有效）；18 例中 5 例通过、13 例**失败**
（`Could not find wayland compositor`，沙箱无 weston），CI 用 headless weston 跑全量。

run 1675 同时确认：`pull_request` 触发生效；plan 解析 base=`23fdd7cf` 成功并输出全量
`ci` 布尔；10 个 job 全部注册；`ci-required` 正确聚合出
`failed_jobs=[guards:failure, plan:failure]`（当时 guards 因 `/repo` 测试红）。

### ci-required 新逻辑实跑（对 run 1678 的真实 commit status）

```text
$ CLONE_TOKEN=… python3 scripts/ci_wait_statuses.py --server https://git.copur.xyz \
    --repo copur/lanlu --sha f6b147db… --out /tmp/needs-live.json
{"build":"failure","client-next-test":"failure","guards":"success","mcp":"success",
 "orm-test":"failure","package":"skipped","plan":"success","server-test":"failure",
 "wayland-test":"failure"}          # 退出 0；package 的 "Has been skipped" 被正确归类

$ gate-result … --needs /tmp/needs-live.json --plan plan-full.json \
    --require-job plan --require-job guards
exit 1   # failed_jobs=[build, client-next-test, orm-test, server-test, wayland-test]

$ gate-result … --needs needs-docs.json（除 plan/guards 外全 skipped）--plan plan-empty.json
exit 0   # docs-only 路径通过
```

新提交 `f3a440e9` / nightly `a3272616` 上的 `ci-required` 状态已从
`Blocked by required conditions` 变为 `Waiting to run`，确认 skipped-need 调度缺陷
已绕开；完整 run 正在 runner 队列中等待（外部失败与旧 run 占满队列）。

旧版 needs-gate（run 1678）最终在 19:01 被调度并正确输出 exit 1：
`failed_jobs=[build, client-next-test, orm-test, server-test, wayland-test]`，
`required_jobs_not_passed` 同集合；说明门禁聚合逻辑本身正确，只是调度延迟不可控。

## 未能在本环境验证

- Gitea Actions 实跑（`needs.plan.outputs`、`toJSON(needs)`、`always()` 的
  act_runner 行为）：本沙箱不执行 Actions；若表达式不被支持，`ci-required`
  会以 config/必要 job 缺失显红，不会静默变绿。
- 仓颉工具链缺失（`cjc`/`cjpm` not found），`server-test`/`client-next-test`/
  `build` 的原生命令无法本地执行；这些 job 只做了 workflow 静态契约验证。
- PR p50 ≤12 分钟：单 runner 队列 + 40 分钟上限，需实际 run 样本；本次只记录
  plan 的本地耗时为秒级（<1s），不冒充 p50。
- `lplatform-wayland` 的 `cargo test`：本机 cargo 存在但依赖未缓存，未执行；
  CI 侧由 `wayland-test` job 首次实跑验证。
