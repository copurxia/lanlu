# Issue #25 审查记录

## 自查项

| 项目 | 结论 |
| --- | --- |
| 是否只改与 issue 相关文件 | 是：测试基座/测试、迁移注册与 runner 抽取、app 构造抽取、CI L2 step、issue 文档与 roadmap |
| 生产行为是否变化 | 否（等价重构）：`main()` 仍先导出契约→初始化池→迁移→KV→auth→tasks→HTTP；`buildLanluApp` 使用原 Config/中间件/404 处理 |
| 迁移注册清单是否漂移 | 否：`MigrationBootstrap.registerAll()` 与原 `main()` 清单逐项一致；注册表按 version 去重 |
| `current_schema()` 兼容性 | search_path 默认 `"$user", public` 时返回 `public`，与原硬编码等价；仅在测试显式 search_path 时改变 |
| DB 测试隔离 | 每个测试独立 schema；`TestDbGate` 串行化；teardown `DROP SCHEMA CASCADE` 后恢复 DSN |
| 失败可见性 | 连不上 DB 打印 `[skip]`（CI 判红）；迁移/种子失败抛异常；L2 step 观察期内软失败但记录 warning |
| 安全 | 测试 token 由 `UserTokenDao` 生成并只存 DB；不写凭证到仓库；schema 名由数字/下划线构成，无注入面 |
| 性能 | 每个 DB 测试重复跑迁移（本地实测见 tests.md）；L2 用例约 10 个，server-test 预算 75 分钟足够；CI 主测试仍 blocking |
| 兼容性 | 不改接口/DTO/迁移 DDL；`runPendingMigrationsOn`/`runReadyMigrationsOn` 只是新增重载 |
| WASM | fixture 不初始化 WasmEdge，只验证 host-call JSON 解析/dispatch/返回；不引入运行时依赖 |

## 重点风险

1. **测试串行化**：`DatabaseConfig`/`ConnectionPool` 是全局单例，`TestDbGate` 是必需
   设计而非可选。若未来把 DB 测试改成并行，必须先把连接池改成可注入/线程隔离。
2. **迁移成本**：每个 DB 用例重建 schema + 全量迁移。用例数增长后应改为
   「suite 级 schema + 每 case 事务/TRUNCATE」，但当前规模（~10 例）可接受。
3. **down 覆盖**：仅 V009 实现 down；整体回滚依赖 DROP SCHEMA。若未来要求逐版本
   down，需要给 `Migration` 接口补 `down()` 并逐条实现（独立 issue）。
4. **L2 观察期**：CI step 软失败到 2026-12-07；到期必须改回 blocking，否则 L2
   失败会被绿色掩盖。已在 workflow 注释与 tests.md 记录。
5. **CI 运行时**：server-test 使用 PG17 service；本地用 PG16 验证，SQL 兼容性风险低
   （迁移已在 CI 既有 job 跑通到 V030）。

## 测试结果（2026-11-30，本机 Cangjie 1.3.0-alpha + PG16）

- 全量 `cjpm test --skip-build --parallel 1 --timeout-each 180s`：
  **PASSED 33 / FAILED 0 / SKIPPED 0**，30.3s。
- `--include-tags Integration`：PASSED 9 / SKIPPED 24（tag 过滤），0 失败。
- `--exclude-tags Integration`：PASSED 24 / SKIPPED 9（tag 过滤），0 失败。
- `python3 -m unittest discover -s tools/xtask/tests -t .`：99 tests OK。
- `python3 -m unittest discover -s tests`：112 tests OK。
- 每次用例后 schema 清理已核对：`pg_namespace` 中残留 `lanlu_*` 为 0。

首轮红灯：`p0SmartFilterEnabledListTest` 断言 `items:[]` 与 V001 的 3 条默认种子
冲突；改为断言种子存在（`未读档案`），不是放宽断言。

## 未执行/待验证

- GitHub Actions 实际执行：镜像/环境仍可能受仓库外依赖影响；本次只做 YAML 静态校验
  （`tests.test_ci_plan` / `tests.test_ci_china` 通过）。
- Gitea CI 实际 run：推送后观察（见 PR 描述与 issue 评论）；L2 step 观察期内软失败。
- cjpm 1.2.0 的 `--include-tags/--exclude-tags` 已对照 release/1.2.0 源码与
  user_guide 确认存在；本机 1.3.0-alpha 实测同样可用。

