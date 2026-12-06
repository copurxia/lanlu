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

## CI 触发事实（2026-11-28，2026-11-30 更新）

- `extension.yaml` / `build.yml` / `extension.yml` 仍为 `on: [push]`（GitHub 镜像另有
  路径过滤）；推送分支会触发 Gitea extension 一次。
- **`build.yaml` 自 issue #23 起改为 `push.branches: [main, nightly]` + `pull_request`**：
  普通分支 push 不再跑重型 build，PR run 是主门禁；docs-only PR 也触发（plan 空矩阵，
  只跑 plan/guards/ci-required），不使用 `paths-ignore`（否则 required check 会长期 pending）。
- `package`（镜像构建）在 PR 事件 `if: github.event_name != 'pull_request'` 跳过。
- `cli.yaml`（`apps/mcp/**`）与 `client.yml`（`apps/mobile/**`）有路径过滤的 `pull_request` 触发。
- `client-next.yml` 为 `apps/desktop/**` 等路径的 push（及可能的 PR）触发。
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

## affected 门禁（2026-11-30，issue #23 建立）

`build.yaml` 的 PR 门禁分三层，全部可在本地静态验证：

| 层 | job | 命令 / 产物 |
| --- | --- | --- |
| plan | `plan` | `python3 -m tools.xtask plan --github-matrix --base <sha> --write-plan target/ci --github-output "$GITHUB_OUTPUT"`；失败/空计划 `--full --fallback-reason ...` |
| execute | 既有 job | `needs.plan.outputs.<group> == 'true'`；成功后 marker + `scripts/ci-summary.sh <target> <marker>` |
| aggregate | `ci-required` | **无 `needs`**：自己重算 plan + `scripts/ci_wait_statuses.py` 轮询 commit status → `gate-result --summary target/ci-summaries --allow-empty-summaries --needs needs.json --plan plan.json --require-job plan --require-job guards` |

- `CI_GROUPS` 在 `tools/xtask/affected.py`；`PLAN_JOB_MAP` 在 `tools/xtask/gate.py`。
- 10 个曾漏包由 `tools/xtask/tests/test_real_repo_closure.py` 锁定（真实 manifest）。
- **Gitea 把 skipped job 报成 commit status success（"Has been skipped"）**：不能只信
  `needs.<job>.result`。受门控 job 的 marker step 还会写 `ran=true` job output 作为第二证据。
- **skipped need 会让 `always()` 聚合 job 长时间停在 `Blocked by required conditions`**
  （go-gitea#27906 有同类报告；本实例 run 1678 实测旧版聚合 job 在所有 need 结束后
  约 19 分钟才被调度，因果未证实）：聚合 job **不要用 `needs`**。
  `ci-required` 自己算 plan，用 `scripts/ci_wait_statuses.py` 轮询
  `GET /commits/<sha>/status`，把 `Build / <job>` 的 success/skipped/failure 写成扁平
  `needs.json`，再交给 `gate-result`。
- **artifact 上传 soft-fail**（未配 `secrets.ARTIFACT_TOKEN` 时 401）：gate 以轮询结果 +
  自己重算的 plan 为主，summary 只作补充；`--allow-empty-summaries`。
- 自测命令：
  `python3 -m unittest discover -s tools/xtask/tests -t .`、
  `python3 -m unittest tests.test_ci_plan`。

## 契约流水线（2026-11-30，issue #24 建立）

契约单一事实源是 ignite 的 `RouteOption`，不手写 OpenAPI：

```text
contracts/openapi/lanlu.v1.json   # 生成物入库；xtask 键排序规范化后比对
contracts/fixtures/v1/            # golden fixture + manifest.json
apps/server/src/routes/api/contract_metadata.cj  # 64 条 P0 RouteOption 集中表
apps/server/src/contract_export.cj               # LANLU_EXPORT_CONTRACT 导出入口
tools/xtask/contract.py                          # write / check / breaking
```

```bash
# 1) 导出（不依赖 DB：main() 在 DatabaseConfig/迁移前早退）
cd apps/server
LANLU_EXPORT_CONTRACT="$PWD/target/openapi.raw" ./target/release/bin/main
cd ../..

# 2) 规范化写入 / CI 只比对
python3 -m tools.xtask contract write --raw apps/server/target/openapi.raw \
  --spec contracts/openapi/lanlu.v1.json [--check]

# 3) P0 覆盖 + fixture schema + breaking
python3 -m tools.xtask contract check
python3 -m tools.xtask contract check --base origin/nightly
```

- **必须规范化**：ignite `SwaggerGenerator` 用 `HashMap` 汇总路径，迭代顺序不稳定；
  直接提交原始输出会让 diff 守卫抖动。`contract write` 做 `sort_keys` + 2 空格缩进。
- `contract check`：P0 前缀（auth/archives/assets/tankoubons + `/api/search`、
  `/api/download_url`、`/api/metadata_plugin`）每条必须有 summary/tags/2xx response
  schema（HEAD 豁免响应体）；fixture 按 manifest 与 request/response schema 校验；
  v1 只追加 breaking（删 path/method/response/property、type/format 变化、
  nullable 收紧、新增 required、收紧 enum、删参数/参数变 required）。
- CI：build job 在 `cjpm build` 后跑导出 + `contract write --check`；guards job（always）
  跑 `contract check`，base 缺失时回退 `origin/nightly`；`contracts/**` 在
  `tools/xtask/affected.py` 显式闭包到 `lanlu`/`lanlu_client_next`/`xtask`。
- oasdiff 是可选增强：`OASDIFF_BIN` 或 `vars.OASDIFF_URL` 存在时委托
  `oasdiff breaking --fail-on ERR`，二进制不可执行/下载失败时降级内置检查
  （国内 runner 不无条件拉 GitHub）。
- fixture 双端锁：服务端 `contract_fixture_test.cj` 对 login 响应逐字节比对
  `JsonCodec.encode`（fixture 必须保持 JsonWriter 紧凑单行）；桌面
  `contract_fixture_test.cj` 用同一批 fixture 反序列化。新增 fixture 要登记
  `contracts/fixtures/v1/manifest.json`。
- 自测：`python3 -m unittest tools.xtask.tests.test_contract`、
  `python3 -m unittest tests.test_contract_artifact`。

### 本机验证无 1.2.0 SDK 时的替代（仅本地，CI 仍用仓库变量）

```bash
source /workspace/lanlu/.research-local/.compiler-dl/cangjie-1115/envsetup.sh
# 与 SDK 同 build 的 stdx：Cangjie/nightly_build release 的 cangjie-stdx-...zip；
# cjpm 1.3 要求 path-option 指向叶子目录（不是父目录）：
export CANGJIE_STDX_PATH=/workspace/lanlu/.research-local/.compiler-dl/stdx-nightly/linux_x86_64_cjnative/static/stdx
# 服务端 C bridge 依赖（CI server-test 同款）：
apt-get install -y libpq-dev libarchive-dev libavif-dev libbrotli-dev \
  libargon2-dev libvips-dev libheif-dev librocksdb-dev libsqlite3-dev libmysqlclient-dev
```

## 服务端 L2 测试基座（2026-11-30，issue #25 建立）

```text
apps/server/src/shared/testing/test_server_base.cj    # bootstrapForTest / withTestServer / TestSchema / TestDbGate
apps/server/src/integration/                          # 生产依赖图之外的 L2 测试包（package lanlu.integration）
apps/server/src/bootstrap/app.cj                      # buildLanluApp：main() 与测试共用（package lanlu.bootstrap）
apps/server/src/bootstrap/contract.cj                 # contractSwaggerInfo（运行期 Swagger 与导出共用）
apps/server/src/contract_export.cj                    # 根包导出壳 exportContract
apps/server/src/infrastructure/migrations/bootstrap/   # MigrationBootstrap.registerAll()
apps/server/fixtures/                                 # WASM host-call fixture
```

- **独立 schema**：`bootstrapForTest()` 生成 `lanlu_it_<ms>_<seq>`，DSN 追加
  `options=-csearch_path=<schema>,public`，跑全量迁移并种入 admin/普通用户 token；
  `close()` 关池 + `DROP SCHEMA ... CASCADE` + 恢复 `DB_STRING`。
- **必须串行**：`DatabaseConfig`/`ConnectionPool` 是进程单例，所有 DB 测试经
  `TestDbGate` 互斥；不要并发 bootstrap。
- **包布局（issue #53 修正）**：根包 `lanlu` 是 `output-type = "executable"`，
  `cjpm build` 把根包编成可执行文件，**.cjo 只在 `target/release/bin/`，子包
  拿不到**——任何子包都不得 `import lanlu.<符号>` / `import lanlu.*`，否则
  `cjpm build` 报 `error: can not find package 'lanlu'`。`cjpm test` 以库方式
  编译根包，长期掩盖了该缺陷（GitHub Build 2026-11-30 连红就是它）。
  共享代码放子包（如 `lanlu.bootstrap`），依赖方向只能 root → subpackage。
  静态守卫：`python3 tools/check-server-package-layout.py`（GitHub
  `Build backend` 直接执行；Gitea 由 guards 的
  `python3 -m unittest discover -s tests` 覆盖）。
- `lanlu.shared.testing` 仍只能被 `lanlu.integration` 这类生产依赖图之外的包
  引用；放进 contexts/migrations 会触发 `routes → … → testing → routes`
  编译环（首轮实测）。
- **CI**：`server-test` 主 step `--exclude-tags Integration` 保持 blocking；
  新 L2 step `--include-tags Integration` 先 non-blocking（观察期至 2026-12-07）。
- **本机跑**：

```bash
source /workspace/lanlu/.research-local/.compiler-dl/cangjie-1115/envsetup.sh
export CANGJIE_STDX_PATH=/workspace/lanlu/.research-local/.compiler-dl/stdx-nightly/linux_x86_64_cjnative/static/stdx
export DB_STRING='postgres://pgtest:pgtest@127.0.0.1:5432/lanlutest?sslmode=disable&pool.max=5'
cd apps/server
cjpm test --no-color --timeout-each 120s --show-all-output            # 全部
cjpm test --no-color --include-tags Integration --show-all-output     # 仅 L2
cjpm test --no-color --exclude-tags Integration --show-all-output     # 仅既有
```

- **坑 1**：`cjpm update` 前要先构建 `packages/{postgresql-driver,rocksdb_ffi}/native/*.a`
  （CI 的 `Pre-generate C bridge static libs` step），否则报
  `can not find the library 'lanlu_pg_bridge'`。
- **坑 2**：alpha cjpm 会重写 `apps/server/cjpm.lock` 为 v1，提交前
  `git checkout -- apps/server/cjpm.lock`。
- **坑 3**：`cjpm test` 的 tag 过滤在**运行期**生效，编译期仍会编译全部测试文件；
  L2 编译错误会先让主 step 变红，这是预期（代码必须可编译）。
- **迁移 down**：接口只有 up；仅 V009 有 down，整体回滚靠 DROP SCHEMA。

## 桌面 P0 测试与并行前置（2026-11-30，issue #26）

- **测试缝隙（默认行为不变）**：`LanluApi` 构造新增可选 `readTimeout` /
  `uploadReadTimeout` / `sleepFn`；上传分片重试收敛到 `net/retry.cj` 的
  `RetryPolicy`（408/429/5xx，1s/2s/4s 指数退避，上限 8s）。假时钟测试传
  `sleepFn: {d => recorder.sleep(d)}` 记录 Duration，不再真 sleep。
- **fake net**：`apps/desktop/src/net/fake_http_server_test.cj` 的 `FakeHttpServer`
  绑 `127.0.0.1:0`，解析请求行/头/Content-Length body，handler 返回
  `FakeHttpResponse(status, body, contentType, stallMs)`；每请求 `Connection: close`。
- **model 状态机**：`app/model_flow_test.cj` 用 `AppModel(settings, persistSettings:,
  offlineCachePrewarm: Some(spawn { OfflineCache.open(tempDir) }))` 走真实生产路径；
  fake server 模拟 info/login/TOTP/me/categories/search/upload/taskpool/SSE。
  驱动方式：调用 model 方法 → 循环 `pump()` 直到目标 State → `commitPendingPage()`
  （`navigate()` 只置 pending，不立即改 `page.value`）。上传轮询用注入 sleeper
  瞬时完成；taskpool SSE 用 `event: snapshot\ndata: {...}\n\n` 响应体。
- **离线崩溃恢复**：写入后**不 close**，递归复制运行中的 RocksDB 目录（含 WAL），
  重开副本验证 response/progress/search 对象；数据量要小、复制期间无并发写者。
  该用例发现并修复 `markProgressFailed` 丢 `page/queued_at` 的真实缺陷。
- **共享工作目录写者**：测试临时目录统一 `testTempDir()`（TMPDIR/TEMP/TMP/HOME，
  全部不可用即失败，**不回退 cwd**）；固定 `/tmp/...` 输出改独立临时目录。
- **本机跑桌面测试（1.2.0，无 SDL3 时）**：
  - 工具链：`/workspace/.cjv/toolchains/sts-1.2.0` + `/workspace/.cjv/stdx/sts-1.2.0/static/stdx`；
    FUSE 工作区 stat 很慢，建议把源码/工具链/构建产物复制到 `/tmp` 本地盘再跑。
  - 首轮 `cjpm test --no-run -j 8 --parallel 1` 会跑各包 build.cj（含 cargo）；
    之后加 `--skip-script` 跳过，否则每次 cargo 重链 native 很慢。
  - SDL3/TTF 用 `tools/verify-cui-interactions.sh` 同款桩库；系统装
    libavformat/avcodec/avutil/libass/libvlc/libvips/librocksdb。
  - 本机 Rust 静态库若来自不同 rustc 版本，链接会报 `rust_eh_personality`
    重复定义；只在本地构建副本的 `cjpm.toml` 加 `--allow-multiple-definition`，
    **不要入库**（CI 同一 rustc 构建无此问题）。
  - cjpm 1.2 的 `--report-path` 是**目录**（每用例一个 XML）；`tools.xtask`
    按单文件解析会显示 `total=0`，但退出码/status 仍可为 passed，以直接
    `cjpm test` 的 Summary 为准。
- **串行/并行数据（本机 14 核，283 例）**：串行 13.03s；`--parallel 4` 7.63s；
  `--parallel nCores` 3 轮 6.58–6.76s，均 283/283。CI 仍保留 `--parallel 1`：
  CI job 是 13 分钟级、绝对收益约 6s，run 1509 的 48 分钟挂起根因未取到。
  详见 `docs/testing-roadmap.md` §10.1.9。

## lint 基线门禁（2026-11-30，issue #31 建立）

```text
tools/check-lint.py                   # cjfmt staging+diff / cjlint JSON / baseline / 新增文件判定
tools/lint-baseline.toml              # toolchain + 按目录包的 format/lint 存量计数
tests/test_lint_gate.py               # 28 例：逻辑 / baseline / git / fake 工具 / workflow / 版本
```

- **CI 位置**：`.gitea/workflows/build.yaml` 的 `client-next-test`（已有 1.2.0 SDK）
  在 SDK 安装后、Rust/编译前执行；artifact `lint-report` 由 `if: always()` 上传
  （soft-fail）。不在 guards 装 SDK（10 分钟预算；issue #31 依赖项允许挪到已有
  SDK 的 job）。失败时该 job 的 marker 不写，经 `plan.desktop` → `ci-required` 变红。
- **命令对齐**：`cjfmt -d <staging> -c apps/desktop/cangjie-format.toml`；
  `cjlint -f apps/desktop/src -r json`。`toolchain/versions.toml` desktop 与
  baseline `toolchain` 双重校验，版本不一致 exit 2。
- **判定**：`git diff --diff-filter=A --find-renames <base>...HEAD` 的新增 `.cj`
  有格式 diff 或 lint issue → exit 1。存量计数只报告，不判红——cjlint 1.2.0 的
  G.FUN.03 等跨文件规则输出顺序相关（同一条 issue 会在 `net/`、`img/` 孪生测试
  文件间移动），Phase 3 ratchet 暂缓。
- **baseline 必须来自干净树**：

  ```bash
  git archive HEAD apps/desktop/src apps/desktop/build.cj \
    apps/desktop/cangjie-format.toml | tar -x -C /tmp/lint-clean
  source /workspace/.cjv/toolchains/sts-1.2.0/envsetup.sh
  python3 tools/check-lint.py --root /tmp/lint-clean \
    --baseline /tmp/lint-baseline.toml --write-baseline
  ```

  主 worktree 的 `apps/desktop/src/ui/embedded_logo.cj` 是 gitignore 生成物，不能
  进 baseline（会多 2 条 lint）；CI 在构建前跑 lint，对应干净 checkout。
- **本机跑**：脚本从 `cjc` 反推 SDK 根并补 `CANGJIE_HOME`/`LD_LIBRARY_PATH`
  （cjlint 1.2.0 无 RUNPATH）；FUSE 工作区不要对每条 issue 做 `Path.resolve()`
  （实测可挂住数分钟），报告路径已改为纯字符串归一化。
- **验证**：`python3 -m unittest tests.test_lint_gate -v`；真实基线与新增文件探针
  的复现命令见 `docs/issues/31/tests.md`。

## 合并窗口重试与失败可见性（2026-11-30，issue #52）

```text
.gitea/workflows/merge-window.yml   # Clone fetch / actions/runs 重试与失败退出
tests/test_merge_window.py          # 11 既有 + 9 新增（6 静态 + 3 行为）
docs/issues/52/{requirements,design,tests,review}.md
```

- **背景**：2026-W49 窗口连续 3 次失败（runs 1736–1738）。fetch 无重试
  （HTTP 554 / `expected 'packfile'`）；Forgejo 丢 stderr（run 1736 只剩
  无文本 exit 1）；门禁 `curl actions/runs` 554 时旧逻辑 `exit 0`，job
  显示成功，窗口静默丢失。
- **Clone fetch**：最多 3 次尝试；失败后 `rm -rf .git/refs/remotes` +
  `rm -f .git/FETCH_HEAD`；退避 5s/15s；`2>&1` 把 git 错误并入 stdout；
  最终 `::error::`（写 stdout）+ `exit 1`。
- **门禁 API**：`curl -sfS --connect-timeout 10 --max-time 60` 最多 3 次
  （5s/15s）；HTTP 554、超时、0 字节响应都算失败；耗尽后**不合并**，
  `::error::` + `exit 1`。`total == 0` 的"无 run 跳过"语义保留（仅加日志）。
- **测试模式**：`extract_workflow_step()` 提取真实 `run: |` 块执行；fake
  `sleep` 记录 `[5, 15]`、fake `curl` 注入 554；临时 bare origin 断言 API
  失败时 main 不动/无 tag，成功路径仍产生 `--no-ff` merge commit 与窗口
  tag。最后一个 step 没有后续 `- name:`，提取 helper 必须以 EOF 收尾。
- **坑**：`.gitea/**` 变更会让 `xtask test --changed` 全局 fan-out；本机缺
  cjc/cjpm 时表现为大量 `config_error`（不是代码回归）。Wayland mock
  compositor 用例需要合成器/`WAYLAND_DISPLAY`，沙箱里必然失败。
- **激活约束**：`schedule` 只从默认分支加载 workflow。修复先进 nightly；
  若窗口触发时 main 仍是旧版，新逻辑要到修复进入 main 后的下一个窗口才
  生效；W50 若因 554 失败，需维护者从 nightly 手动 dispatch 或走紧急流程。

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
| `tar: <dir>: Cannot open: No such file or directory` | 多为 `upload-artifact.sh` 多文件同目录：tar `-C` 是累积语义。脚本已改绝对目录；用 `UPLOAD_ARTIFACT_DRY_RUN=1` 复现 |
| 测试在 runner 上 `PermissionError: '/repo'` | 不要硬编码 `/repo`（runner 工作区属主不是 runner 用户）；用 `TemporaryDirectory` |
| plan 要求运行的 job 显示 `success (Has been skipped)` | Gitea 语义；看 marker step 的 `ran=true` job output 是否出现在 needs.outputs |
| 聚合 job 长时间 `Blocked by required conditions` | `needs` 指向被跳过的 job（go-gitea#27906 形态）；聚合 job 去掉 `needs`，轮询 commit status |
| `contract write --check` 报 out_of_date | 服务端重新导出后跑 `contract write`（无 `--check`）并提交 artifact；不要手改 JSON |
| oasdiff 下载/执行失败 | 内置 v1 append-only 检查兜底；`try_oasdiff` 对 OSError 返回 warning 而非 traceback |
| `cjpm test` 依赖扫描阶段零输出挂住 | 本机 1.3.0-alpha 实测 cjc 阻塞在 `anon_pipe_write`、cjpm futex 等待；用 `-j 1 --parallel 1` 复跑（CI 1.2.0 未复现） |
| `cjpm update` 报 `can not find the library 'lanlu_pg_bridge'` / `lanlu_rocksdb_bridge` | 先按 CI 的 `Pre-generate C bridge static libs` 构建 `packages/*/native/*.a` |
| `cjpm build` 报 `can not find package 'lanlu'`（子包 import 根包符号） | 根包是 executable，子包拿不到 `.cjo`；把共享代码移到子包（如 `lanlu.bootstrap`），用 `python3 tools/check-server-package-layout.py` 定位违规；`cjpm test` 全绿不代表 build 能过 |
| 测试基座 import 根包后出现 `cyclic dependency: routes → … → testing → lanlu → routes` | `lanlu.shared.testing` 只能被生产依赖图之外的 `lanlu.integration` 引用；不要在 contexts/migrations 包内 import 它 |
| L2 用例打印 `[skip]` | 数据库不可达/扩展缺失；CI 的 `[skip]` 守卫会判红。本地起 PG + 预装 `pg_trgm`/`unaccent` |
| `parse the 'cjpm.lock' file failed` / lock 变成 `version = 1` | 1.3.0-alpha 构建会重写 lock（桌面 `apps/desktop/cjpm.lock` 同样）；用 1.2.0 前 `git checkout --` 对应 lock |
| `build-script: symbol lookup error ... CJ_MCC_StartLocalRegion` | `apps/desktop/build-script-cache` 是 alpha 编译的旧二进制；删除该缓存后用 1.2.0 重编 |
| 链接报 `rust_eh_personality` multiple definition | 本地 `liblgpu_native.a` / `libfontkit_native.a` 来自不同 rustc；本地构建副本可临时加 `--allow-multiple-definition`，不要入库 |
| `xtask test` 显示 `total=0` 但 status=passed | cjpm 1.2 的 `--report-path` 是目录（每用例 XML）；xtask 按单文件解析。以直接 `cjpm test` Summary 为准 |
| `cjfmt`/`cjlint` 版本与 baseline `toolchain` 不一致 | 用新 SDK 重跑 `tools/check-lint.py --write-baseline` 并提交；不要手改计数 |
| lint 门禁把新增文件判红 | 本地 `python3 tools/check-lint.py --base origin/main --report-dir /tmp/lint` 复现；格式按 `cjfmt.diff` 修，lint 按 `cjlint.json` 修 |
| `cjlint 未生成报告` / `cjfmt 执行失败` | 看 `target/lint/*.log`；工具缺失/非零退出按 config_error（exit 2），不要当成通过 |
| baseline 出现 `embedded_logo.cj` 的计数 | 该文件是 gitignore 生成物；用 `git archive HEAD` 的干净树重生成 baseline |
| merge-window Clone fetch / actions/runs 报 554 | 已内建 3 次 5s/15s 重试；耗尽会 `::error::` + 非零退出（issue #52）。仍失败时看日志中的尝试次数与 curl/git 错误文本 |

## 已知坑

- `plugins` 表列顺序：`has_schema`(BOOLEAN, $17) 在 `parameters`(JSONB, $18) 之前；`::jsonb` 只能落在 $18（issue #13）。
- DAO 中 `vjson()` 绑定 JSONB 文本，写 `::jsonb` 列；`vbool()` 直接绑 BOOLEAN。
- `tools.xtask` 会聚合所有 `cjpm.toml`；`apps/server` 是 `lanlu` 目标，`apps/server` 之外的 Cangjie 包为独立 target。
- 用 1.3.0-alpha 工具链构建会**重写 `apps/server/cjpm.lock` 与 `apps/desktop/cjpm.lock`
  为 version=1 格式**（依赖图展开）；这是本机工具链差异，提交前必须
  `git checkout -- apps/server/cjpm.lock apps/desktop/cjpm.lock`，否则 CI 的
  `cjpm update` 零 diff 守卫会红，1.2.0 的 cjpm 也会直接解析失败。
- `bin-dependencies.path-option` 在 cjpm 1.3 下必须指向 `.../linux_x86_64_cjnative/static/stdx`（含 `.cjo` 的叶子目录）；指向父目录会报假错误 “imports package ... but it is not added as a dependency”。
- 契约 fixture 的 login 响应是**紧凑单行**（服务端逐字节比对）；其他 fixture 可格式化，但改动后都要过 `contract check`。
- 契约导出会包含**全部**已注册路由（非 P0 以默认 `200 OK` 出现），因此新增/删除任何路由都会让 artifact diff 守卫变化，属预期。
- 服务端 DB 测试每个用例重建 schema + 全量迁移（本地约 1.5–2s/例）；用例增长后应改
  「suite 级 schema + 事务/TRUNCATE」，但当前 ~15 例可接受。
- `Migration` 接口只有 `up()`；写迁移测试时不要假设 `down()` 存在（仅 V009 有）。

## extension 单测基座（2026-11-30，issue #27 建立）

```text
apps/extension/test/
  fakes/chrome.ts            # storage/tabs/runtime/messaging/alarms/action，callback + onChanged
  fakes/fetch.ts             # 请求记录、JSON/SSE 响应；未配置 URL 直接抛错
  background-harness.ts      # new Function 加载真实 background.js + 只读出口 + waitFor
  fixtures/message-protocol.json  # popup 消息 / 队列 persist / 服务端 SSE v2 六类事件
  background.test.ts / background-logic.test.ts / message-protocol.test.ts / lib-chrome.test.ts
```

```bash
cd apps/extension
pnpm install --frozen-lockfile
pnpm test            # vitest run：4 files / 61 tests
pnpm run typecheck   # test/**/*.ts 也在 tsconfig include 内
pnpm run build       # plasmo 入口不变，测试不打进产物
```

- 不重构 `background.js`：它无 import/export、顶层注册 chrome 监听；harness 用
  `new Function` 注入 fake chrome/fetch，并在末尾追加只读出口。出口引用的函数改名会
  让测试加载即抛 `ReferenceError`（有意，避免静默失去覆盖）。
- fake fetch 对未配置 URL 抛错，测试不会触网；`setTimeout` 钳制 ≤5ms（SSE completed
  内部有 200/700ms 读详情重试），断言用 `waitFor` 等最终状态，不用固定 sleep。
- CI：`.gitea/workflows/extension.yaml` 与 `.github/workflows/extension.yml` 在
  install 后、build/typecheck 前执行 `pnpm test`；触发条件未改（仍 push-only）。
- **基于 main 的分支注意**：main 的 `.gitea/workflows/build.yaml` 仍是 `on: [push]`
  （无分支过滤），push 分支会触发全量 build；nightly 才有 affected 门禁。改
  `.gitea/**` / `.github/**` 还会让 plan 走 `CONFIG_PREFIXES` 全量兜底。
- 2026-11-30 实测：push 触发 extension run 1747，但 checkout 的 `git fetch` 连续
  524/554（`fatal: expected 'packfile'`），job 在 install/test 前失败；同期
  `build.yaml` run 1746 的 orm/server/mcp/guards 同样 554，build/client-next 为
  docker.io 超时。属仓库外基础设施，不能当作代码信号；也不要 push 空 commit 重跑
  （追加 run）。
- issue #27 的测试暴露并修复了 `pickLatestEntryByUrl` 比较器 bug（第二个操作数误用
  `b.createdAt`，应为 `a.createdAt`）；回归用例在 `background-logic.test.ts`。
- 基于 main 的 issue branch 改 `docs/testing-roadmap.md` 会与 nightly 的 #26 修改
  冲突；按规则跳过 nightly 自动合并，在 issue/PR 注明，留给合并窗口。

## 相关文件

- `tools/xtask/`（测试编排）
- `.gitea/workflows/build.yaml`（plan / 门控 / summary / ci-required / L2 non-blocking step）
- `apps/server/src/shared/testing/test_server_base.cj`、`apps/server/src/integration/`
  （服务端 L2 测试基座与用例包，issue #25）
- `apps/server/src/infrastructure/migrations/bootstrap/bootstrap.cj`
  （迁移注册单一入口；测试与 main 共用）
- `scripts/ci-summary.sh`、`scripts/upload-artifact.sh`、`scripts/download-artifact.sh`
- `tests/test_ci_plan.py`、`tools/xtask/tests/test_real_repo_closure.py`
- `contracts/`（`openapi/lanlu.v1.json` 生成物、`fixtures/v1/`、README）
- `tools/xtask/contract.py`、`tests/test_contract_artifact.py`
- `tools/check-server-package-layout.py`、`tests/test_server_package_layout.py`
  （服务端子包不得 import 根包的静态守卫，issue #53）
- `tools/check-lint.py`、`tools/lint-baseline.toml`、`tests/test_lint_gate.py`
  （桌面 cjfmt/cjlint 报告与存量基线，issue #31）
- `.gitea/workflows/merge-window.yml`、`tests/test_merge_window.py`
  （每周合并窗口与 fetch/API 重试，issue #52）
- `docs/issues/52/{requirements,design,tests,review}.md`（合并窗口重试记录）
- `docs/issues/31/{requirements,design,tests,review}.md`（lint Phase 1/2 记录）
- `docs/issues/24/{requirements,design,tests,review}.md`（契约 Phase 2A 记录）
- `docs/issues/23/{requirements,design,tests,review}.md`（affected 门禁设计与实测记录）
- `apps/extension/test/`、`apps/extension/vitest.config.ts`
  （extension fake 浏览器 API、background harness、协议 fixture，issue #27）
- `.gitea/workflows/extension.yaml`、`.github/workflows/extension.yml`
  （extension `pnpm test` 接入点）
- `toolchain/versions.toml`（Cangjie 1.2.0 / Node / pnpm / Python 版本）
- `justfile`（`just test`、`just ci`）
