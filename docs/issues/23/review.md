# Issue #23 审查记录

## 自查范围

- `tools/xtask/{affected,graph,gate,report,cli}.py`、新增测试、`scripts/ci-summary.sh`
- `.gitea/workflows/build.yaml`（触发、plan、门控、summary、wayland、ci-required）
- `docs/testing-roadmap.md` 与 `docs/issues/23/*`

## 结论

未发现会阻塞合并的正确性问题；自查发现 3 个设计缺陷并已修复（见下）。
剩余风险均为"需要真实 Gitea run 验证"的性质，已在测试记录中标注，不冒充已验证。

## 发现与修复

### 1. `paths-ignore` 与单一 required 冲突（已修复）

初版 `pull_request.paths-ignore: [docs/**, **/*.md]` 会让 docs-only PR 整个 workflow
不启动；若把 `ci-required` 设为 required，检查会长期 pending，PR 无法合并。
修复：移除 `paths-ignore`。docs-only PR 照常触发，plan 输出空矩阵，只跑
plan / guards / ci-required（`test_triggers_cover_main_nightly_and_pull_requests`
锁定"不得再出现 paths-ignore"）。

### 2. artifact 上传 soft-fail 会导致门禁假红（已修复）

`scripts/upload-artifact.sh` 在未配置 `secrets.ARTIFACT_TOKEN` 时是 soft-fail
（历史既有行为），`ci-required` 若强依赖 `summary-*` artifact 会读不到任何
summary 而报 `no summary.json found`，把绿 job 判红。
修复：`gate-result --allow-empty-summaries` + 以 `needs` 的 job 结果为主、
summary 为辅；plan artifact 缺失时用 `needs.plan.outputs` 重建最小 plan。
`test_gate_allows_empty_summaries_when_allowed` 覆盖。

### 3. plan 兜底原因不可审计（已修复）

workflow 在 base 不可用或 planner 异常时都会 `--full`，但 plan.json 只写
`fallback=requested_full`，事后无法区分原因。
修复：新增 `plan --fallback-reason`，workflow 写 `base_unavailable` /
`planner_error`；`test_12_fallback_reason_is_recorded` 覆盖。

### 4. 避免依赖 `steps.*.outcome` / `job.status`（设计选择）

Gitea act_runner 对 Actions 表达式上下文的支持随版本漂移。summary 判定改用
"测试步骤成功后 touch marker 文件"；`if: always()` 的 summary 步骤只读文件系统。
这样最坏情况是 job 红了 summary 也红，不会把失败误判为通过。

### 5. `upload-artifact.sh` 多文件同目录打包失败（CI 实测后修复）

run 1675 的 `plan` / `ci-required` 在 upload 步骤报
`tar: target/ci: Cannot open: No such file or directory`。根因：tar 的 `-C` 是
累积语义，脚本对同目录两个文件生成 `-C target/ci a -C target/ci b`，第二个
`-C` 相对第一个目录解析成 `target/ci/target/ci`。
修复：先把路径目录转成绝对路径再 `-C`；新增 `UPLOAD_ARTIFACT_DRY_RUN=1` 与
`test_upload_script_packs_multiple_files_in_same_directory` 回归。

### 6. `test_coverage.py` 硬编码 `/repo` 导致 guards 在 runner 上红（CI 实测后修复）

run 1675 guards 的 `xtask self-tests` 报
`PermissionError: [Errno 13] Permission denied: '/repo'`。测试用
`Path("/repo")` 构造包根，runner 工作区 `/repo` 属于其他用户，非 root 进程
无法 mkdir。修复：`CollectPackageTests` 每个用例使用独立
`TemporaryDirectory`；本地 root 环境不再掩盖该问题。

### 7. Gitea 把 skipped job 报成 commit status success（CI 实测后加固）

run 1675 的 commit status 中，被 `if` 跳过的 job 显示
`success (Has been skipped)`。若只信 `needs.<job>.result`，"plan 要求运行却被
跳过"会被误判为通过。加固：每个受门控 job 的 marker step 写
`ran=true` 到 job output；`gate.py` 对 plan 要求的 job 同时检查
`result == success` 与 `outputs.ran == true`（扁平 needs 仍兼容）。

### 8. wayland-test 缺 liblwp_native.so（CI 实测后修复）

run 1678 wayland-test 报 `rust-lld: error: unable to find library -llwp_native`。
`packages/lplatform-wayland/build.rs` 链接 `packages/lwp/lib/liblwp_native.so`，
该产物不入库；GitHub 侧靠同 job 更早的 guards 步骤生成，独立 wayland job 没有。
修复：wayland job 先 `bash packages/lwp/native/build.sh`，并补
`build-essential`；静态测试锁定该步骤。

### 9. ci-required 的 skipped-need 延迟（CI 实测后改为无 needs 轮询）

run 1678 的旧版 `ci-required`（needs 列表含 PR 上必然 skipped 的 `package`）在
所有 need 结束后（最后一个 need 约 18:42 结束）仍以
`Blocked by required conditions` 停留约 19 分钟，直到 19:01:42 才被调度；调度后
本身只跑 1m31s 并正确输出
`failed_jobs=[build, client-next-test, orm-test, server-test, wayland-test]` 与 exit 1。
这与已知问题 go-gitea#27906（needs 指向 skipped job 时 `if: always()` 的依赖 job
可能延迟调度）形态一致；因果未证实，但本实例的延迟确实不可控。
修复：**`ci-required` 不再使用 `needs`**——它自己重算 plan（base 逻辑与 plan job
相同），用 `scripts/ci_wait_statuses.py` 轮询本 SHA 的 `Build / <job>` commit
status（描述含 "skipped" → skipped），把扁平 `needs.json` 交给 `gate-result`。
这样 docs-only PR（所有 gated job skipped）与部分受影响 PR 都能立即进入聚合，
不依赖框架对 skipped need 的调度行为。新结构已用 run 1678 的真实 status
做离线实跑（见 tests.md），并在新提交上将 ci-required 状态从
`Blocked by required conditions` 变为 `Waiting to run`。

### 10. wayland 单测需要 Wayland socket（本地实跑后修复）

`cargo test --no-run` 通过（`liblwp_native.so` 修复有效），但 18 个用例里 13 个
mock_compositor 用例报 `Could not find wayland compositor`。GitHub 侧只跑
weston smoke、不跑 `cargo test`，所以此前没暴露。修复：wayland job 安装
`weston libvulkan1`，测试步骤按 `tools/smoke-weston.sh` 同款启动
`weston --backend=headless-backend.so` 并设 `WAYLAND_DISPLAY`。
本沙箱无 weston，无法本地跑完 18 例；编译链接已验证。

## 正确性检查

| 检查 | 结果 |
| --- | --- |
| plan 空矩阵（docs-only）不触发业务 job | `ci_groups` 全 false；workflow 门控 `== 'true'` |
| 未知非 docs 改动不静默漏测 | 自动 `empty_non_docs` 全量兜底 |
| plan 失败/`base` 不可用 | workflow 回退 `--full`；plan job 成功但 plan.json 记录原因；两者都失败则 job 红 |
| plan 要求运行但 job 被跳过 | `PLAN_JOB_MAP` + `ran=true` output 双重检查 → exit 1 |
| Gitea skipped 显示 success | 不只看 needs.result；marker step 的 `ran=true` 是执行证据 |
| 任一 job `failure/cancelled/timed_out` | `needs` 聚合 → exit 1 |
| summary `failed/infra_error/config_error` | 既有 `evaluate_gate` 优先级（2/3/1） |
| summary artifact 缺失 | 不单独判红，job 结果仍聚合 |
| `guards` 是 L0 始终运行 | `needs: plan` + `if: always()`；`--require-job guards` |
| 镜像构建（`package`）不进 PR 队列 | PR 事件 `if: github.event_name != 'pull_request'` 跳过 |
| 10 个曾漏包闭包 | `test_real_repo_closure.py` 用真实 manifest 锁定 |
| 依赖闭包传播 | 6 个库包断言 `lanlu_client_next` 在反向闭包内 |

## 安全

- 未新增 secret；沿用 `github.token` / `secrets.ARTIFACT_TOKEN`。
- token 继续通过 env 传给 curl（`upload-artifact.sh` / `download-artifact.sh`），
  未进入 argv 或日志；`GIT_CONFIG_*` 沿用既有 checkout 模式。
- `needs.json` / `plan.json` 只含 job 名、target id、路径与布尔，不含凭据。
- 未修改部署、发布、数据库或凭据相关文件。

## 性能 / 成本

- plan job 纯 Python + git，本地实测 <1s；CI 里预计秒级，不拉工具链。
- `pull_request` + `push.branches [main, nightly]`：普通分支不再重复跑重型 build，
  PR 只跑 affected job；`package`（镜像）PR 跳过。
- 代价：`.gitea/**` 改动会触发全量矩阵（xtask 的 `CONFIG_PREFIXES` 安全默认），
  本 issue 自身的 PR / nightly run 因此会跑全量；这不是门禁退化，是自举验证。
- 单 runner 40 分钟上限仍是外部约束；job 超时会让 `ci-required` 红，不会被吞。

## 兼容性

- `xtask plan --base <sha>` 原调用保持可用；matrix 只新增顶层键（`ci`/`mode`/`fallback`），
  `cangjie`/`clients` 结构不变。
- 既有 `gate-result --summary --require` 行为不变；`--needs/--plan/--require-job`
  均为可选。
- 未改 `.github/workflows/*`；GitHub 镜像行为不变。
- `build.yaml` 的 `push` 范围收窄到 main/nightly 是行为变化，回滚方式见 design.md。

## 已知限制 / 未完成项

1. **per-package 独立执行未全量接入**：lwindow / lwp 的仓颉单测目前没有单独的
   Gitea job；它们由 `client-next-test` 的编译闭包与 `guards` 的 C 侧测试覆盖。
   受影响改动会触发这些 job，但"该包自己的 cjpm test"仍未逐个执行。需要更长
   runner 上限或独立 shard，已在 requirements 边界记录。
2. `lpack-ohos` 没有包内测试：只保证 affected 计划包含 `ohos` 并由 guards 平台
   守卫覆盖，不伪造"测试已跑"。
3. PR p50 ≤12 分钟未实测：本环境无法产生可信 CI 样本；plan 本地耗时已记录。
4. `lplatform-wayland` 的 `cargo test` 未在本机执行（依赖未缓存），由首次 CI run 验证。
5. Gitea `needs.<job>.outputs` / `toJSON(needs)` 的语义已在 run 1675 部分实测：
   plan base 解析与 job 注册正常；skipped job 显示 success（已用 `ran` output 加固）。
   仍需一次 plan 成功的 run 验证 outputs 透传与 gated job 实跑；若 outputs 不生效，
   门控会 fail-closed（job 跳过 → ci-required 红），不会静默变绿。
6. 构建容器依赖 `vars.CI_BUILD_CONTAINER_IMAGE`（仓库外配置），未配置时
   `build` / `client-next-test` 仍会在 Set up job 失败；这是既有阻塞，不是本 issue 引入。
