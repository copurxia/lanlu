# issue #53 需求分析：cjpm build 不支持子包 import 根包

- 来源：https://git.copur.xyz/copur/lanlu/issues/53
- 事件：GitHub `Build` 工作流 2026-11-30 批量同步中，所有含 issue-25 代码的提交
  在 `build` job 的 `Build backend` 步骤失败；不含 #25 的提交全绿。
- 标题：`[bug] GitHub Build 失败：cjpm build 不支持子包 import 根包（test_server_base → lanlu.buildLanluApp）`

## 问题

`apps/server` 根包 `lanlu` 是 `output-type = "executable"`。issue #25 新增的
`lanlu.shared.testing.test_server_base.cj:9` 直接 `import lanlu.buildLanluApp`：

1. `cjpm build` 先把根包编译成可执行文件，`.cjo` 只落在 `target/release/bin/`；
2. 随后编译子包 `lanlu.shared.testing` 时按普通包查找 `lanlu`，找不到，报
   `error: can not find package 'lanlu'`；
3. `cjpm test` 以库方式编译根包，所以同树测试全过——缺陷只在 build 模式暴露。

这是确定性包布局缺陷，与网络/CI 环境无关。

## 验收标准（来自 issue）

- [ ] 子包不再 import 根包（`apps/server/src` 内无
  `import lanlu.<根包符号>` / `import lanlu.*`）。
- [ ] `buildLanluApp` 与 `contractSwaggerInfo` 移入新的 `lanlu.bootstrap` 子包；
  `main.cj`、`contract_export.cj`、`test_server_base.cj` 改 import。
- [ ] 静态守卫在 CI 生效：违规即失败（当前唯一历史违规为
  `test_server_base.cj:9`）。
- [ ] 服务端原有测试全过（根包 24 + integration 9；L2 仍 non-blocking 观察期）。
- [ ] 文档修正 `docs/skills/issue-pipeline.md` 与 `docs/testing-roadmap.md` 中
  “`lanlu.shared.testing` 在生产依赖图之外所以可以 import 根包”的错误假设。
- [ ] GitHub `Build` 恢复绿色，或给出无法在本环境执行 build 的明确阻塞证据。

## 边界与非目标

- 不修改 `output-type`、构建体系或 cjpm 版本。
- 不修 GitHub 网络/CI 环境问题。
- 不重构 routes/contexts 的包结构；只做最小搬迁。
- 不合并 main/master、不部署。

## 风险

| 风险 | 缓解 |
| --- | --- |
| 搬迁后 root↔subpackage 依赖方向仍有隐藏违规 | 新增 `tools/check-server-package-layout.py` 按 `src/` 实际子包目录动态判定，覆盖通配/花括号/别名/public import |
| 测试包 import 变化引入编译环 | `lanlu.bootstrap` 只依赖 routes/infrastructure，不依赖 testing/integration；测试在本地编译验证 |
| 本地无 1.2.0 工具链，无法完整复现 GitHub Build | 用仓库现有 1.3.0-alpha SDK 跑 `cjpm build`/`cjpm test`；若环境缺失，记录为阻塞并给出复现命令，不伪造通过 |
| `cjpm.lock` 被 alpha 工具链改写 | 提交前 `git checkout -- apps/server/cjpm.lock` |

## 假设

- issue 中提供的 GitHub 日志可信；`apps/server` 根包 executable 行为适用于 CI 的
  cjpm 1.2.0（issue 已给出日志实证）。
- 允许新增一个静态守卫脚本与对应 unittest；Gitea guards 通过
  `python3 -m unittest discover -s tests` 自动纳入。
- GitHub `Build` 是 `on: [push]`，推送 issue 分支会自动跑一次，可作为修复后的
  真实验证；不手动 dispatch、不追加 run。
