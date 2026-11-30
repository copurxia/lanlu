# Issue #23 需求分析：Phase 3 affected 闭包接入 CI 与 ci-required 聚合门禁

来源：`docs/testing-roadmap.md` §5.2 / §5.4 / §10.2 Phase 3。上游 issue：
<https://git.copur.xyz/copur/lanlu/issues/23>。

## 问题

- `tools/xtask` 已实现 `affected` / `plan` / `gate-result`，但 `.gitea/workflows/build.yaml`
  仍是"每次 push 跑全部 job"：没有 plan job，各 job 不读受影响包，也没有 summary.json。
- 曾经漏掉的 10 个包（`lbase`、`lcodec`、`lwindow`、`lwp`、`lgpu`、`portcheck`、
  `lplatform-ohos`、`lplatform-wayland`、`lpack-ohos`、`sdl_stub_ffi`）里，
  `lplatform-ohos` 与 `lplatform-wayland` 甚至不是包图目标，改动它们不会产生 affected 计划。
- 没有单一 required 检查：任一 job 失败只能靠人看整条 workflow；`.gitea` 侧也没有
  PR 触发入口（`build.yaml` 只有 `on: [push]`）。
- 长 job（Android / 镜像构建）与 PR 快速门禁共用同一批触发，PR 反馈慢。

## 验收标准（来自 issue，逐条落地口径）

1. **改任一曾漏包文件 → CI 触发该包测试；无关改动不触发**
   - 10 个包全部进入 xtask 包图 / affected 闭包（无 manifest 的平台包补静态目标）。
   - plan job 输出 `ci` 分组；对应 job 用 `needs.plan.outputs.<group>` 门控。
   - 仅 docs / `*.md` 的改动 → 空矩阵，不触发任何业务测试 job。
2. **单一 required（`ci-required`）聚合全部 job 结论，任一失败即红**
   - `ci-required` 读取 `needs` 的 job 结果 + 各 job 的 `summary.json` + plan。
   - 任一 job `failure/cancelled/timed_out` → 红；plan 要求运行但被跳过的 job → 红；
     summary 中出现 failed/infra/config → 红。
   - summary artifact 缺失不单独判红（`ARTIFACT_TOKEN` 未配置时上传是 soft-fail），
     但 job 结果仍被聚合。
3. **PR 快速门禁 p50 ≤12 分钟（实测记录）**
   - 本环境是单 runner + 外部队列，无法在 issue lane 内完成统计；记录 plan 本地耗时与
     实际 CI run 的 job 时长（若 run 实际执行），未取得样本时明确标注"未实测"。
4. **与长 job（安卓/镜像构建）不同队列**
   - `package`（镜像构建）在 PR 事件不运行；`client.yml`（Android）本来就不在
     `lanlu-ci-queue` 串行组（`.gitea/workflows/client.yml` 使用自己的 group）。
   - PR 门禁不等待这两类长 job。

## 边界 / 非目标

- 不做 merge queue（Forgejo 无 `merge_group`）。
- 不建 GitHub 多机矩阵；Gitea 单 runner 上受影响包顺序执行并汇总。
- 不改各包业务测试内容；只把已有测试入口接入 affected 门控。
- `.github/workflows/*` 保持现状（GitHub 镜像另有 client-next 白名单）。
- `lpack-ohos` 目前没有包内测试：只保证进入 affected 计划并由 guards 平台守卫覆盖，
  测试空白作为后续项记录，不伪造"已触发测试"。

## 假设

- Forgejo Actions 支持 job 级 `needs.<job>.outputs.*`（run 1678 已实测：gated job 全部
  按 plan 输出启动）。`ci-required` 不使用 `needs`：run 1678 中旧版 needs 聚合 job
  延迟约 19 分钟才被调度（形态与 go-gitea#27906 报告一致，因果未证实），改为轮询
  commit status（见 design）。
- `github.event.pull_request.base.sha` 与 `github.event.before` 在 fetch 全历史后可解析；
  不可解析时 plan 回退全量。
- 自托管 runner 复用工作区，checkout 步骤的 `git clean -ffdxq` 会清掉上一轮的
  summary 标记文件；同一 run 内标记文件只在当前 job 生效。

## 风险

- `build.yaml` 增加 `pull_request` 后，若同时保留任意分支 `push`，每个 PR 分支会产生
  两次重型 run。方案：`push` 仅保留 `main` / `nightly`，PR 由 `pull_request` 触发
  （与仓库 nightly 集成模型一致）；回滚只需恢复 `on: [push]`。
- 修改 `.gitea/**` 会命中 xtask 的 `CONFIG_PREFIXES` → 全量矩阵。本 issue 的 PR / nightly
  run 必然跑全量，耗时与既有 push 流程同级，不代表门禁退化。
- 单 runner 上 affected 包多时仍可能撞 40 分钟 runner 上限（issue #22 已证实）；
  聚合门禁不掩盖超时：job `timed_out` 会让 `ci-required` 变红。
