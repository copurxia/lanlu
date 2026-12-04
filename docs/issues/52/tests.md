# Issue #52 测试记录

## 测试目标

覆盖 issue #52 的三类验收：

1. Clone fetch 失败可见 3 次尝试与 5s/15s 退避，最终可见失败；
2. Actions API 失败先重试 3 次，耗尽后不合并且 job 非零退出；
3. 既有安全语义不回归（全绿才合并、`--no-ff`、tag 幂等、绝不 force push）。

测试文件：`tests/test_merge_window.py`（既有 11 例 + 新增 9 例 = 20 例）。

## 新增用例

### 静态契约 `MergeWindowRetryContractTests`（6 例）

| 用例 | 断言 |
| --- | --- |
| `test_clone_fetch_retries_three_times_with_cleanup` | `FETCH_ATTEMPTS=3`、while 循环、`git_auth fetch`、`rm -rf .git/refs/remotes`、`rm -f .git/FETCH_HEAD` |
| `test_clone_fetch_backoff_and_known_error_forms` | `sleep 5` / `sleep 15`，文案覆盖 554 / packfile / RPC failed |
| `test_clone_fetch_stderr_merged_and_failure_fatal` | fetch `2>&1`、`::error::` 不写 stderr、重试耗尽 `exit 1` 且无 `exit 0` |
| `test_gate_api_retries_three_times_with_backoff` | `API_ATTEMPTS=3`、curl 循环、`[ -n "$api_body" ]`（0 字节失败）、5s/15s |
| `test_gate_api_failure_visible_without_merge` | 失败分支在 merge 前、`exit 1`、`不合并`、旧静默 `exit 0` 分支不得回归 |
| `test_gate_still_requires_all_runs_green` | 仍解析 run `status`、`未全绿，跳过合并`、API 检查先于 merge |

### 行为测试 `MergeWindowRetryBehaviorTests`（3 例）

用 `extract_workflow_step()` 提取 workflow 中真实运行的 `run: |` 块执行，
fake `sleep` 记录退避、fake `curl` 注入 API 故障，git 全部在临时仓库完成。

| 用例 | 场景 | 断言 |
| --- | --- | --- |
| `test_clone_fetch_retries_three_times_then_exits_nonzero` | `CLONE_URL=file://.../missing.git` | 3 次尝试日志、`fatal:` 在 stdout、`::error::` 不在 stderr、exit≠0、退避序列 `[5, 15]` |
| `test_gate_api_retries_then_does_not_merge_and_fails` | fake curl 恒 554 | 3 次尝试、退避 `[5, 15]`、`::error::`、exit≠0、origin main 未前进、无窗口 tag |
| `test_gate_api_success_retains_no_ff_merge_semantics` | fake curl 返回 nightly `success` | exit 0、`--no-ff` merge commit（3 个 rev-list 字段）、窗口 tag 推送、未进入退避 |

## 执行结果

环境：Python 3.12.3，git 2.43.0；`cjc`/`cjpm` 不在 PATH（沙箱既有状态）。

| 阶段 | 命令 | 结果 |
| --- | --- | --- |
| 基线 | `python3 -m unittest discover -s tests` | **140 tests OK**（35.4s） |
| 红（修复前） | `python3 -m unittest tests.test_merge_window -v` | **FAILED (failures=7, errors=1)**；1 error 为修复前脚本无 `fetch_ok` 导致提取断言抛异常 |
| 绿（修复后） | `python3 -m unittest tests.test_merge_window -v` | **20 tests OK**（0.24s） |
| 全量策略 | `python3 -m unittest discover -s tests` | **149 tests OK**（35.6s） |
| YAML | `python3 -c 'yaml.safe_load(open(...))'` | OK；两个 step 名解析正确 |
| affected 计划 | `python3 -m tools.xtask test --changed --dry-run --json` | 检测到 5 个变更文件；`.gitea/**` 为全局变更 → 35 个 planned target |
| affected 执行 | `python3 -m tools.xtask test --changed --timeout-each 120s --json` | `config_error`：2 passed（xtask、lplatform-ohos）、32 config_error（缺 cjc/cjpm）、1 failed（`lanlu-platform-wayland`，`WAYLAND_DISPLAY` 未设置，mock compositor 13 例失败，环境性、与本次改动无关） |

`xtask --changed` 的失败均为沙箱环境缺失，不是本次代码回归；CI 的 `guards`
job 直接运行 `python3 -m unittest discover -s tests`，新增用例会在该 job 执行。

## 复现命令

```bash
cd .agents/worktrees/issue-52

# 本次 issue 的全部用例
python3 -m unittest tests.test_merge_window -v

# 全量策略测试（CI guards 同款）
python3 -m unittest discover -s tests

# 只跑行为测试
python3 -m unittest tests.test_merge_window.MergeWindowRetryBehaviorTests -v
```

Wayland 失败复现（环境性）：

```bash
cd packages/lplatform-wayland && cargo test --quiet
# 13 failed: 连假合成器失败（WAYLAND_DISPLAY 未设置或没有合成器）
```

## 未覆盖 / 后续

- 真实 Gitea 的 554 需要在宿主机降级窗口复现；本次用 fake curl / 不可达
  URL 验证重试路径，符合 issue 允许的"构造失败注入"。
- 2026-W50 窗口是否自动成功取决于默认分支上的 workflow 版本（见
  `docs/issues/52/design.md` 激活约束），本次不手动 dispatch、不写 main。
