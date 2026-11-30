# Issue #24 测试记录

## 1. 测试策略

| 层 | 测试 | 运行命令 | 依赖 |
| --- | --- | --- | --- |
| Python 单元 | `tools/xtask/tests/test_contract.py`（25 例：规范化/P0/schema/fixture/breaking/affected） | `python3 -m unittest tools.xtask.tests.test_contract` | stdlib |
| 仓库策略 | `tests/test_contract_artifact.py`（11 例：artifact 规范化、64 条 P0、fixture、CI 接线） | `python3 -m unittest tests.test_contract_artifact` | stdlib + artifact |
| 契约 CLI | `python3 -m tools.xtask contract check` | 同上 | artifact |
| 服务端 Cangjie | `contract_fixture_test.cj`（2 例：login 请求解码 + 响应序列化逐字节） | `cd apps/server && cjpm test` | 仓颉 1.2.0（CI）/ 1.3.0-alpha（本机） |
| 桌面 Cangjie | `contract_fixture_test.cj`（4 例：login/search/archive/tankoubon fixture 解码） | `cd apps/desktop && cjpm test` | 桌面原生依赖（CI client-next job） |
| 导出链 | `LANLU_EXPORT_CONTRACT` 早退导出 + 二次导出 diff | 见 §3 | 服务端二进制 |

先写失败测试（TDD）：

- 首次运行 `tests/test_contract_artifact.py`（artifact/CI 尚未落地）：
  `Ran 4 tests — FAILED (failures=4, errors=1)`；
  `ContractArtifactTests` setUpClass 报 `缺少契约生成物 .../lanlu.v1.json`，
  `ContractCiWiringTests` 4 例依次缺 `contracts/` 闭包、导出 step、guards check、OASDIFF_URL。
- 该失败在 artifact 生成 + CI 接线后转绿（见 §2）。

## 2. 实际执行结果

### 2.1 契约单元与仓库策略（本机，2026-11-30）

```text
$ python3 -m unittest tools.xtask.tests.test_contract
Ran 25 tests in 0.9s
OK

$ python3 -m unittest tests.test_contract_artifact
Ran 11 tests in 0.03s
OK

$ python3 -m unittest discover -s tools/xtask/tests -t .
Ran 99 tests in 3.1s
OK

$ python3 -m unittest discover -s tests
Ran 112 tests in 33.9s
OK
```

### 2.2 契约检查与导出（本机）

```text
$ python3 -m tools.xtask contract write --raw apps/server/target/openapi.raw \
    --spec contracts/openapi/lanlu.v1.json
contract write: written (.../contracts/openapi/lanlu.v1.json)

$ python3 -m tools.xtask contract check
contract check: ok (P0=64, fixtures=5, breaking=skipped)

# 二次导出（不同 raw 文件）验证规范化后零 diff
$ LANLU_EXPORT_CONTRACT=target/openapi2.raw ./target/release/bin/main
contract exported: .../target/openapi2.raw (137 routes)
$ python3 -m tools.xtask contract write --raw apps/server/target/openapi2.raw \
    --spec contracts/openapi/lanlu.v1.json --check
contract write: ok (.../lanlu.v1.json)
```

artifact 概况：116 个 path、137 个 operation（P0 64 条全部有 summary/tags/response
schema；非 P0 以默认 `200 OK` 作为清单快照）。

### 2.3 服务端 Cangjie 测试

```text
$ cd apps/server && cjpm test -j 1 --parallel 1 --no-color --timeout-each 120s
Summary: TOTAL: 15
    PASSED: 15, SKIPPED: 0, ERROR: 0
    FAILED: 0
cjpm test success
EXIT=0
```

覆盖包含 `lanlu.contexts.user.interfaces.http`（login 请求解码 + login 响应逐字节
序列化，7.2ms），即 `contract_fixture_test.cj` 两例通过。

说明：本机 cjpm 默认并行度在 `cjpm test` 依赖扫描阶段出现管道死锁（cjc 阻塞在
anon_pipe_write、cjpm futex 等待），改用 `-j 1 --parallel 1` 后稳定完成；CI 使用
1.2.0 工具链未出现该问题（server-test job 既有命令不变）。

### 2.4 桌面 Cangjie 测试

本机缺少桌面原生依赖（SDL3/libvlc/libass 等，CI client-next job 才安装），
只做了 `cjfmt -f` 语法校验（4 个新增/修改 `.cj` 文件均 `Formatting complete`）。
实际执行由 CI `client-next-test` 承担：`contracts/**` 已加入 affected 闭包，
契约变更会把 `desktop=true` 传入该 job。

## 3. 复现命令

```bash
# 环境（本机使用缓存的 1.3.0-alpha SDK；CI 用 vars.CANGJIE_URL 的 1.2.0）
source /workspace/lanlu/.research-local/.compiler-dl/cangjie-1115/envsetup.sh
export CANGJIE_STDX_PATH=/workspace/lanlu/.research-local/.compiler-dl/stdx-nightly/linux_x86_64_cjnative/static/stdx

# 服务端
cd apps/server
LANLU_EXPORT_CONTRACT="$PWD/target/openapi.raw" ./target/release/bin/main
cd ../..
python3 -m tools.xtask contract write --raw apps/server/target/openapi.raw \
  --spec contracts/openapi/lanlu.v1.json --check
python3 -m tools.xtask contract check

# Python
python3 -m unittest tools.xtask.tests.test_contract
python3 -m unittest tests.test_contract_artifact
```

## 4. 已知限制

- 本机 SDK 为 1.3.0-alpha（仓库 pin 1.2.0），仅用于编译/运行验证；CI 用 1.2.0。
- 桌面 fixture 测试未在本机编译运行（缺原生依赖），已做语法校验并在 CI 接线。
- `oasdiff` 二进制未在默认 CI 下载（国内出口约束）；内置 v1 append-only 检查为默认，
  `OASDIFF_URL` 配置后启用 oasdiff。
