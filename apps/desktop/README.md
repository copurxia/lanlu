# lanlu-client-next

兰鹿桌面客户端 - 基于仓颉语言与 CangjieGUI 的 lanlu 漫画归档服务器桌面客户端

## 简介

lanlu-client-next 是 lanlu 服务器的原生桌面客户端，使用仓颉语言编写，UI 基于
[CangjieGUI](https://gitcode.com/copur/CangjieGUI)（cui；源码随主仓提供于 `packages/cangjie-gui`）。
覆盖 v1 范围：登录、书库浏览
（搜索/排序/分类/过滤/分页）、档案详情、内置图片阅读器、设置页（概览 dashboard/账户安全/外观/缓存 + 管理板块：分类/标签/智能分类/用户/系统设置/任务/定时任务/插件/统计信息）。

## 功能特性

- **登录与会话恢复** - 地址/账号/密码登录，token 持久化，启动自动恢复会话
- **书库浏览** - 封面网格、搜索、排序、分类、仅收藏/仅未读/仅无标签过滤、分页
- **档案详情** - 元数据展示、收藏/已读切换
- **内置阅读器** - 翻页导航、阅读进度回传、前后页预取
- **图片管线** - 磁盘缓存（按服务器分目录、2GB LRU 清理）、4 线程并发上限、纹理缓存
- **多语言** - 支持跟随系统、简体中文和 English，切换后即时生效；搜索、标签建议和元数据请求同步携带语言参数
- **设置页** - 左分类导航（个人区/客户端/服务器/其他）；概览含账号卡、服务器信息与阅读统计 dashboard；账户安全（凭据/TOTP 状态/Passkey/登录设备/API Token）；外观明暗主题即切即生效；缓存查看与清理；管理板块（分类/标签/智能分类/用户/系统设置/任务记录/定时任务/插件/统计信息），非管理员自动隐藏；诊断为占位板块

## 环境要求

| 依赖 | 说明 |
|------|------|
| 仓颉工具链 (cjc) | 1.1+（本机验证 1.1.3，含 cjpm） |
| libvips | 图片解码/模糊（**运行时**由 lcodec `dlopen` 装载，不再链接；桌面需系统 libvips，OHOS 由 HAP 内同符号 shim 提供） |
| libVLC 3+ | 应用内视频解码（`libvlc_ffi` 本地包依赖，Linux 包通常为 `libvlc-dev` + `vlc-plugin-base`） |
| FFmpeg 开发库 | 内嵌字幕探测与抽取（`libavformat-dev libavcodec-dev libavutil-dev`；不调用 ffmpeg/ffprobe 命令） |
| libass | ASS/SSA/SRT/WebVTT/mov_text 多轨字幕排版与透明 RGBA 渲染（Linux `libass-dev`，Windows MSYS2 UCRT64 `mingw-w64-ucrt-x86_64-libass`） |
| SDL3 动态库 | 由宿主机提供（仓库不再内置 `sdl/.sdl3/`），运行时需把其目录加入 `LD_LIBRARY_PATH` |
| libRocksDB | 设置与离线缓存存储（`rocksdb_ffi` 本地包依赖；Linux 包为 `librocksdb-dev`，Windows 为 MSYS2 UCRT64 `mingw-w64-ucrt-x86_64-rocksdb`） |
| stdx | 以二进制依赖引入（`CANGJIE_STDX_PATH`，与根项目同款配置） |

## 构建

```bash
cd apps/desktop
LD_LIBRARY_PATH=/path/to/sdl3:$LD_LIBRARY_PATH cjpm build
```

## 运行

```bash
cd apps/desktop
LD_LIBRARY_PATH=/path/to/sdl3:$LD_LIBRARY_PATH \
    ./target/release/bin/main
```

> 注意：`LD_LIBRARY_PATH` 需要同时包含 SDL3 动态库目录与仓颉运行时库目录
> （cjv 安装的工具链通常已在环境变量中带上运行时路径，因此上面采用 prepend 写法）。

### Wayland 会话

原生 Wayland 的启动崩溃（libglycin 初始化竞态，约 1/3~1/2 概率在
`SDL_CreateWindowAndRenderer` 阶段 SIGSEGV）根因是 libdecor 的 **GTK 插件**
在窗口创建时初始化 GTK3。平台启动准备（Wayland 下把 `LIBDECOR_PLUGIN_DIR` 指向
无 GTK 依赖的 **libdecor-cairo 插件**）由 `lwindow` 适配层负责，GTK 插件不再加载，
原生 Wayland 实测 20/20 启动 0 崩溃
（详见 `.superpowers/sdd/task-e2-report.md`）。渲染驱动优先级为
**D3D/Metal > vulkan > opengl > software**：Windows/macOS 交给 SDL 自动选择
（D3D11/12、Metal 本来就在内置顺序最前）；Linux 桌面会话（wayland/x11）默认
**vulkan**（SDL3 内置顺序是 opengl 在 vulkan 之前，故需显式指定；创建失败 SDL
自动回退 opengl → software），图片纹理走 GPU 上传；如在你的环境 GPU 路径
异常可设 `LANLU_SOFTWARE_RENDER=1` 回退 software 渲染。
你可通过环境变量覆盖任一环节：

```bash
# 使用系统 libdecor GTK 插件（原生装饰，若你的环境无 glycin 竞态）
LIBDECOR_PLUGIN_DIR=/usr/lib/x86_64-linux-gnu/libdecor/plugins-1 ./target/release/bin/main
# 强制 X11/XWayland 后端
SDL_VIDEODRIVER=x11 ./target/release/bin/main
# 回退 CPU 渲染（GPU 路径异常时）
LANLU_SOFTWARE_RENDER=1 ./target/release/bin/main
```

另注：仓库不再内置 SDL3 运行库。若环境里没有可用的 libdecor-cairo 插件，
可退回 X11/XWayland（`SDL_VIDEODRIVER=x11`）或使用系统 libdecor 配置。

## 测试

```bash
cd apps/desktop
LD_LIBRARY_PATH=/path/to/sdl3:$LD_LIBRARY_PATH cjpm test
```

### UI 自动化测试（cui_kittest）

`src/testing/` 提供无窗口 UI 测试支撑，测试与生产共用 CUI 的 `UiSession` 帧驱动与壳侧事件路由：

- `app_harness.cj`：`AppHarness`。`AppHarness.offline(fixture: "...")` 离线构造页面与内存设置；
  `AppHarness.withServer(handler, fixture: "...")` 接本地 `FakeServer`（`fake_server.cj`）驱动登录/
  网络流程；`pumpUntil(predicate)` 泵后台 worker 并逐帧推进到条件成立或超时。
- `fixtures.cj`：与 `--seed-*` 快照入口共用的离线 fixture 数据（library/search/shelf/detail/
  tank/reader/settings/login 等）。
- `app_ui_test.cj`：97 条页面级 UI 自动化用例（桌面端全量 `cjpm test` 合计 380 条），覆盖登录成功/失败/TOTP 与 TOTP 失败返回/恢复码重提、
  服务器弹窗空地址校验/新增探测/编辑取消/删除确认、书库搜索/卡片跳转/导航筛选/排序下拉/分页/行操作（洗牌、更多）/
  图片失败重试/侧栏分类与分组下拉、搜索自动补全防抖与键盘/点击/Esc 往返、书架标签页快捷筛选/搜索/历史续读与返回/
  刷新排序与失败重试、详情收藏/已读切换/编辑/删除/加入合集（新建合集、取消）/页面预览与预览重试/所属合集与相关推荐/
  溢出菜单（紧凑布局与键盘）/窄屏更多菜单排序与操作、合集详情收藏/编辑/删除/筛选/成员打开、合集成员多选/批量栏与
  批量编辑/移除确认/批量收藏·已读·编辑·移除·删除、加入合集档案对话框搜索选择确认与重置、阅读器点击/键盘翻页/
  模式切换/自动隐藏/设置与侧栏抽屉/页缩略图跳转、阅读器 dock 书页控制与双击缩放、音频 dock 播放进度/音量弹窗/切换 tab、
  视频字幕弹窗选择与关闭、HTML 正文字号与边距/页面键与滚动条跳转、双页跨页导航、RTL 方向键反转、阅读设置全部开关与
  侧栏标签返回、设置主题与外观同步/标题栏主题切换联动/语言切换/缓存清理 Toast/退出登录确认/管理员各板块（用户/系统/
  分类/标签/智能筛选/任务流/定时任务/插件/统计）操作与关于页/认证与安全操作/非管理员隐藏服务器板块与切换服务器、
  高级筛选草稿隔离/应用/重置/日期范围与弹窗内下拉、上传抽屉（上传/下载页、URL 校验、任务入队、分类键盘选择、
  标签切换与关闭、拖放校验/错误重试/冲突强制覆盖/清空）、标题栏主题切换/返回/用户菜单设置与退出确认、
  元数据编辑器（页级标题/简介/发布日期/排序/隐藏保存、根级编辑保存、元数据插件任务创建、空标题校验与取消、
  合集元数据保存）、设置字体下拉切换与恢复系统默认、上传下载任务清理（清除已完成/移除/活动任务拒绝清空/清空全部）、
  阅读器点按翻页热点/自动播放间隔滑条与定时翻页/条漫忽略按键并由滚轮推进、高级筛选排序方向与批量/定时任务取消、
  登录连接失败与服务器切换、标题栏搜索键盘与用户菜单键盘切换服务器、设置剩余取消/校验/占位反馈、元数据资产悬停占位与
  面包屑返回、元数据插件选择/第二合集侧栏/保存失败重试、阅读器收藏/结束页/媒体信息与 dock 键盘 seek、阅读模式分段/
  音频 stage 传输与音量、HTML 拖动重试与条漫缩放滚动条拖动、明暗主题涟漪待处理/重叠拒绝/坐标记录与完成收敛、
  页面交叉淡化提交与 Toast 计时过期，以及 4 个静态页语义快照与可访问名检查。默认固定英文 locale
  与离线数据，不访问真实网络、不需要显示设备。

语义快照位于 `tests/snapshots/semantics/`（`login_empty.txt`、`library_browse.txt`、`detail.txt`、
`settings_overview.txt`）。常规 `cjpm test` 会逐字比对快照；有意变更界面语义时运行
`KITTEST_UPDATE_SNAPSHOTS=1 cjpm test` 更新并提交差异。第一版不做像素截图对比（见
`docs/client-next-ui-automation-plan.md` 与 `packages/cangjie-kittest/README.md`）。

## 多语言开发

语言偏好保存在设置库（RocksDB 单键 JSON 快照）的 `appearance.language`，可取 `system`、`zh` 或 `en`。界面词条集中在
`src/i18n/localizer.cj`；新增词条时必须同时补齐中英文目录，`localizer_test.cj` 会校验目录键集合一致。
界面通过 `AppModel.t` 取词条并使用命名参数插值，避免按语序拼接句子。

## GitHub CI

GitHub Actions 工作流位于 `.github/workflows/client-next.yml`，在 `apps/desktop` 或其仓库内依赖
（含 `packages/cangjie-gui`、`packages/cangjie-kittest`）变更时运行，也支持手动触发。CI 固定使用
仓颉 STS 1.1.3：Linux 执行生产构建、`cui_kittest` 自测、桌面全量测试（含 UI 自动化与语义快照比对）和
`SDL_VIDEODRIVER=dummy` 无头快照冒烟测试；Windows 执行生产构建、`rocksdb_ffi` FFI 测试并检查
`main.exe`，不运行桌面 UI 自动化测试（D-07 不承诺 Windows GUI 自动化）。

运行前需在 GitHub 仓库的 **Settings → Secrets and variables → Actions → Variables** 中配置
`STDX_URL` 和 `STDX_WINDOWS_URL`，分别指向 Linux 与 Windows x86_64 cjnative static stdx 压缩包。
CangjieGUI 源码已随主仓提供于 `packages/cangjie-gui`，CI 不再单独克隆；原生库依赖（vips、vlc、
rocksdb 等）由 apt（Linux）/ MSYS2（Windows）安装。这些步骤均不依赖开发机目录或其中的预编译文件。

`cjlint` 报告和 `cjfmt` 差异会作为 artifact 保留 14 天。当前格式检查为建议项；完成现有代码格式化
基线清理后，可移除工作流中该步骤的 `continue-on-error`，将其升级为合并门槛。

## 界面快照（无头环境冒烟）

内置 `--snapshot` 参数（CangjieGUI DesktopApp 提供）：渲染若干帧后写出 BMP 并退出，
配合 `SDL_VIDEODRIVER=dummy` 可在无显示环境验证界面：

```bash
cd apps/desktop
SDL_VIDEODRIVER=dummy \
    LD_LIBRARY_PATH=/path/to/sdl3:$LD_LIBRARY_PATH \
    ./target/release/bin/main --snapshot /tmp/client-next.bmp
```

这是 BMP 渲染冒烟链路（依赖 lgpu 渲染后端，CI 中为 advisory）；与上文 `cui_kittest` 的
**语义快照**（纯文本节点树、headless renderer、确定性比对）是两条独立链路。

## 配置与数据

| 内容 | 位置 |
|------|------|
| 客户端设置（RocksDB 单键 JSON 快照，服务器、会话、主题、阅读选项；含独立 schema version） | `~/.config/lanlu-client-next/kv/` |
| 图片磁盘缓存（按服务器地址哈希分目录） | `~/.cache/lanlu-client-next/` |
| 内嵌字幕缓存（版本化、校验、原子写，按服务器隔离） | `~/.cache/lanlu-client-next/<server-hash>/subtitles/` |
| 离线响应/阅读进度/对象缓存（RocksDB，按服务器哈希与账号 scope 隔离；离线阅读回退 + 进度补报） | `~/.cache/lanlu-client-next/offline-kv/` |

### 数据目录、账户隔离与迁移

- **两个生命周期不同的 RocksDB 实例**：设置 DB（`~/.config/lanlu-client-next/kv/`）不随“清理缓存”删除；
  缓存 DB（`~/.cache/lanlu-client-next/offline-kv/`）可整体清理。设置 DB 绝不因缓存重建或误操作被覆盖。
- **账户隔离**：缓存 key 全部包含不可逆 account scope（`offlineAccountScope(profileId, username, token)`），
  同服务器切换账号不会读取上一账号的响应、页表或进度缓存；登出/换账号不跨 scope 回退。
- **schema 版本与迁移**：设置 DB 与缓存 DB 各自维护 `db-schema` 版本（meta CF）；迁移按步骤执行并写
  `migrate:{step}` marker，任一步骤崩溃后重跑直接跳过已完成步骤（幂等）。旧 `resp:`/`progress:` 前缀
  缓存读取时自动搬运到对象格式并删除旧 key。
- **故障恢复**：缓存迁移失败允许丢弃并回源（在线重新解析）；设置迁移失败绝不会静默回默认并覆盖旧数据。
  `clearServer` 只清当前服务器的离线响应/进度/对象缓存，不影响其他服务器与设置库。

## 项目结构

```text
apps/desktop/
├── src/
│   ├── main.cj            # 入口（根视图路由在 ui/root_view.cj）
│   ├── app/               # AppModel（状态/会话/任务泵）、设置持久化、路由
│   ├── net/               # HTTP API 封装、DTO/JSON 解析、工作线程
│   ├── img/               # 图片磁盘缓存（解码已迁 packages/lcodec）
│   ├── testing/           # AppHarness、fixture、FakeServer 与页面级 UI 自动化用例
│   └── ui/                # 登录/书库/详情/阅读器/设置 页面、主题与公共控件
├── tests/snapshots/semantics/  # 语义快照 golden 文本
├── cjpm.toml
└── README.md
```

## 已知限制（v1）

- 视频支持同时选择外挂与多条内嵌文本字幕；支持 ASS/SSA、SubRip、WebVTT、mov_text。PGS、DVB、DVD 等位图字幕会列出但禁用，不做 OCR。
- 内嵌字体附件尚未抽取，缺失字体由 fontconfig（Linux）或系统字体（Windows）回退；清理缓存会同时删除图片与字幕缓存。
- 密码输入框为明文显示（CUI 暂无密码掩码控件）
- 仅 http 官方支持（https 未验证）
- 不支持开启了 TOTP 两步验证的账号
- HTML 等非图片/音视频页面类型仍只显示占位提示
