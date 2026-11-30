# issue #53 审查记录

## 变更范围

| 文件 | 类型 | 说明 |
| --- | --- | --- |
| `apps/server/src/bootstrap/app.cj` | 新增 | `buildLanluApp` 逐字搬移（package `lanlu.bootstrap`） |
| `apps/server/src/bootstrap/contract.cj` | 新增 | `contractSwaggerInfo` 搬移 |
| `apps/server/src/bootstrap/bootstrap_test.cj` | 新增 | 2 例纯构造测试；同时满足 `check-new-tests.py` 的区域测试证据 |
| `apps/server/src/app.cj` | 删除 | 根包不再持有应用构造 |
| `apps/server/src/contract_export.cj` | 修改 | 根包导出壳保留；改 import `lanlu.bootstrap.contractSwaggerInfo` |
| `apps/server/src/main.cj` | 修改 | 增加 `import lanlu.bootstrap.buildLanluApp` |
| `apps/server/src/shared/testing/test_server_base.cj` | 修改 | 根包 import → `lanlu.bootstrap.buildLanluApp` |
| `apps/server/src/integration/package.cj` | 注释 | 修正包布局假设 |
| `tools/check-server-package-layout.py` | 新增 | 静态守卫（扫描 `apps/server/src/**`） |
| `tests/test_server_package_layout.py` | 新增 | 16 例守卫回归 |
| `.github/workflows/build.yml` | 修改 | 安装 python3；`Build backend` 在 `cjpm build` 前跑守卫 |
| `docs/skills/issue-pipeline.md`、`docs/testing-roadmap.md` | 文档 | 修正“测试基座可 import 根包”的错误假设 |
| `docs/issues/53/*` | 文档 | 流水线记录 |

未触碰 `web/dist`、`data/`、`master.key`、SQLite、日志、截图、凭证；未合并
main/master、未部署、未手动 dispatch。

## 自查

| 检查项 | 结论 |
| --- | --- |
| 行为一致性 | `buildLanluApp` / `contractSwaggerInfo` 函数体逐字搬迁；`main()` 调用参数、路由注册、中间件顺序、Swagger 元信息、契约导出早退逻辑均未变 |
| 依赖方向 | root（`main`/`contract_export`）→ `lanlu.bootstrap` → `routes`/`infrastructure`；无子包 import 根包；`lanlu.bootstrap` 不依赖 testing/integration，无编译环 |
| 错误处理 | 守卫对缺失 `apps/server/src` 返回 exit 2；违规列出 `path:line: statement` 并 exit 1；CI step 直接失败，不会静默跳过 |
| 安全 | 守卫只读源码，不访问网络、不写文件；未引入凭证/日志泄露 |
| 性能 | 静态扫描每个 `.cj` 一次（数百文件，<1s）；服务端运行期零变化 |
| 兼容性 | 新增公开包；根包不再导出 `buildLanluApp`/`contractSwaggerInfo`，仓库内唯一使用点（测试基座）已改；契约导出入口不变 |
| 误报风险 | 守卫按 `src/` 实际子包目录判定，新增子包无需改守卫；支持通配/花括号/别名/`public import`，忽略注释；有 16 例正反用例 |
| CI 影响 | `.github/**` 属 `CONFIG_PREFIXES`，PR 会触发全量矩阵（issue #23 设计如此）；GitHub `Build` 本身 `on: [push]`，推送后自动验证 |
| 文档 | skill 与 roadmap 的旧结论已改正；issue-52 的夜间合并章节不受影响（相关文件列表插入点已避开其 hunk） |
| 未完成/风险 | 本地为 1.3.0-alpha 工具链（CI 为 1.2.0）；`cjpm.lock` 被 alpha 改写，提交前恢复；CI 首轮 guards 的真实违规（新增产品文件缺区域测试）已由 `bootstrap_test.cj` 修复；`build`/`server-test`/`orm-test`/`client-next-test` 首轮失败均为 SDK 下载或 docker.io 拉取等基础设施问题，需以第二轮 run 复核 |

## 审查结论

最小变更、无运行期行为变化；根因（子包 import 根包）由静态守卫机械防止，
并有正向构建与测试证据。**通过**，待 CI run 交叉确认。
