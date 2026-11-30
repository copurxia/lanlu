# Issue #52 需求分析：merge-window workflow 退避重试与失败可见性

来源：<https://git.copur.xyz/copur/lanlu/issues/52>
策略上下文：`docs/testing-roadmap.md` §5.1.2 每周合并窗口。

## 问题

2026-W49 的每周合并窗口连续 3 次失败，且全部发生在 Clone / 门禁阶段：

| run | 触发 | 失败形态 |
| --- | --- | --- |
| 1736 | schedule 06:32 | Clone 步骤 35s 后 exit 1，无错误文本 |
| 1737 | workflow_dispatch 08:31 | `error: RPC failed; HTTP 554` / `fatal: expected 'packfile'`，exit 128 |
| 1738 | workflow_dispatch 08:33 | 同上（554） |

根因是 Gitea 服务端在宿主机降级时 pack 生成过慢（沙箱实测全量 fetch 连续
3 次 554、每次约 32s 被反代掐断），不是合并语义问题。窗口最终由 out-of-band
执行完成（tag `merge-window/2026-W49` → main `14bc54c6`）。

现有 `.gitea/workflows/merge-window.yml` 存在两个静默失败点：

1. Clone 步骤的 `git_auth fetch` 没有重试；Forgejo 日志会丢 stderr，run 1736
   因此只留下无错误文本的 exit 1。
2. 门禁 `curl -sf .../actions/runs` 没有重试；554 时按"拿不到结论 → 跳过"
   直接 `exit 0`，job 显示成功，窗口静默丢失一周且没有任何告警。

## 需求（逐条落地口径）

1. **Clone fetch 重试**：最多 3 次尝试；每次失败后清理 `.git/refs/remotes`
   与 `FETCH_HEAD` 再试；退避 5s/15s。HTTP 554、`expected 'packfile'`、
   `RPC failed` 以及不可达等传输失败一律重试；最终失败输出明确 `::error::`
   并非零退出。
2. **门禁 API 重试**：`actions/runs` 拉取最多 3 次（退避 5s/15s，HTTP 554/
   超时/空响应均视为失败）。重试耗尽后**不合并**（安全语义不变），但必须以
   `::error::` + 非零退出让窗口失败可见，不再静默成功。
3. **保持既有语义**：main 必须是 nightly 的祖先；`merge-window/YYYY-Www`
   tag 幂等（一窗口一合）；nightly HEAD 全绿才合并；绝不 force push。
4. **静态回归测试**：与 `tests/` 现有 policy tests 同风格，断言 workflow
   包含 fetch 重试、API 重试与失败可见性逻辑。
5. **文档同步**：更新 `docs/testing-roadmap.md` §5.1.2 第 5/9 条。

## 验收标准（对应提交物）

- [x] fetch 失败路径可见 3 次尝试与 5s/15s 退避，最终 `::error::` + exit 1。
- [x] API 失败先重试 3 次；耗尽后不合并，job 非零退出且错误文本在 stdout
      （Forgejo 会丢 stderr）。
- [x] `tests/test_merge_window.py` 增加静态契约 + 真实脚本功能测试，CI 绿。
- [ ] 2026-W50 真实窗口自动成功，或失败时错误可定位（下次窗口验证；本次
      不触碰 `main`、不手动 dispatch）。

## 边界 / 非目标

- 不修复 Gitea 服务端 pack 性能或宿主机磁盘/网络（owner 侧）。
- 不调整窗口时间、合并策略、`--no-ff` 语义与 tag 命名。
- 不新增 workflow/job、不引入新 runner 资源、不改 `main`。
- 不把 API "重试耗尽"改写成"继续合并"；安全默认保持不变。

## 假设

- Forgejo Actions 支持 `::error::` / `::warning::` workflow command 的展示；
  即使不解析注解，非零退出也足以让 job 变红、错误文本出现在日志。
- Forgejo 日志丢失 stderr（issue #22 实测），因此错误输出使用 stdout。
- 单次 `git fetch` 失败通常 < 60s；3 次 + 20s 退避仍远小于 job 的
  `timeout-minutes: 15`。
- `actions/runs?limit=50` 成功响应总是非空 JSON；0 字节 200 视为失败
  （宿主机降级时实测出现过 0 字节响应）。

## 风险

- 重试会拉长失败路径约 20s–3min，但窗口一周只跑一次，可接受。
- 认证/配置类永久错误也会被重试 3 次；最终错误仍可见，且比漏重试安全。
- API 成功但返回的 run 列表不含 nightly HEAD 时维持原有"跳过且成功"语义
  （未改需求），只增加 warning 日志；若后续要求"无 run 也必须红"另开 issue。
