# contracts/ — API 契约（v1）

本目录是服务端 HTTP 契约的机器可读事实源，由 ignite 路由元数据生成，**不手写 OpenAPI**。

```text
contracts/
├── openapi/lanlu.v1.json   # 生成物：Routes.register → SwaggerGenerator，键排序后入库
└── fixtures/v1/            # 关键端点 golden fixture（服务端与桌面端共用）
    ├── manifest.json       # fixture → method/path/kind 映射（校验器读取）
    ├── auth/login.request.json
    ├── auth/login.response.json
    ├── search/search.response.json
    ├── archive/metadata.response.json
    └── tankoubons/list.response.json
```

## 生成与校验

```bash
# 1. 服务端导出（不依赖数据库；main() 在 DB 初始化前早退）
cd apps/server
LANLU_EXPORT_CONTRACT="$PWD/target/openapi.raw" ./target/release/bin/main

# 2. 规范化并写入/比对（ignite 用 HashMap 汇总路径，顺序不稳定，必须规范化）
cd ../..
python3 -m tools.xtask contract write \
  --raw apps/server/target/openapi.raw \
  --spec contracts/openapi/lanlu.v1.json          # 写入
python3 -m tools.xtask contract write ... --check  # CI 只比对，过期 exit 1

# 3. P0 覆盖 / fixture schema / breaking（guards job 自动执行）
python3 -m tools.xtask contract check
python3 -m tools.xtask contract check --base origin/nightly   # v1 breaking
```

## 版本规则

- 文件名为 `lanlu.v1.json`，`info.version = 1.0.0`，OpenAPI **3.1.0**。
- **v1 只允许追加**：新增 path/method/字段/可选字段可以；删除字段/路由/响应、
  改类型、把可选字段变 required、收紧 enum 都是 breaking，必须升 v2 并双版本并存。
- breaking 检查默认用内置 append-only 规则（`tools/xtask/contract.py`）；配置
  `OASDIFF_BIN` 或 `vars.OASDIFF_URL` 后可委托 oasdiff。CI 不无条件从 GitHub 拉二进制
  （国内 runner 出口不可靠）。
- OpenAPI **3.1 已落地（issue #43，方案 B）**：ignite 生成器仍输出 3.0.0，
  `contract write` 在 canonical 流水线中统一升级（`upgrade_spec_31`）：
  `nullable: true` + `type` → `type: [X, "null"]`；裸 `{"nullable": true}`
  （SCHEMA_NULL，data=null 语义）→ `{"type": "null"}`；`nullable: false` 删除。
  breaking 比较两侧均先归一到 3.1 形态，跨版本基线不误报。

## fixture 约定

- fixture 是 wire 行为锁；`login.response.json` 必须保持 **JsonWriter 紧凑格式**
  （单行、无空格），因为服务端 Cangjie 测试逐字节比对 `JsonCodec.encode` 输出。
- 其他 fixture 可格式化；桌面端解析器与 Python schema 校验均与空白无关。
- 新增 fixture：在 `fixtures/v1/manifest.json` 登记 method/path/kind，再跑
  `python3 -m tools.xtask contract check`。

## P0 范围

auth / archive / search / tankoubon / asset 共 64 条操作（issue #24）。非 P0 路由以
ignite 默认 `200 OK` 出现在 artifact 中，作为路由清单快照；补 schema 时在
`apps/server/src/routes/api/contract_metadata.cj` 的集中表登记即可。
