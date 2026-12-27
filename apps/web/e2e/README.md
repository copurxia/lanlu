# Web 全栈 E2E 测试（Playwright）

面向 `apps/web` 的全栈 UI 自动化测试：不依赖 Docker / docker compose，直接在本机启动
临时 PostgreSQL 集群 + 真实仓颉服务端（`apps/server` 构建产物）+ 浏览器（Playwright Chromium），
通过真实 HTTP / Cookie 会话 / 文件扫描 / 阅读器页面验证关键用户路径。

## 运行方式

```bash
cd apps/web
pnpm run e2e            # 无头运行全部用例（自动启停本地服务端与临时数据库）
pnpm run e2e:headed     # 有头调试
pnpm run e2e:report     # 打开上一次的 HTML 报告
```

前置条件：

1. 本机有 PostgreSQL 服务端二进制（`initdb` / `pg_ctl` / `psql`，脚本自动探测
   `/usr/lib/postgresql/<ver>/bin`，也可用 `E2E_PG_BIN` 指定）。**不需要 Docker**。
   以 root 运行时脚本通过 `runuser` 切到 `postgres` 用户（可用 `E2E_PG_USER` 覆盖）。
2. 服务端已构建：`cd apps/server && cjpm build`，默认取
   `apps/server/target/release/bin/main`（可用 `E2E_SERVER_BIN` 覆盖）。
3. 浏览器已安装：`pnpm run e2e:install`（`playwright install --with-deps chromium`）。
   国内网络可设置 `PLAYWRIGHT_DOWNLOAD_HOST` 使用镜像。
4. 前端 `apps/web/out` 缺失或比源码旧时，`globalSetup` 会自动执行 `pnpm run build`；
   `E2E_SKIP_BUILD=1` 可禁用自动构建（CI 预构建场景）。

## 隔离与“清空”

每次运行 `pnpm run e2e` 都从零开始，无需手工清库：

- 临时 PostgreSQL 集群在 `e2e/.runtime/pg/data` 用 `initdb` 重新初始化，建独立
  `lanlu_e2e` 库并预建 `pg_trgm` / `unaccent` 扩展；
- 服务端进程工作目录为 `e2e/.runtime`，数据目录 `data/{assets,cache,logs,plugins,library}`
  全部是本次运行新建，`frontend/out` 软链到 `apps/web/out`；
- 用例结束后（`globalTeardown`）停止服务端、停止并清理临时数据库，并尽力删除整个
  `e2e/.runtime`；在 FUSE 工作区上若留下空目录属于正常现象，下次运行开始前同样会清空；
- 失败排查时设置 `E2E_KEEP_RUNTIME=1 pnpm run e2e`，保留 `e2e/.runtime/`
  （含 `state.json`、`server.out`、`data/logs/`）。

种子数据（`e2e/harness/stack.ts` + `e2e/support/fixtures.ts`，零外部二进制依赖，运行时生成 PNG/CBZ）：

| 档案 | 页数 | 用途 |
| --- | --- | --- |
| `Moonlight_Test_Comic.cbz` | 4 | 归档详情、阅读器翻页、合集成员 |
| `Star_Atlas_Test_Comic.cbz` | 3 | 收藏（在书架里按合集聚合展示）、合集成员 |
| `Hidden_Garden_Test_Comic.cbz` | 5 | 首页卡片、关键词搜索、阅读历史 |

另外通过真实 API 创建分类 `E2E Demo`、合集 `E2E Collection`，并写入收藏 / 阅读进度；
启动服务端前会把 `e2e/fixtures/plugins/*.wasm` 复制到运行时插件目录，由服务端启动扫描自动注册为可用的虚拟在线源插件。
默认管理员密码由服务端首次启动随机生成，`harness` 从 `data/logs/system.log` 读取后
写入 `e2e/.runtime/state.json`，测试与用例通过 `readState()` 共享地址和种子 ID。

## 目录

```text
apps/web/
├─ playwright.config.ts          # 项目、报告器、重试、locale=zh-CN
└─ e2e/
   ├─ fixtures/
   │  └─ plugins/                # 虚拟在线源 WASM 夹具（启动扫描自动注册）
   ├─ harness/
   │  ├─ stack.ts                # PG/服务端启停、种子数据、清理
   │  └─ api.ts                  # 带 Cookie 的种子 API 客户端
   ├─ support/
   │  ├─ fixtures.ts             # PNG/CBZ 生成器与种子档案清单
   │  ├─ paths.ts / state.ts     # 运行目录与 state.json 读写
   │  ├─ auth.ts                 # 管理员凭据访问器
   │  └─ test.ts                 # 以 state.baseURL 覆盖 baseURL 的 test 基座
   ├─ auth.setup.ts              # 通过真实登录页登录并保存 storageState
   ├─ global.setup.ts / global.teardown.ts
   └─ specs/                     # 用例：见下方“覆盖范围”
```

## 覆盖范围

| 用例文件 | 覆盖路径 |
| --- | --- |
| `routes.spec.ts` | 全部已注册路由可达、无控制台/页面错误；`/settings/server-info` 重定向；未匹配路由 404 |
| `auth.spec.ts` | 未登录重定向、错误凭据、管理员成功登录 |
| `home.spec.ts` / `home-interactions.spec.ts` | 首页种子展示、卡片进阅读器、头部可访问名与请求去重；视图菜单直接选择全部视图与持久化、高级筛选应用/重置、随便看看、中英文切换持久化、用户菜单导航与上传抽屉、主题切换 |
| `search.spec.ts` / `library.spec.ts` | 关键词搜索、空态；书架收藏与阅读历史 |
| `archive-detail.spec.ts` / `archive-interactions.spec.ts` | 归档元数据与阅读入口、标签编辑；收藏/已读状态切换、预览三视图切换与进入阅读器、加入/移出合集与新建合集、确认删除临时上传档案 |
| `tankoubon.spec.ts` / `tankoubon-interactions.spec.ts` | 合集展示；网格/列表切换、成员筛选、编辑名称简介与必填提示、单层成员编辑弹窗往返及未保存状态保留、搜索添加成员、取消/确认移除成员与 toast 反馈、批量操作区分移出合集与删除档案、收藏切换、确认删除合集 |
| `reader.spec.ts` / `reader-interactions.spec.ts` | 翻页与进度防抖、Home/End、设置面板请求去重、合集末页跳转；侧边栏三标签与跳页、四种阅读模式循环与持久化、设置开关与按钮/键盘缩放、阅读器内收藏 |
| `source.spec.ts` | 虚拟在线源插件加载与首页浏览、分页与 URL 状态、关键词搜索与清空回到首页、类型/标签/排序/精选筛选、刷新绕过缓存、插件切换重置条件、非法插件深链回退、加载失败错误态与重试恢复、多选/全选/取消选择与批量加入分类、单条加入分类、无可用插件空态 |
| `settings.spec.ts` / `admin.spec.ts` | 分类 CRUD；设置导航全子页、插件安装弹窗与检查更新、在线源入口、用户创建/重置密码校验/角色切换/删除、系统设置保存、智能分类创建/排序/启停/编辑/删除、标签导出/搜索/编辑/删除、定时任务创建/校验/启停/触发/编辑/删除、任务记录标签页/翻页/刷新、账户安全会话与 API Token 创建/撤销 |
| `upload.spec.ts` | 不支持格式提示、CBZ 上传入库、重复上传强制覆盖、在线下载标签页校验 |
| `responsive.spec.ts` | 移动端主要页面无横向溢出 |
| `zz-logout.spec.ts` | 退出登录与受保护页面重定向；**因登出会撤销共享会话，固定放在最后执行** |

### 未覆盖（需要外部依赖或破坏性环境）

- Passkey 注册/登录（WebAuthn 需要真实认证器或虚拟认证器）；
- TOTP 真实启用/关闭与恢复码（需要认证器算法与 step-up 交互闭环）；
- 真实修改用户名/密码与撤销其他设备会话（会破坏共享测试凭据）；
- 插件商店远程下载/安装、在线源真实远端插件及下载/阅读器页面资源（依赖外部插件源/网络；在线源页面浏览交互已用本地虚拟插件夹具覆盖）；
- 音频/视频/HTML 页面阅读、SSL 与系统重启类设置（种子仅生成 CBZ 图片档案）；
- 组合式手势矩阵（双指缩放、长按、边缘滑动）与全量视觉回归。

## 用例约定

- 选择器优先使用 role / label / 可访问名 / alt 文本，其次语义化文本；不新增业务
  `data-testid`（当前阅读器已有可访问名和 `页面 N` alt）。
- 所有用例使用真实后端与临时数据；不 mock 网络、优先使用 Playwright 自动等待与
  `expect.poll`（防抖/请求去重断言可保留短暂的静默观察窗口）。
- 测试默认 `locale: zh-CN`（应用按浏览器语言选择文案），断言使用中文界面文案。
- `workers` 默认 1（共享同一服务端状态），可用 `E2E_WORKERS` 调整；新用例应避免
  依赖其它用例的写入顺序（只读种子数据或各自修改互不干扰的实体）。
- 失败隔离必须按根目录 `AGENTS.md`：owner + 到期日 `YYYY-MM-DD` + 关联 issue，
  不允许仅用 `skip` 掩盖；24 小时内自动重试最多一次（当前 `CI=1` 时 `retries: 1`）。

## 产物

- JUnit：`test-results/playwright.xml`（接入现有 `target/test-results` 报告消费流程时使用）
- HTML：`playwright-report/index.html`
- 失败时保留 trace / screenshot / video 到 `test-results/playwright/`

## 环境变量

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `E2E_PG_BIN` | 自动探测 `/usr/lib/postgresql/*/bin` | PostgreSQL 服务端二进制目录 |
| `E2E_PG_USER` | `postgres`（root 运行时） | root 下执行 initdb/pg_ctl 的非 root 用户 |
| `E2E_SERVER_BIN` | `apps/server/target/release/bin/main` | 服务端二进制路径 |
| `E2E_PORT` | 自动分配空闲端口 | 服务端 HTTP 端口（写入 `state.json`） |
| `E2E_RUNTIME_DIR` | `e2e/.runtime` | 临时运行目录（每次启动前清空） |
| `E2E_KEEP_RUNTIME` | 未设置 | 设为 `1` 时用例结束后保留运行目录 |
| `E2E_SKIP_BUILD` | 未设置 | 设为 `1` 时跳过前端自动构建（要求 `out/` 已存在） |
| `E2E_WORKERS` | `1` | Playwright worker 数 |
| `CI` | 未设置 | 存在时开启 1 次重试与 `forbidOnly` |

## CI 接入建议（workflow 属受保护路径，需 owner 审批后合入）

按 `docs/testing-roadmap.md` L4：先做 nightly / 手动触发的 non-blocking job，
稳定后（观察一周）再决定是否进 PR 门禁。Runner 需要：PostgreSQL 服务端包
（如 `postgresql-16`）、Cangjie 工具链构建出的服务端二进制（复用 `build.yml` 的构建
产物或 job）、Node 24 + pnpm 10.33、Chromium（`pnpm exec playwright install --with-deps chromium`）。
Gitea 单 runner 上建议 `E2E_WORKERS=1` 并限制 job 超时；失败时上传
`apps/web/test-results/playwright.xml`、`apps/web/playwright-report/` 与
`test-results/playwright/` 目录。
