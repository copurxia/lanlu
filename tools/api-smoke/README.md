# API 黑盒冒烟/回归脚本

对应 `docs/api-test-report-2026-12-13.md`（测试报告）与 `docs/api-fix-plan-2026-12-13.md`（修复方案）。
依赖：
- 已启动的 lanlu 服务端（默认 `http://127.0.0.1:8091`，可用 `BASE` 覆盖）
- `/tmp/lanlu-apitest/tokens.env`：`ADMIN_TOKEN=...` / `NORMAL_TOKEN=...`

## 脚本

| 脚本 | 用途 |
|---|---|
| `lib.sh` | 通用请求/断言/结果落盘（被 `0*.sh` 引用） |
| `01_auth.sh` | 鉴权边界（69 例） |
| `02_data.sh` | 归档/搜索/标签/单行本/推荐/统计（70 例） |
| `03_admin.sh` | 设置/cron/插件/taskpool/智能分类/DB explain/上传（68 例） |
| `04_io.sh` | 上传下载/Range/压缩/限流/step-up（17 例） |
| `fix_regression.py` | **逐条断言本轮 24 项修复**（A/B 组全清单） |
| `coverage.py` | 139 端点覆盖矩阵（自动枚举 + 真实调用 + 5xx 清单） |
| `contract_check.py` | 注册路由 vs `contracts/openapi/lanlu.v1.json` 差异 |
| `perf_probe.py` | 延迟基线 + 并发冒烟 |
| `sse_probe.py` | SSE 列表/详情流探针 |
| `async_probe.py` ~ `async_probe6.py` | 异步任务 6 轮专项探针（状态机/取消/重试/SSE/fd/热重载） |
| `upload_async.py` | 上传占位任务收尾的异步验证（D1 专项） |
| `make_mirrors.py` | 为离线环境构建 git 依赖裸镜像（`cjpm test` 用） |
| `agg.py` | 汇总 `results_*.tsv` |

## 运行

```bash
cd tools/api-smoke
bash 01_auth.sh && bash 02_data.sh && bash 03_admin.sh && bash 04_io.sh
python3 fix_regression.py
python3 coverage.py     # 139 端点覆盖矩阵 + 5xx 清单
python3 contract_check.py && python3 perf_probe.py && python3 sse_probe.py
python3 async_probe.py && python3 async_probe3.py && python3 async_probe6.py
python3 upload_async.py
```

## 依赖镜像（离线跑 `cjpm test`）

```bash
python3 make_mirrors.py   # 生成 /tmp/cjpm-mirror 并写入 git insteadOf
cd ../../apps/server
export CANGJIE_STDX_PATH=/workspace/.cjv/stdx/sts-1.2.0/static/stdx
DB_STRING=postgres://lanlu:lanlu@127.0.0.1:5432/lanlu_apitest?sslmode=disable \
  cjpm test --include-tags Integration --parallel 1 --timeout-each 180s
```