# issue #53 方案设计：共享应用构造移入 `lanlu.bootstrap`

## 最小变更

1. 新增子包 `apps/server/src/bootstrap/`（`package lanlu.bootstrap`）：
   - `app.cj`：从根包 `apps/server/src/app.cj` 原样搬移 `buildLanluApp`；
   - `contract.cj`：从根包 `contract_export.cj` 搬移 `contractSwaggerInfo`。
2. 删除 `apps/server/src/app.cj`；根包只保留 `main.cj` 与导出壳
   `contract_export.cj`（`exportContract` 仍在根包，import 子包的
   `contractSwaggerInfo`——root → subpackage 方向合法）。
3. `main.cj` 增加 `import lanlu.bootstrap.buildLanluApp`；
   `shared/testing/test_server_base.cj` 改为
   `import lanlu.bootstrap.buildLanluApp`。
4. 新增静态守卫 `tools/check-server-package-layout.py`：
   - 扫描 `apps/server/src/**/*.cj`；
   - `import lanlu`、`lanlu.*`、`lanlu.{...}` 一律违规；
   - `import lanlu.<seg>...` 的 `<seg>` 必须是 `src/` 下真实存在的子包目录
     （`bootstrap/contexts/infrastructure/integration/routes/shared`），否则视为
     导入根包符号（`lanlu.buildLanluApp` 形态）；
   - 根包文件同样扫描（同包共享作用域，不应 import 根包符号）。
5. CI 接线：
   - GitHub `.github/workflows/build.yml` 的 `Build backend` 步骤在 `cjpm build`
     前执行守卫（容器补装 `python3`）；
   - Gitea guards 已跑 `python3 -m unittest discover -s tests`，
     `tests/test_server_package_layout.py` 自动纳入。
6. 文档修正：`docs/skills/issue-pipeline.md` L2 小节与失败处理表；
   `docs/testing-roadmap.md` §10.1.8；`integration/package.cj` 注释。

## 涉及文件

```text
apps/server/src/bootstrap/app.cj                    新增（buildLanluApp）
apps/server/src/bootstrap/contract.cj               新增（contractSwaggerInfo）
apps/server/src/bootstrap/bootstrap_test.cj         新增（2 例纯构造测试；check-new-tests 证据）
apps/server/src/app.cj                              删除
apps/server/src/contract_export.cj                  改 import、删 contractSwaggerInfo
apps/server/src/main.cj                             增加 lanlu.bootstrap import
apps/server/src/shared/testing/test_server_base.cj  改 import
apps/server/src/integration/package.cj              注释修正
tools/check-server-package-layout.py                新增静态守卫
tests/test_server_package_layout.py                 新增 16 例守卫测试
.github/workflows/build.yml                         Build backend 前执行守卫
docs/skills/issue-pipeline.md                       包布局事实修正
docs/testing-roadmap.md                             §10.1.8 事实修正
docs/issues/53/*                                    流水线记录
```

## 替代方案

| 方案 | 否决原因 |
| --- | --- |
| 根包改 `output-type = "static"`/库 | 会改变交付物形态，issue 明确非目标 |
| 把 `test_server_base` 移回根包 | 根包测试文件可 import 根包符号，但测试基座需要被 `lanlu.integration` 复用；且根包继续膨胀，未解决“子包不可 import 根包”的结构问题 |
| 只在 `test_server_base.cj` 用同包复制一份 `buildLanluApp` | 逻辑漂移风险，测试与生产构造不再同源，违背 issue #25 设计 |
| 仅靠 code review，不加静态守卫 | issue 要求“禁止任何子包 import 根包”，必须可机械验证；`cjpm test` 无法暴露 |

## 回滚

单个 commit 反向应用即可：恢复 `apps/server/src/app.cj`、把
`contractSwaggerInfo` 放回 `contract_export.cj`、还原三处 import，并删除
`bootstrap/`、守卫脚本与测试。无数据迁移、无配置变更、无生产数据影响。

## 兼容性

- 服务端对外行为不变：`buildLanluApp` 参数、路由、中间件、Swagger 元信息逐字搬移。
- 契约导出入口 `main()` 的 `LANLU_EXPORT_CONTRACT` 早退逻辑不变。
- 包名 `lanlu.bootstrap` 为新增公开包；无既有代码依赖根包 `lanlu.buildLanluApp`
  （仅测试基座一处，已改）。
