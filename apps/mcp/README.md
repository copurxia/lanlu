# lanlu-mcp

Lanlu 的 [Model Context Protocol](https://modelcontextprotocol.io/) (MCP) 服务器实现，通过 stdio JSON-RPC 与 Lanlu 后端 HTTP API 通信。

## 构建

需要 Rust 工具链。推荐静态 musl 构建：

```bash
rustup target add x86_64-unknown-linux-musl
cd apps/mcp
CC_x86_64_unknown_linux_musl=musl-gcc \
  cargo build --release --target x86_64-unknown-linux-musl
```

产物：`target/x86_64-unknown-linux-musl/release/lanlu-mcp`

### 手动搭建 musl 构建环境

容器镜像（如 Debian trixie）通常不带 Rust 工具链：`apt-get install musl-tools` 只提供
musl libc 与 `musl-gcc`，**不会**提供 `rustup`/`cargo`，直接执行
`rustup target add` 会报 `rustup: command not found`。仓库提供一键脚本（与 CI
"Install musl toolchain" step 共用同一配方），在仓库根目录执行：

```bash
bash scripts/setup-musl-toolchain.sh
```

脚本依次安装 `musl-tools` + `curl` + `zip`、引导安装 rustup、添加
`x86_64-unknown-linux-musl` target（有 `sudo` 时用 `sudo apt-get`，root 容器直接
`apt-get`）。注意事项：

- **每个新 shell 都要重新加载环境**：PATH 不跨 shell 持久，脚本里的 `source` 只对
  当前 shell 及其子进程生效。新开终端或进入 CI 的下一个 step 前先执行：
  `source "$HOME/.cargo/env"`（CI 的 Build/Test step 已包含这一步）。
- rustup 默认安装到 `$HOME/.cargo`（env 脚本与 `cargo` 所在目录）和
  `$HOME/.rustup`（工具链与 target），root 用户下即 `/root/.cargo`、`/root/.rustup`。
- 若镜像已自带 Rust（如 `rust:*-slim`，`CARGO_HOME=/usr/local/cargo`），脚本会直接
  复用。但 Debian 的 `/etc/profile` 会为 root 重写 `PATH`，`bash -l` 会丢掉
  `/usr/local/cargo/bin`，此时请用非登录 shell（`bash -c`），或先执行
  `export PATH="$CARGO_HOME/bin:$PATH"`（issue #18）。
- 装好环境后按上面的构建命令编译；`CC_x86_64_unknown_linux_musl=musl-gcc`
  用于让 Rust 静态链接 musl libc。

## 环境变量

| 变量 | 必填 | 说明 |
|---|---|---|
| `LANLU_TOKEN` | 是 | Bearer Token |
| `LANLU_HOST` | 否 | 服务端地址，默认 `http://localhost:8082` |
| `LANLU_NO_PROXY` | 否 | 设置后忽略 http_proxy / https_proxy |

## 客户端配置

### ZCode / Claude Desktop / Cursor

```json
{
  "mcpServers": {
    "lanlu": {
      "command": "/path/to/lanlu-mcp",
      "env": {
        "LANLU_TOKEN": "your-token",
        "LANLU_HOST": "http://localhost:8082"
      }
    }
  }
}
```

## 可用 Tools

| Tool | 说明 |
|---|---|
| `lanlu_info` | 服务器信息 |
| `lanlu_search` | 搜索归档 |
| `lanlu_archive_show` | 归档详情 |
| `lanlu_category_list` | 分类列表 |
| `lanlu_cover` | 封面信息 |
| `lanlu_tankoubon_list` | 合集列表 |
| `lanlu_tankoubon_show` | 合集详情 |
| `lanlu_update_metadata` | 更新元数据 |
| `lanlu_source_list` | Source 插件列表 |
| `lanlu_source_home` | Source 主页 |
| `lanlu_source_search` | Source 搜索 |
| `lanlu_source_filters` | Source 筛选器 |
| `lanlu_source_download` | Source 下载 |
| `lanlu_download_url` | URL 下载 |
| `lanlu_upload` | 上传本地文件 |
| `lanlu_metadata_run` | 运行元数据插件 |
| `lanlu_task` | 任务状态 |

每个 tool 的参数定义可通过 MCP `tools/list` 获取。

## 手动测试

```bash
LANLU_TOKEN=xxx LANLU_HOST=http://localhost:8082 ./target/release/lanlu-mcp <<'EOF'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"test"}}}
{"jsonrpc":"2.0","method":"initialized","params":{}}
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
EOF
```

## 协议

- 传输：stdio，每行一个 JSON-RPC 2.0 消息
- 支持方法：`initialize`、`initialized`、`tools/list`、`tools/call`
- 支持通知：`notifications/cancelled`（携带 `requestId`，可中断正在执行的 `tools/call`，被取消的请求返回错误码 `-32800`）
- 请求并发：每个带 id 的请求在独立任务中执行，慢调用（如长轮询任务）不会阻塞后续请求读取
- 返回内容类型：text（JSON 字符串）
