# Issue #31 方案设计

## 总体

新增一个纯 stdlib 的门禁脚本 `tools/check-lint.py`，把"跑工具 → 出报告 → 对
baseline → 判定新增文件"收敛到同一入口；Gitea 侧复用已有 1.2.0 SDK 的
`client-next-test` job 执行，报告经 Packages API 上传。

```text
client-next-test (plan.desktop == true)
  └─ Install Cangjie SDK (domestic, 1.2.0)
  └─ python3 tools/check-lint.py --base <PR base | push before> --report-dir target/lint
        ├─ cjfmt: staging 副本 + -c apps/desktop/cangjie-format.toml → 逐文件 diff
        ├─ cjlint: -f apps/desktop/src -r json → 合并 issue 列表
        ├─ tools/lint-baseline.toml: 按包计数比较（存量仅报告）
        └─ git diff --diff-filter=A <base>...HEAD: 新增文件必须干净
  └─ Upload lint-report (target/lint/, if: always(), soft-fail)
```

## 为什么放在 `client-next-test` 而不是 `guards`

- issue 依赖项明确允许"装 SDK 或挪到已有 SDK 的 job"。
- `guards` 是 always 运行、10 分钟预算的 L0 静态门禁；国内 SDK 下载本身就可能
  超过该预算，把 guards 拖红会让所有 PR（含 docs-only）被基础设施阻塞。
- `client-next-test` 已有 1.2.0 SDK 与 desktop 依赖，只在 `plan.desktop` 时运行；
  而新增/修改 `apps/desktop/**/*.cj` 必然选中 `lanlu_client_next`，lint 不会漏跑。
- 失败时该 job 已由 `PLAN_JOB_MAP` 映射为 `ci-required` 的 required job，新增文件
  违规会自然让单一 required 检查变红，不需要改 gate 聚合逻辑。

## 文件清单

| 文件 | 变更 |
| --- | --- |
| `tools/check-lint.py`（新） | cjfmt/cjlint 报告、baseline 读写/比较、新增文件判定、`--write-baseline` |
| `tools/lint-baseline.toml`（新） | 按目录包的 `format` / `lint` 存量计数，`toolchain = "1.2.0"` |
| `.gitea/workflows/build.yaml` | `client-next-test` 新增 lint 步骤 + artifact 上传 + step summary |
| `tests/test_lint_gate.py`（新） | 计数/门禁/baseline 往返/新增文件/git 集成/fake 工具/ workflow 静态契约/版本对齐 |
| `docs/testing-roadmap.md` | §9.3 记录 Phase 1/2 落地状态与后续 Phase 3 |
| `docs/issues/31/*` | 需求 / 设计 / 测试 / 审查记录 |

## 报告契约

`target/lint/` 下固定产物：

| 文件 | 内容 |
| --- | --- |
| `lint-report.json` | 工具版本、scope、base、包计数 vs baseline、新增文件、violations、warnings、exit_code |
| `cjfmt.diff` | 所有 dirty 文件的 unified diff（`a/`/`b/` 仓库相对路径） |
| `cjlint.json` | cjlint 合并后的原始 issue 数组 |
| `summary.md` | 人读摘要（workflow 直接 append 到 `$GITHUB_STEP_SUMMARY`） |

## baseline 契约

```toml
# 由 python3 tools/check-lint.py --write-baseline 生成
toolchain = "1.2.0"

[packages."apps/desktop"]
format = 1
lint = 0

[packages."apps/desktop/src/app"]
format = 12
lint = 477
```

- 包 = 文件所在目录（仓颉一个目录即一个包）；`apps/desktop/build.cj` 归 `apps/desktop`。
- `format` = cjfmt 会改写的文件数；`lint` = cjlint issue 数（含 SUGGESTIONS）。
- 缺失的包按 0 处理；baseline 中多出的包只提示 stale，不判红（目录删除/改名）。
- 版本不匹配（cjfmt/cjlint 实际版本 ≠ baseline `toolchain`）→ exit 2：禁止跨版本
  比较计数，必须重生成 baseline。

## 判定规则

设 `cur(pkg)` 为本次计数、`base(pkg)` 为 baseline：

1. 存量计数只报告：`cur` 与 `base` 的差异写入 `notes` / summary，**不判红**
   （Phase 3 的按包 ratchet 暂缓，理由见下）。
2. base 可解析时，`git diff --diff-filter=A --find-renames base...HEAD` 的每个新增
   `.cj`（且在 lint scope 内）：
   - 在 cjfmt dirty 集合 → `new_file_format` violation；
   - cjlint issue 数 > 0 → `new_file_lint` violation。
3. 其余情况通过；存量计数 ≤ baseline 或略高都不判红。
4. base 不可用/全零/不可解析 → warning + 跳过规则 2（fail-open），规则 1 仍执行。
5. cjfmt/cjlint 缺失、版本不符、报告缺失 → exit 2（config error），不伪造通过。

退出码：0 通过；1 新增文件违规；2 配置/工具错误。

**为什么暂不启用存量 ratchet**：实测 cjlint 1.2.0 对同一份源码在不同文件系统/
文件集下输出不稳定——同一条 `G.FUN.03`（`testTempDir` 重载）会在 `net/` 与 `img/`
的孪生测试文件之间移动；`G_NAM.01/.02` 与 `G_EXP.03` 也会随绝对路径/文件集变化
（本机主 worktree 与 `git archive` 干净树的对比：1346 vs 1344/1345，差异均属此类）。
Phase 2 的验收只要求新增文件干净，正好不受影响；等 cjlint 输出可复现（或改用
规则白名单/指纹归一化）后再上 Phase 3 ratchet。

## CI 接线

```yaml
      - name: Lint report and baseline gate (issue #31)
        env:
          PR_BASE: ${{ github.event.pull_request.base.sha }}
          PUSH_BEFORE: ${{ github.event.before }}
          EVENT_NAME: ${{ github.event_name }}
        run: |
          set -euo pipefail
          base="${PUSH_BEFORE:-}"
          if [ "${EVENT_NAME:-}" = "pull_request" ]; then base="${PR_BASE:-}"; fi
          python3 tools/check-lint.py --base "$base" --report-dir target/lint

      - name: Upload lint reports
        if: always()
        ... bash scripts/upload-artifact.sh lint-report --soft-fail --allow-empty target/lint/

      - name: Lint summary
        if: always()
        ... cat target/lint/summary.md >> "$GITHUB_STEP_SUMMARY"
```

步骤顺序：SDK 安装 → lint → Rust/native → build/test。lint 失败即停，
`Mark tests passed` 不执行，`ci-summary.sh` 会把 job 标为 failed。

## 工具发现与版本对齐

- `cjfmt`/`cjlint` 优先 `shutil.which`；找不到时从 `cjc`（PATH 上）反推
  `$SDK/{bin,tools/bin}` 查找。
- 子进程环境补齐 `$SDK/runtime/lib/linux_x86_64_cjnative:$SDK/tools/lib` 到
  `LD_LIBRARY_PATH`（本地 1.2.0 SDK 的 `cjlint` 没有 RUNPATH，实测必需）。
- 期望版本取 baseline `toolchain`；静态测试同时锁定
  `.github/workflows/client-next.yml` 的 `version: 1.2.0`、
  `toolchain/versions.toml` 的 `[cangjie].desktop`、baseline 三者一致。

## 替代方案

| 方案 | 结论 |
| --- | --- |
| guards 内装 SDK | 10 分钟预算 + 国内下载不可控；拖红全部 PR，否决 |
| 新建独立 `lint` job | 每次运行多一次 SDK 下载/排队；client-next-test 已覆盖触发条件，否决 |
| 客户端脚本直接包装 GitHub 的两个 step | 无法共享 baseline/新增文件逻辑；报告不可机读，否决 |
| 全仓 lint（server/packages） | 945 个 `.cj`、约 10 分钟级，超出 Phase 2 范围；留作后续扩展点 |
| Phase 3 按包计数 ratchet（本 issue 内启用） | cjlint 1.2.0 跨文件输出顺序相关（实测），会误红；暂缓并记录为后续项 |

## 回滚

- 删除 `client-next-test` 的三个 lint 步骤即可恢复原状；`tools/check-lint.py` 与
  baseline 可保留不影响 CI。
- baseline 文件删除后脚本 exit 2（显式失败），不会静默放行。
