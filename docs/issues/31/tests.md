# Issue #31 测试用例

先写测试、后实现。测试分四层，全部不依赖真实仓颉工具链（除标注的集成层用 fake
工具），可在 `python3 -m unittest discover -s tests` 下运行。

## 1. 纯逻辑（tools/check-lint.py 导入测试）

| 用例 | 输入 | 期望 |
| --- | --- | --- |
| `package_of` 文件 | `apps/desktop/build.cj` | `apps/desktop` |
| `package_of` 子包 | `apps/desktop/src/app/model.cj` | `apps/desktop/src/app` |
| 计数聚合 | dirty 文件 + 每文件 issue 数 | 按目录包汇总，0 计数包可省略 |
| 存量持平 | cur == base（format/lint） | 无 violation，exit 0 |
| 存量改善 | cur < base | 无 violation，note 提示可收紧 |
| 存量恶化 | cur.lint = base.lint + 1 | 无 violation（仅 note；Phase 3 ratchet 未启用），exit 0 |
| 新增文件格式脏 | 新增文件在 dirty 集 | `new_file_format` violation，即使包计数没涨 |
| 新增文件 lint 脏 | 新增文件 issue > 0 | `new_file_lint` violation |
| 新增文件干净 | 新增文件不在 dirty、无 issue | 通过 |
| 新增非 `.cj` / scope 外 | 新增 `apps/desktop/README.md` | 不参与判定 |
| 删除/改名文件 | `--diff-filter=A` 不含 D/R | 不当作新增 |
| stale baseline 包 | baseline 有、当前没有 | 仅 note，不判红 |

## 2. baseline 读写

| 用例 | 期望 |
| --- | --- |
| `write_baseline` 后 `load_baseline` | toolchain / 每个包计数往返一致，键排序稳定 |
| 缺文件 | `ConfigError`（exit 2），不是静默 0 |
| 计数为负/非整数 | `ConfigError` |
| 工具版本 ≠ baseline `toolchain` | exit 2，错误信息提示重生成 |

## 3. git 新增文件判定

在临时 git 仓库中：

| 用例 | 期望 |
| --- | --- |
| base→HEAD 新增 `a.cj` | 返回 `a.cj` |
| 删除文件 | 不返回 |
| `git mv` 改名 | 不返回（`--find-renames`） |
| base 全零 / 不存在 | 返回 `None`（fail-open），调用方产生 warning |
| 非 `.cj` 新增 | 不返回 |

## 4. fake 工具端到端（subprocess）

临时仓库 + 假 `cjc`/`cjfmt`/`cjlint`（放在 PATH 前的 `bin/`）：

- 假 `cjfmt -d DIR -c CFG`：按控制文件把指定文件改写一行；
- 假 `cjlint -f DIR -r json -o OUT`：为每个 `.cj` 写固定数量 issue；
- 假 `cjc -v` 输出 `Cangjie Compiler: 1.2.0`。

用例：

1. baseline 与当前一致 → exit 0，生成 4 个报告文件，`lint-report.json` status=passed。
2. 在 baseline 不变的仓库新增一个会触发 fake 工具的文件 → `--base HEAD~1` 时
   exit 1，violations 含 `new_file_*`，`summary.md` 有失败记录。
3. 包计数比 baseline 多 1（改现有文件触发） → exit 0，notes 记录"高于 baseline"
   （存量只报告；Phase 3 ratchet 未启用）。
4. `--write-baseline` → 写入 TOML，第二次 check 通过。

> cjlint 1.2.0 的跨文件规则顺序相关（G.FUN.03 在孪生测试文件间移动）；
> 用真实工具的探针只验证新增文件判定，不把存量计数当稳定断言。

## 5. CI 静态契约（tests/test_lint_gate.py）

| 断言 | 目的 |
| --- | --- |
| `.gitea/workflows/build.yaml` 的 `client-next-test` 块包含 `tools/check-lint.py` | lint 已接线 |
| lint 步骤位于 `setup-cangjie-toolchain.sh` 之后 | 复用已有 SDK |
| `upload-artifact.sh lint-report` 且 `if: always()` | 报告必产、soft-fail |
| `Lint summary` 追加 `target/lint/summary.md` | step summary 可见 |
| GitHub quality job 的命令与脚本 scope 常量一致 | 命令对齐 |
| GitHub `version: 1.2.0` == `toolchain/versions.toml` desktop == baseline `toolchain` | 版本对齐 |
| baseline 可被 tomllib 解析、包键均在 `apps/desktop` 下 | baseline 入库有效 |

## 6. 实际命令

```bash
# 单元 + 静态契约
python3 -m unittest tests.test_lint_gate -v

# 仓内全量（CI guards 同款）
python3 -m unittest discover -s tests

# 本机真实 lint（需 1.2.0 SDK；只读检查，不写源码）
source /workspace/.cjv/toolchains/sts-1.2.0/envsetup.sh
python3 tools/check-lint.py --report-dir /tmp/lint-check

# 生成/刷新 baseline（人工提交）
python3 tools/check-lint.py --write-baseline

# 模拟新增文件违规
printf 'func x() {\n}\n' > apps/desktop/src/app/zz_probe.cj
python3 tools/check-lint.py --base HEAD --report-dir /tmp/lint-probe; echo "rc=$?"
rm apps/desktop/src/app/zz_probe.cj
```

预期：真实 lint 下 baseline 持平 → exit 0；新增探针文件有格式/ lint 违规 → exit 1；
存量 68 个格式文件、1346 个 lint issue 不导致失败。
