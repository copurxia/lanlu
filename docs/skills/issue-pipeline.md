# Issue 自动化流水线（skill）

本文件记录本仓库 issue → PR 的标准自动化流水线。触发条件、阶段、命令、验收标准与失败处理均以仓库当前事实为准（2026-11-28）。

## 触发条件

- 代码托管平台（Gitea/CNB/GitHub）产生新 issue 的 opened 事件，且由自动化工程代理处理。
- 手动触发：对某 issue 编号执行同一流程。

## 阶段

| # | 阶段 | 产物 | 关键动作 |
| --- | --- | --- | --- |
| 1 | 项目初始化 | 基线记录 | 读 README/AGENTS/docs；`python3 -m tools.xtask doctor --json`；确认语言/构建/测试命令 |
| 2 | 需求分析 | `docs/issues/<n>/requirements.md` | 提取问题、验收标准、边界、风险、假设 |
| 3 | 方案设计 | `docs/issues/<n>/design.md` | 最小变更、涉及文件、替代方案、回滚 |
| 4 | 测试用例 | `docs/issues/<n>/tests.md` | 先写失败测试，记录预期失败 |
| 5 | 编码 | 代码 diff | 最小完整变更，遵循现有风格 |
| 6 | 审查 | `docs/issues/<n>/review.md` | diff/错误处理/安全/性能/兼容性自查 |
| 7 | 修复 | 代码 diff | 迭代到相关测试通过 |
| 8 | 系统验证 | 测试记录 | `python3 -m tools.xtask test --changed`（或 `--package <id>`） |
| 9 | 结果输出 | commit + PR + issue 评论 | 见下方命令 |
| 10 | skill 维护 | 本文件 | 独立 docs lane/PR，不混入 issue lane |

## Worktree 隔离

仓库当前**没有** `AGENTS.md`、`docs/worktree.md`、`scripts/worktree.sh`。实际可用做法：

```bash
git worktree add .agents/worktrees/issue-<n> -b issue-<n> main
cd .agents/worktrees/issue-<n>
```

- `.agents/` 已被 `.gitignore` 忽略，不会入库。
- 主 worktree 只读；所有写入在 lane 内完成。
- worktree 创建可能因仓库体积耗时长，必要时用后台执行并轮询 `git worktree list`。

## 命令

```bash
# 环境体检
python3 -m tools.xtask doctor --json

# 变更相关测试计划（dry-run 先看计划）
python3 -m tools.xtask test --changed --dry-run --json
python3 -m tools.xtask test --changed

# 指定包
python3 -m tools.xtask test --package lanlu

# 服务端原生命令（需仓颉 SDK）
cd apps/server && cjpm test --parallel nCores --timeout-each 600s
```

服务端测试目标：`lanlu`（`apps/server`，cjpm）；前端 `web:frontend`；另有 `mcp`(cargo)、`xtask`(python)。

## 验收标准

- 回归测试覆盖 issue 的验收标准，修复前失败、修复后通过（纯逻辑测试可无 DB）。
- `python3 -m tools.xtask test --changed` 无 `failed`；`config_error` 必须注明是环境缺工具链，不能当作通过。
- 只改与 issue 相关的文件；不提交 `web/dist`、`data/`、`master.key`、SQLite、日志、截图、凭证。
- PR 描述含变更、测试证据、风险、回滚；issue 评论含根因、修复、PR 链接、验证结果。
- 不合并 master、不部署、不手动 dispatch、不 push master。

## CI 触发事实（2026-11-28）

- `build.yaml` / `extension.yaml` / `build.yml` / `extension.yml` 均为 `on: [push]`，**没有** `pull_request` 触发器。
  推送分支即产生 build + extension 两个 run；开 PR 不会再触发它们。
- `cli.yaml`（`apps/mcp/**`）与 `client.yml`（`apps/mobile/**`）有路径过滤的 `pull_request` 触发。
- `client-next.yml` 为 `apps/desktop/**` 等路径的 push（及可能的 PR）触发。
- 因此「开 PR 只触发一次 PR run」的假设在本仓库对 build 主流程不成立；推送即跑。
  为控制 run 数，docs-only 的 skill/脚手架 lane 建议等主修复合并后再推，避免额外 run。
- 当前 CI 的 `Setup Cangjie` / `Set up job` 阶段存在基础设施性失败（main 同样失败），
  不能据此判定代码回归；需区分「环境失败」与「测试失败」。
- `build.yaml` 等 Cangjie 类 job 跑在 `container: ubuntu:26.04@sha256:...` 里，
  docker.io 直连必挂（`vars.CI_BUILD_CONTAINER_IMAGE` 未配置）；client-next-test
  同因全分支失败。这些是仓库外依赖，与代码回归无关。

## CI run 判读（2026-11-29 补充）

- `GET /api/v1/repos/.../actions/tasks` 列表**不含 waiting/pending 态 runs**：刚推送后
  查它可能误判「没触发」。判读用 `GET /api/v1/repos/.../commits/<sha>/status`
  （`pending: Waiting to run` = 已入队；`Blocked by required conditions` = 等 `needs`）。
- `/actions/runs/{id}/jobs` API 在 Forgejo 15 是 404；job 日志走
  `GET /copur/lanlu/actions/runs/{webindex}/jobs/{jobindex}/attempt/1/logs`
  （要 ai token header，webindex 是 tasks 条目的 run_number）。
- 带 `if:` 的 job（如 client.yml 的 `android-release`）先以 pending 等 `needs: quality`，
  完成后才评估 `if`；quality 被取消 → 下游显示 `success: Has been skipped`，
  **skip ≠ 成功验证**，判读必须看描述文本。
- 自托管 runner 有 job 级超时击杀（`exceeds the maximum run time`）：job 卡在
  境外下载时会以 `ctx: context deadline exceeded` 收场，日志尾部有原因。
- 夜间合并窗口/其他会话可能推进 nightly：合并前先 `git fetch origin nightly`
  并确认 `origin/main` 是其祖先（同步为 no-op），否则 fast-forward 会失败。

## workflow 改动测试模式（2026-11-29，issue #22 建立）

- `.gitea/workflows/client.yml` 按分支发布（nightly push/schedule → tag `nightly`；
  main push → `v<package.json version>`），发布逻辑独立在
  `scripts/gitea-release-publish.py`（`--check-only` 判重：0=已发布、3=未完成、2=错误）。
- 回归测试 `tests/test_client_release.py`（stdlib unittest，无工具链依赖）：
  静态契约断言 + mock Forgejo API 功能测试（`http.server` 线程内起假服务端）
  + `extract_workflow_step` 模式——把 workflow 里 step 的 `run: |` 块原文提取
  出来在临时 git 仓库执行做矩阵模拟，测试对象即真实脚本，不会漂移。
- 单跑：`python3 -m unittest tests.test_client_release`（约 20–35s，含重试退避）。

## 失败处理

| 现象 | 处理 |
| --- | --- |
| `cjpm not found` / `cargo not found` | 记录为环境缺失；用静态检查 + 可运行的单测降级验证，并在 PR/issue 明示未运行编译测试 |
| `xtask test` 超时 | 用 `--timeout-each 30m` 重试；仍失败则缩小到 `--package` |
| worktree 创建卡住 | 后台执行并轮询 `git worktree list` / `target` 目录；确认 `index.lock` 消失 |
| `tea` 评论 403（缺 `write:issue` scope） | 在报告与 PR 中说明评论未发出；不要伪造评论成功 |
| 迁移版本依赖 | 在 requirements/design 中写明依赖的迁移（如 V030 将 `plugins.parameters` 转为 JSONB） |
| 测试失败 | 先修复或降级；无法完成时给出阻塞点、复现命令、已尝试步骤，禁止伪造结果 |
| job 被 `exceeds the maximum run time` 击杀 | 看 job 日志尾部定位卡点；多半是境外下载 stall（action 本体/二进制），换国内镜像或手动安装（见 `build.yaml` 的 npmmirror node 模式） |
| 新 workflow 引入境外 `uses:` | `tests/test_ci_china.py` 守卫已覆盖 `*.yaml` 与 `*.yml`（client.yml 曾靠 .yml 后缀逃逸，run 1642 事故后修复）；含 setup-java/cache 等一律不允许 |

## 已知坑

- `plugins` 表列顺序：`has_schema`(BOOLEAN, $17) 在 `parameters`(JSONB, $18) 之前；`::jsonb` 只能落在 $18（issue #13）。
- DAO 中 `vjson()` 绑定 JSONB 文本，写 `::jsonb` 列；`vbool()` 直接绑 BOOLEAN。
- `tools.xtask` 会聚合所有 `cjpm.toml`；`apps/server` 是 `lanlu` 目标，`apps/server` 之外的 Cangjie 包为独立 target。

## 相关文件

- `tools/xtask/`（测试编排）
- `toolchain/versions.toml`（Cangjie 1.2.0 / Node / pnpm / Python 版本）
- `justfile`（`just test`、`just ci`）
