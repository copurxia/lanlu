# issue #53 测试记录

## 先失败：静态守卫先于修复建立

新增 `tools/check-server-package-layout.py` 与 `tests/test_server_package_layout.py`
后，在未修改代码的树上运行：

```bash
cd <lane>
python3 -m unittest tests.test_server_package_layout -v
```

结果：**16 例中 3 失败**（RED），失败正是 issue 描述的历史违规与未接线项：

```text
FAIL: test_no_subpackage_imports_root_package
  Violation(path='apps/server/src/shared/testing/test_server_base.cj', line=9,
            statement='import lanlu.buildLanluApp')
FAIL: test_build_bootstrap_subpackage_exists
  AssertionError: 共享应用构造应位于 lanlu.bootstrap 子包
FAIL: test_github_build_runs_guard
  AssertionError: 'tools/check-server-package-layout.py' not found
```

其中 `test_no_subpackage_imports_root_package` 的失败输出与 issue 给出的
`git grep` 唯一违规完全一致，证明守卫能复现确定性缺陷。

## 修复后：守卫变绿

```bash
python3 -m unittest tests.test_server_package_layout -v
# Ran 16 tests ... OK

python3 tools/check-server-package-layout.py
# server package layout ok: no subpackage imports the root package 'lanlu'
# exit=0
```

## 覆盖矩阵

| 验收标准 | 测试 |
| --- | --- |
| 子包 import 根包符号（`lanlu.buildLanluApp`）判违规 | `ScanSourceTests.test_subpackage_import_of_root_symbol_is_violation` |
| `import lanlu.*` 判违规 | `test_wildcard_root_import_is_violation` |
| `import lanlu.{...}` 判违规 | `test_brace_root_import_is_violation` |
| 裸 `import lanlu` 判违规 | `test_bare_root_import_is_violation` |
| 别名 / `public import` 变体判违规 | `test_alias_root_import_is_violation`、`test_public_root_import_is_violation` |
| 合法子包 import 不误报（含 `{...}` 花括号 import） | `test_subpackage_imports_are_allowed` |
| 根包文件同样不得 import 根包符号 | `test_root_package_files_are_scanned_too` |
| 注释中的 import 不误报 | `test_comments_are_ignored` |
| 真实树无子包 → 根包 import（防回归） | `RealRepositoryTests.test_no_subpackage_imports_root_package` |
| `lanlu.bootstrap` 子包存在且包名正确 | `test_build_bootstrap_subpackage_exists` |
| 新子包无需额外配置即可被识别 | `test_scan_tree_accepts_new_subpackage_without_config_changes` |
| GitHub Build 执行守卫 | `CiWiringTests.test_github_build_runs_guard` |
| Gitea guards 的 unittest discover 覆盖本测试 | `test_gitea_guard_unittest_discovery_covers_this_file` |

## 系统回归

```bash
python3 -m unittest discover -s tests
# 基线（修复前 main）: Ran 140 tests ... OK
# 修复后（含新增 16 例）: 见下方最终记录
```

## 编译/构建验证

- 本地无 cjpm 1.2.0（仓库 CI 版本）；用 `/workspace/lanlu/.research-local/.compiler-dl/cangjie-1115`
  （1.3.0-alpha.20261115001016）按 CI 同款步骤验证：预生成
  `liblanlu_rocksdb_bridge.a` / `liblanlu_pg_bridge.a` → `cjpm update` →
  **`cjpm build` success（0 error）**。关键路径 `lanlu.shared.testing` 先于根包
 成功编译，证明 `import lanlu.bootstrap.buildLanluApp` 在 build 模式可解析；
  产物布局与根因一致：根包 `lanlu.cjo` 只在 `target/release/bin/`，子包
  `.cjo` 在 `target/release/lanlu/`。
- 1.3.0-alpha 会把 `apps/server/cjpm.lock` 重写为 version=1；提交前执行
  `git checkout -- apps/server/cjpm.lock`（CI 的 1.2.0 需要 version=0）。
- GitHub `Build`（`on: [push]`）在分支推送后自动执行，是 `cjpm build` 的真实
  验收通道；不手动 dispatch。

## 最终结果

| 验证 | 命令 | 结果 |
| --- | --- | --- |
| 守卫 RED（修复前） | `python3 -m unittest tests.test_server_package_layout -v` | `Ran 16`，**3 failed**（含 `test_server_base.cj:9`） |
| 守卫 GREEN（修复后） | 同上 | `Ran 16 tests`，**OK** |
| 守卫 CLI | `python3 tools/check-server-package-layout.py` | exit 0；fixture 违规样例 exit 1 并打印 `path:line` |
| Python 全量守卫 | `python3 -m unittest discover -s tests` | `Ran 156 tests`，**OK** |
| xtask 单测 | `python3 -m unittest discover -s tools/xtask/tests -t .` | `Ran 99 tests`，**OK** |
| 依赖解析 | `cjpm update`（1.3.0-alpha 本机） | success |
| build 模式（核心验收） | `cjpm build` | **success（0 error）**；`lanlu.shared.testing` 编译通过 |
| 服务端全量测试 | `cjpm test --skip-build --parallel 1 --timeout-each 180s`（本地 PG，`DB_STRING`） | **TOTAL: 35 / PASSED: 35 / SKIPPED: 0 / ERROR: 0 / FAILED: 0**（含新增 bootstrap 2 例） |
| 新增测试守卫 | `python3 tools/check-new-tests.py --base 14bc54c6` | OK（`bootstrap_test.cj` 为 `apps/server` 区域测试证据） |
| lock 守卫 | `git checkout -- apps/server/cjpm.lock` | 恢复 `version = 0`，无 diff |

### bootstrap 纯构造测试（2 例）

| 用例 | 断言 |
| --- | --- |
| `contractSwaggerInfoStableTest` | title=`Lanlu API`、version=`1.0.0`、description 含 `RouteOption`（运行期 /swagger 与契约导出同源） |
| `buildLanluAppRegistersRoutesTest` | 构造出的 `App.router.getRoutes().size > 0`（不连 DB/不监听端口） |

## CI 首轮判读与修复（2026-11-30）

- PR run **3089**（index 1773）/ nightly run **3090**（index 1774）：
  - **guards 真实失败**：`tools/check-new-tests.py` 判定新增产品文件
    `apps/server/src/bootstrap/contract.cj` 缺少 `apps/server` 区域测试证据。
    修复：新增 `apps/server/src/bootstrap/bootstrap_test.cj`（2 例），本地
    `check-new-tests.py` 复算为 OK。
  - **基础设施失败**（与代码无关）：`orm-test` / `server-test` 卡在仓颉 SDK
    下载（cangjie-lang.cn wget 超时），`build` / `client-next-test` 卡在
    `docker.io` 镜像 digest 拉取（i/o timeout），nightly `plan` 在
    `Check out repository code` 失败（fetch）。
  - `plan`（PR）、`mcp`、`wayland-test`、`Build Extension` 成功。
- 因首轮 guards 为真实门禁违规，修复提交会触发一次 PR synchronize run；
  这是修复失败门禁所必需，非手动 dispatch。

CI 结果只记入 issue 评论与本流水线最终报告，不再为记录结果二次提交文档。

