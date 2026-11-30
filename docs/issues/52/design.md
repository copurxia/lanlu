# Issue #52 方案设计

## 总体

只改 `.gitea/workflows/merge-window.yml` 的两个 shell 步骤，不新增脚本、job
或依赖；两个步骤各自内联一个"最多 3 次 + 5s/15s 退避"的循环：

```text
Clone repository
  └─ for attempt in 1..3:
       git_auth fetch main+nightly  (stderr 并入 stdout)
       成功 → break
       失败 → ::warning:: → rm -rf .git/refs/remotes + rm -f .git/FETCH_HEAD
              → sleep 5（第 1 次后）/ sleep 15（第 2 次后）
  └─ 仍失败 → ::error::（stdout）+ exit 1

Enforce merge window and sync nightly into main
  └─ 窗口/基线/tag 幂等检查（不变）
  └─ for attempt in 1..3:
       curl -sfS --connect-timeout 10 --max-time 60 actions/runs
       成功且响应非空 → break
       失败/空 → ::warning:: → sleep 5 / sleep 15
  └─ 仍失败 → ::error::（stdout）+ exit 1（不合并）
  └─ 解析 run 结论；全绿后才 checkout/merge/push/tag（不变）
```

## 关键决策

### 1. 重试所有 fetch/API 失败，而非只匹配 554 文本

issue 要求对 `HTTP 554`、`expected 'packfile'`、`RPC failed` 一律重试。
这些是已知形态，但传输层还可能以不可达、超时、0 字节等形态失败；只匹配
三个字符串会漏掉未知抖动。方案改为"任何一次失败都重试"，并在 warning
文案里列出已知形态，语义是三个已知形态的超集，仍满足验收。

### 2. 重试耗尽后非零退出，而不是 job summary 软提示

issue 给出两个选项，并建议非零退出。选择非零退出的理由：

- run 1736–1738 的教训是"job 绿 = 窗口完成"的直觉被打破；非零退出让
  Gitea 的 run 列表直接变红，邮件/看板告警无需额外解析 summary。
- 不改变安全语义：失败分支在 `git checkout -B main` 之前 `exit 1`，
  `main`、tag、refs 均未被触碰。
- `::error::` 同时给出可检索文本；Forgejo 支持 workflow command 注解，
  即使不支持也会作为普通日志行保留。

### 3. 错误输出走 stdout，且 fetch 的 stderr 合并进 stdout

issue #22 已实测 Forgejo 日志会丢 stderr（run 1736 正是只剩无文本 exit 1）。
因此：

- `git_auth fetch ... 2>&1`，失败原因进入 stdout；
- `::error::` / `::warning::` 行不做 `>&2` 重定向；
- curl 用 `-S` 保证失败时输出原因，`2>&1` 捕获进 warning。

### 4. 0 字节 200 视为 API 失败

宿主机降级时曾出现 0 字节响应；若按原逻辑 `body` 为空 → `total=0` →
"未全绿，跳过" `exit 0`，又会静默丢窗口。方案把"非空响应"作为成功条件，
空响应进入重试，耗尽后按 API 不可用失败处理。

### 5. 保留 `total == 0` 的原有成功跳过语义

API 正常返回、但列表中没有 nightly HEAD 的 run，仍按 §5.1.2 第 5 条
"拿不到结论 → 跳过"处理（`exit 0`），只增加 `::warning::`。本 issue 只
要求 API 不可见故障必须红；把"无 run"也改红会扩大语义、可能误伤刚推送
尚未排队的场景，留待后续按需单独立项。

## 文件清单

| 文件 | 变更 |
| --- | --- |
| `.gitea/workflows/merge-window.yml` | Clone fetch 与 actions/runs 各加重试/退避/清理/失败可见性 |
| `tests/test_merge_window.py` | 新增静态契约类 + 执行真实 step 的功能测试（fake sleep/curl、临时 git 仓库） |
| `docs/testing-roadmap.md` | §5.1.2 第 5/9 条同步重试与失败可见性 |
| `docs/issues/52/*` | 需求 / 设计 / 测试 / 审查记录 |

## 测试策略

- **静态契约**（同 `tests/test_ci_china.py`、`tests/test_client_release.py` 风格）：
  从 workflow 文本提取两个 step 的 `run: |` 原文，断言常量、循环、清理、
  退避、`::error::`、`exit 1`、合并位于 API 成功检查之后、旧静默 `exit 0`
  分支不回归。
- **功能测试**（同 `test_client_release.py` 的 `extract_workflow_step` 模式）：
  - Clone：`CLONE_URL=file:///nonexistent/...` + fake `sleep`，验证 3 次尝试、
    退避序列 `[5, 15]`、exit 1、错误文本在 stdout。
  - 门禁失败：临时 bare origin + fake `curl` 恒返回 554，验证 3 次尝试、
    退避 `[5, 15]`、exit 1、origin main 未前进、无窗口 tag。
  - 门禁成功：fake `curl` 返回 nightly HEAD `success`，验证 `--no-ff` merge
    commit 仍产生、窗口 tag 仍推送、未进入退避。
- 不新增对真实 Gitea/网络的依赖，测试可在沙箱与 CI 直接跑。

## 替代方案

| 方案 | 结论 |
| --- | --- |
| 把重试逻辑抽到 `scripts/merge-window-retry.sh` | 更容易单测，但新增一个仓库外脚本、workflow 需 checkout 后调用；本 issue 是最小修复，内联 + 提取 step 测试已能覆盖 |
| 用 `curl --retry 3 --retry-delay 5` | curl 内置重试间隔固定、不能 5s/15s 递增，且空响应不会重试；不满足 3 次可见的退避语义 |
| `actions/retry` 等 action | 违反仓库 CI 国内化规则（禁止境外 `uses:`，`tests/test_ci_china.py` 会红） |
| 失败后写 job summary 并 exit 0 | 窗口静默丢失的根源是"绿即完成"；不采用 |

## 回滚

单个 commit 回退 `.gitea/workflows/merge-window.yml` 即恢复旧行为；测试与
文档无运行时影响。回滚不会触碰 `main`/tag/远端分支。

## 激活约束（重要）

Forgejo Actions 的 `schedule` 只从**默认分支（main）**加载 workflow。本修复
先进入 `nightly`；2026-W50 窗口（2026-12-07 06:30）触发时，main 上仍是旧版
workflow，因此：

- 若 W50 用旧逻辑成功，nightly（含本修复）随窗口进入 main，**2026-W51 起**
  新重试逻辑生效；
- 若 W50 因 554 失败，修复仍未在 main 上，后续窗口仍用旧逻辑，形成
  "失败 → 修复进不了 main → 继续失败" 的循环。此时需要维护者在窗口内
  从 nightly 手动 dispatch（`workflow_dispatch` 加载所选 ref 的 workflow），
  或按紧急流程把本 commit 带入 main。本次自动化不 dispatch、不写 main。

