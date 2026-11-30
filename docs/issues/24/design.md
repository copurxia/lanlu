# Issue #24 方案设计：契约导出 + P0 元数据 + fixture + breaking diff

## 1. 总体结构

```text
contracts/
├── README.md                       # 契约目录规则（v1 只追加；生成方式）
├── openapi/lanlu.v1.json           # 生成物（规范化，入库）
└── fixtures/v1/
    ├── manifest.json               # fixture → method/path/kind 映射
    ├── auth/login.request.json
    ├── auth/login.response.json
    ├── search/search.response.json
    ├── archive/metadata.response.json
    └── tankoubons/list.response.json

apps/server/src/
├── contract_export.cj              # LANLU_EXPORT_CONTRACT 导出入口
├── main.cj                         # 最早期 env 分支（DB 初始化前）
├── routes/index.cj                 # register 后挂契约元数据
└── routes/api/contract_metadata.cj # 64 条 P0 RouteOption 集中表 + schema 片段

tools/xtask/contract.py             # canonicalize / check / breaking
tools/xtask/cli.py                  # `contract` 子命令
tools/xtask/affected.py             # contracts/** 的 affected 闭包

tests/test_contract_artifact.py     # 仓库策略测试（guards 自动发现）
tools/xtask/tests/test_contract.py  # contract 模块单测（guards 自动发现）
```

## 2. 契约导出器

### 2.1 为什么不是独立 `tools/contract-export` 仓颉包

仓颉一个 cjpm module 只能有一个 executable 根包，`apps/server`（`output-type =
executable`）不能被其它 module 作为 library 依赖。因此导出器作为服务端二进制的
**早退模式**实现：

```cangjie
// main.cj 顶部（.env 加载后、日志/DB 之前）
match (getVariable("LANLU_EXPORT_CONTRACT")) {
    case Some(path) => return exportContract(path)
    case None => ()
}
```

`exportContract` 只做：构造 `App(config: enableSwagger: true)` →
`Routes.register(app)` → `SwaggerGenerator(SwaggerInfo(...), app.router.getRoutes())`
→ 写文件 → 返回 0。不触碰 `DatabaseConfig.initializePool()`、迁移、KV。

注意：ignite 的 `SwaggerGenerator` 构造参数是 `ArrayList<Route>`（不是
`interfaceSpecs()` 的返回值）；`app.router.getRoutes()` 是公开 API，且与
`interfaceSpecs()` 同源（后者也是遍历同一路由表）。非 P0 路由以生成器默认
`200 OK` 出现在 artifact 中，作为路由清单的全量快照。

### 2.2 规范化（为什么必须做）

`SwaggerGenerator.generate()` 用 `HashMap<String, ArrayList<Route>>` 汇总路径，
HashMap 迭代顺序不保证跨进程稳定。导出后由 `tools/xtask/contract.py` 做：

- `json.loads` → 递归按 key 排序 → `json.dumps(sort_keys=True, indent=2,
  ensure_ascii=False)` + 末尾换行。

artifact 的字节稳定性因此不依赖 ignite 内部实现。方法内数组（parameters/responses）
保持登记顺序（语义顺序）。

### 2.3 CLI

```bash
# 生成（CI build job / 本地）
cd apps/server && LANLU_EXPORT_CONTRACT=target/openapi.raw ./target/release/bin/main
python3 -m tools.xtask contract write --raw apps/server/target/openapi.raw \
  --spec contracts/openapi/lanlu.v1.json          # 无 --check 时改写
python3 -m tools.xtask contract write ... --check  # 不一致 exit 1 + diff

# 全量校验（guards job / 本地）
python3 -m tools.xtask contract check --spec contracts/openapi/lanlu.v1.json

# 版本规则 / breaking（L3）
python3 -m tools.xtask contract breaking --base <v1.json> --head <v1.json>
```

`contract check` 内容：

1. OpenAPI 根字段：`openapi == "3.0.0"`、`info.version` 非空、paths 非空。
2. P0 覆盖：`/api/auth/`、`/api/archives/`、`/api/search`、`/api/tankoubons`、
   `/api/assets/` 下每个操作必须有 `responses`，且至少一个 2xx 响应的
   `content.*.schema` 非空；P0 操作数 ≥ 40（当前 64）。
3. 每个 P0 操作有 `summary` 与 `tags`（验收项的可执行化）。
4. fixture：manifest 中每条 fixture 的 method/path 必须存在于 spec；请求 fixture
   校验 `requestBody` schema，响应 fixture 校验 2xx schema；用内置 JSON Schema
   子集（type/properties/required/items/additionalProperties/enum/nullable）。
5. 失败信息机器可读：`pointer=/paths/.../get/responses/200/... expected=... actual=...
   fixture=...`。

## 3. P0 RouteOption 集中表

`contract_metadata.cj`：

```cangjie
public func attachContractMetadata(app: App): Int64 {
    let table = buildContractOptions()          // HashMap<String, RouteOption>
    var applied = 0i64
    for (route in app.router.getRoutes()) {
        if (let Some(opt) <- table.get("${route.method} ${route.path}")) {
            if (opt.operationId.size == 0) {
                opt.operationId = deriveOperationId(route.method, route.path)
            }
            route.option = opt
            applied += 1
        }
    }
    applied
}
```

- `Routes.register` 在 `registerApiRoutes` 后调用一次；运行期只影响 Swagger 文档。
- key 用完整路径（group 注册后 `getRoutes()` 里已是 `/api/...`）。
- schema 片段是 OpenAPI 3.0 原始 JSON 字符串（ignite 把 `schema` 原文嵌入，
  不支持 `components/$ref`），共享片段用 `let` 常量拼接。
- 响应类型分三类：
  - `apiOption`：`{code,message,data}` 包络（auth 主体、asset init/chunk/cancel）；
  - `rawOption`：裸对象（archive metadata、search 页、tankoubon、download parts、
    archive 写操作/任务入队的 `{success,operation,...}`）；
  - `binaryOption`：`{"type":"string","format":"binary"}`（download/page/cover/asset）。
- 两个易混形状单独建模：tankoubon **列表项**（tags 为 CSV 字符串、assets 为对象、
  children 为 archive id 字符串数组）与 **metadata**（tags/assets 为数组、children
  为对象数组）；archive/search 的时间戳按 controller 实际输出为字符串。

选择集中表而非在 64 个调用点内联：路由文件保持可读；元数据可整体审阅；新增 P0
路由未登记时，`contract check` 通过"默认 200 OK 无 schema"发现。代价是路径字符串
与路由注册存在重复，由 artifact diff + 覆盖检查兜底。

## 4. fixture 与双端测试

### 4.1 fixture 选择（对应 issue "关键端点"）

| fixture | 来源端点 | 服务端验证 | 桌面端验证 |
| --- | --- | --- | --- |
| `auth/login.request.json` | POST /api/auth/login | `AuthCredentialsReq` 解码字段断言 | — |
| `auth/login.response.json` | POST /api/auth/login | `UserTokenPairView` 编码后与 fixture 语义相等 | `LoginData` 解码 |
| `search/search.response.json` | GET /api/search | —（控制器手写 JSON，无 DTO） | `parseSearchPage` |
| `archive/metadata.response.json` | GET /api/archives/:id/metadata | —（同上） | `parseArchiveMeta` |
| `tankoubons/list.response.json` | GET /api/tankoubons | — | `parseTankoubonList`（桌面既有函数） |

服务端测试放在 `lanlu.contexts.user.interfaces.http` 包内，因为
`AuthCredentialsReq`/`UserTokenPairView` 是包私有（保持最小可见性，不为测试放宽）。
fixture 路径以 `LANLU_CONTRACT_FIXTURES` 环境变量覆盖，默认
`../../contracts/fixtures/v1`（cjpm test 的 CWD 是 module 根）。桌面测试同理使用
`../../contracts/fixtures/v1`。

### 4.2 语义比对

服务端编码结果与 fixture 都 `json.loads` 语义化后比较？Cangjie 侧没有 json.loads
（stdx stream 只提供流式读写）。改为比较**规范化后的字符串**：fixture 文件本身按
"键排序、2 空格缩进"格式入库，服务端测试用同一规则重排 `JsonWriter` 输出再比较。
仓库已有 `apps/desktop/src/net/dto_test.cj` 的纯字符串断言先例；本 issue 在
`tools/xtask/contract.py` 提供 `canonical_json_text()`，fixture 入库前由
`contract fixture-format` 规范化，服务端测试只需断言构造 DTO 后编码的文本与
文件（已按同规则格式化）相等。若字段顺序不同，测试会失败并暴露——这是有意的
wire 顺序锁（JsonWriter 写入顺序是确定行为）。

> 实现细节：服务端测试读取 fixture、`String.trimAscii()` 后与
> `JsonCodec.encode(view)` 比较；fixture 由 `contract fixture-format` 保证与
> JsonWriter 的字段顺序一致（login.response 的字段顺序 = UserView/TokenView 的
> toJson 顺序）。

## 5. 版本规则与 breaking

v1 规则（`contract breaking` 内置实现，覆盖 oasdiff 的 ERR 子集）：

- 删除 path / method → breaking；
- 删除 response status → breaking；
- 删除请求/响应 schema 属性、改变属性 type/format、把可选字段变 required、
  收紧 enum → breaking；
- 新增 path/method/属性/可选字段、放宽 required → 允许（v1 只追加）。

`--oasdiff <bin>` 或 `OASDIFF_BIN` 存在时委托：
`<bin> breaking --fail-on ERR --format json <base> <head>`，退出码/报告透传；
否则用内置实现。CI 默认内置（出口网络不依赖 GitHub），`vars.OASDIFF_URL`
配置后可下载到 `/tmp` 并走 oasdiff。base spec 取 `git show <base>:contracts/...`，
首次引入（base 无该文件）时跳过并注明。

## 6. CI 接线（不新增 job）

| job | 新增内容 | 触发 |
| --- | --- | --- |
| `build` | `cjpm build` 后运行导出模式，`contract write --check`；`git diff --exit-code contracts/` | build 组（lanlu 受影响） |
| `guards` | `python3 -m tools.xtask contract check`（含 breaking，base 取 plan 的 base SHA） | 始终运行（L0），契约文件在 checkout 中 |
| affected | `contracts/**` → `lanlu`, `lanlu_client_next`, `xtask` | `tools/xtask/affected.py` |
| `ci-required` | 无需改动（guards 始终必需） | — |

`guards` 是唯一 required 汇总路径，把契约校验放在 guards 可保证 L3（契约变更必跑），
同时不增加 runner 峰值。

## 7. 替代方案

| 方案 | 否决原因 |
| --- | --- |
| 独立 `tools/contract-export` cjpm executable | 无法依赖 executable module；若复制 server 源码树会漂移 |
| 测试内导出（`cjpm test` 写 artifact） | 测试 CWD/输出副作用不可控；`cjpm test` 不产出可分发二进制；仍要全量编译 |
| 在各路由文件内联 Option | diff 大、审阅分散、易漏；集中表 + artifact 覆盖检查更可审计 |
| 直接提交 ignite 原始输出 | HashMap 顺序不稳定，diff 守卫生效不了 |
| 直接下载 oasdiff 二进制进 CI | 违反仓库国内化原则（GitHub 出口不稳）；改为可选 `OASDIFF_URL` + 内置检查 |
| 手写第二份 OpenAPI 描述 | issue 明确"契约复用 ignite，不另写一套" |

## 8. 回滚

- 代码回滚：revert 单个 PR；无 schema 迁移、无运行期行为变化。
- CI 回滚：删除 build/guards 中新增 step 即可；`contracts/` 不参与构建。
- 若导出步骤在 1.2.0 CI 上失败：artifact 已按同代码生成，可用
  `contract write` 本地重生成后提交；失败不会影响现有测试 job（step 独立）。
