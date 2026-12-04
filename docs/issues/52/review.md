# Issue #52 审查记录

审查对象：`issue-52` lane 相对 `main`（14bc54c6）的 diff。

## 变更文件

| 文件 | 变更 |
| --- | --- |
| `.gitea/workflows/merge-window.yml` | Clone fetch 与 actions/runs 各加 3 次/5s+15s 退避重试、失败清理、`::error::` + 非零退出 |
| `tests/test_merge_window.py` | +9 例：6 静态契约 + 3 执行真实 step 的行为测试 |
| `docs/testing-roadmap.md` | §5.1.2 第 5/9 条同步重试与失败可见性 |
| `docs/issues/52/{requirements,design,tests,review}.md` | issue 记录 |

## 正确性

- 重试次数精确为 3：`while [ attempt -le 3 ]`，成功后 `break`；失败时第 1 次后
  sleep 5、第 2 次后 sleep 15，第 3 次后不再 sleep。
- 每次失败清理 `.git/refs/remotes` 与 `FETCH_HEAD` 后再试，避免半损坏引用
  让下一次 fetch 立刻失败。
- API 重试把 HTTP 错误、超时、0 字节响应都视为失败；成功响应才进入既有的
  run 结论解析。
- API 重试耗尽分支位于 `git checkout -B main` 之前并以 `exit 1` 结束，
  `main`、tag、远端 refs 均未被触碰；行为测试断言 origin main 未前进、
  无窗口 tag。
- 成功路径行为未变：全绿后仍 `--no-ff` 合并并推送 `merge-window/YYYY-Www`
  tag；行为测试重新验证了 merge commit 的两个父提交与 tag。
- 既有静态语义测试（窗口时间、tag 幂等、main 祖先、绝不 force push、
  `--no-ff`）全部保持通过。

## 错误处理与可观测性

- Forgejo 日志会丢 stderr（run 1736 只剩无文本 exit 1）。本次：
  - fetch 用 `2>&1` 把 git 错误并入 stdout；
  - `::warning::` / `::error::` 均写 stdout，不重定向 stderr；
  - curl 用 `-sfS` 保证失败原因进入 warning。
- 失败信息包含尝试次数、已知错误形态和"main 未改动/不合并"的安全结论，
  可直接定位。
- API 请求增加 `--connect-timeout 10 --max-time 60`，避免一次挂起吃掉
  15 分钟 job 预算。

## 安全

- 未改变 token 传递方式（`http.extraheader` 仅用于 git；curl 用
  `Authorization` header），未新增任何 token 回显；warning 只打印 curl/git
  错误文本，不含请求头。
- 失败路径不写 main、不推 tag、不 force push；成功路径保持原语义。
- 未引入境外 `uses:`，`tests/test_ci_china.py` 继续通过。

## 性能 / 兼容性

- 成功路径零额外开销；全失败路径最多增加约 20s 退避 + 重试耗时，远低于
  `timeout-minutes: 15`。
- 仅使用 bash 内建、coreutils 与 curl 标准参数；Actions 默认 shell 为 bash。
- `::error::` / `::warning::` 是 GitHub Actions 兼容的 workflow command；
  Forgejo 即使不渲染注解，非零退出与日志文本仍可见。

## 测试可靠性

- 行为测试通过 `extract_workflow_step()` 执行 workflow 原文，测试对象不会
  与实现漂移。
- fake `sleep` 消除 20s 真实等待；fake `curl` 与不可达 file URL 注入失败；
  git 操作全部在 `TemporaryDirectory` 的 bare origin/runner 中完成，不触网、
  不碰真实仓库。
- `HOME` 指向临时目录并清除 `GIT_DIR` 等变量，避免宿主机 git 配置干扰；
  fake shim 位于临时 bin 目录且仅前置到 PATH。
- 最新运行：`tests.test_merge_window` 20/20 通过（0.24s）；全量策略测试
  149/149 通过（35.6s，CI guards 同款命令）。

## 已知限制 / 非阻塞项

1. **激活约束**：Forgejo `schedule` 从默认分支加载 workflow。修复先进入
   nightly；W50 运行时 main 仍是旧版。若 W50 成功，修复随窗口进入 main，
   W51 起生效；若 W50 因 554 失败，需要维护者在窗口内从 nightly 手动
   dispatch 或走紧急流程。本次遵守规则：不 dispatch、不写 main。已写入
   `design.md` 激活约束。
2. **重试所有失败**：认证/配置类永久错误也会重试 3 次（约 20s），最终错误
   仍可见；这是为覆盖未知传输形态的有意选择，已在 design 记录。
3. **API 200 但无 nightly run**：维持原有"跳过且成功"语义，仅便于后续
   单独立项；本次未扩大语义。
4. 本地 `xtask test --changed` 报 `config_error`（缺 cjc/cjpm）与
   `lanlu-platform-wayland` 失败（无 Wayland compositor），均为沙箱环境，
   与本次 diff 无关；PR CI 的 guards 会执行新增策略测试。

## 结论

未发现阻塞性问题。实现满足 issue #52 的三项功能需求与回归测试要求；
风险集中在"修复需先到达默认分支才对新窗口生效"的流程约束，已明确记录并
将在 issue/PR 中说明。
