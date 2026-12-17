# brotli_middleware

`brotli_middleware` 是一个面向 Ignite 服务的动态 Brotli 响应压缩中间件包。

它通过仓颉 FFI 直接调用系统安装的 Brotli 编码库，在不修改 Ignite 的前提下，为基于 Ignite 的 HTTP 服务提供 `br` 响应压缩能力。

相关项目：

- Ignite 主仓库：<https://atomgit.com/cinyu/ignite-cangjie>
- Brotli 项目：<https://github.com/google/brotli>

## 功能说明

- 仅在客户端 `Accept-Encoding` 接受 `br` 时启用压缩
- 采用中间件后处理模式，在 `ctx.next()` 之后检查并重写响应
- 支持最小压缩阈值、压缩质量、窗口大小等配置
- 支持通过 `shouldSkip` 回调跳过指定路径
- 压缩成功后自动写入 `Content-Encoding: br`、`Content-Length`、`Vary: Accept-Encoding`

## 适用范围

- 主要面向 `ctx.responseBody` 可获取的字符串响应
- 不处理 `HEAD` 请求
- 不处理 `Range` 请求
- 不处理 `204`、`304` 等不应返回实体的响应
- 不提供 `gzip` / `deflate` 回退

## 安装要求

构建前需要先通过系统包管理器安装 Brotli 开发库和运行库。

Debian / Ubuntu 示例：

```bash
apt-get update
apt-get install -y libbrotli-dev libbrotli1
```

## 依赖方式

```toml
[dependencies]
  brotli_middleware = { git = "https://gitcode.com/copur/brotli_middleware.git", branch = "main" }
```

## 使用示例

```cangjie
import brotli_middleware.*

app.use(brotliMiddleware(
    config: BrotliConfig(minBytes: 2048)
))
```

## BrotliConfig

`BrotliConfig` 用来控制中间件的压缩行为。

默认写法：

```cangjie
let config = BrotliConfig()
```

完整写法：

```cangjie
let config = BrotliConfig(
    minBytes: 2048,
    quality: 5,
    lgwin: 22,
    setVaryHeader: true,
    skipIfNoGain: true
)
```

各字段说明：

- `minBytes`
  只有响应体大小达到这个阈值时才尝试压缩。
  默认值是 `2048`。
  如果你的接口大多返回很小的 JSON，可以适当调大，避免为小响应增加额外 CPU 开销。

- `quality`
  Brotli 压缩质量，范围是 `0` 到 `11`。
  默认值是 `5`。
  数值越大，通常压缩率越高，但 CPU 开销也越高。服务端动态压缩通常建议从 `4` 到 `6` 起步。

- `lgwin`
  Brotli 窗口大小参数，范围是 `10` 到 `24`。
  默认值是 `22`。
  一般不需要频繁调整，保持默认值即可。

- `setVaryHeader`
  是否自动写入 `Vary: Accept-Encoding`。
  默认值是 `true`。
  对于会经过缓存层的 HTTP 服务，通常应保持开启。

- `skipIfNoGain`
  如果压缩后体积没有变小，是否直接放弃压缩并返回原始响应。
  默认值是 `true`。
  这个选项通常建议保持开启。

## shouldSkip

除了 `BrotliConfig` 之外，`brotliMiddleware(...)` 还支持传入 `shouldSkip` 回调，用来跳过某些路径。

示例：

```cangjie
import brotli_middleware.*

app.use(brotliMiddleware(
    config: BrotliConfig(
        minBytes: 1024,
        quality: 5,
        lgwin: 22
    ),
    shouldSkip: { path =>
        path.startsWith("/api/assets/") ||
        path.endsWith("/download") ||
        path.endsWith("/stream")
    }
))
```

这个回调会在中间件处理前执行。返回 `true` 时，中间件会直接跳过压缩逻辑。

## 行为说明

中间件的大致行为如下：

1. 先执行 `ctx.next()`
2. 检查请求方法、状态码、`Range` 请求头和 `Accept-Encoding`
3. 从 `ctx.responseBody` 读取字符串响应体
4. 按配置尝试进行 Brotli 压缩
5. 压缩成功后写入压缩后的响应体和相关响应头

压缩成功时会写入这些头：

- `Content-Encoding: br`
- `Content-Length: <compressed-size>`
- `Vary: Accept-Encoding`，前提是 `setVaryHeader` 为 `true`

## 典型场景

- 用于动态 JSON 响应压缩
- 用于服务端渲染后的文本响应压缩
- 不适合下载接口、大文件流式响应、范围请求响应

如果你的服务本身已经对静态资源做了预压缩 `.br` 分发，这个中间件更适合补齐“动态响应”的 Brotli 支持。
