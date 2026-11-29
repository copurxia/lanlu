# Issue #22 审查记录

## 审查范围

`.gitea/workflows/client.yml`（android-release job 重写）、`scripts/gitea-release-publish.py`（新增）、`apps/mobile/android/app/build.gradle`（versionName）、`tests/test_client_release.py`（新增）。

## 逐项自查

### 正确性

- 通道矩阵（push/schedule/dispatch × nightly/main/其他）由 C1–C6 矩阵测试以 workflow 原文执行验证，不存在"测试副本漂移"。
- schedule 的 `github.sha` 指向默认分支——已用 `git rev-parse HEAD`（checkout 后）作发布 sha，且强制切 `origin/nightly`（C4/C8 验证）。
- 发现并修复：`concurrency.cancel-in-progress` 可把运行砍在"release 已建、asset 未传"窗口，原判重只看 release 存在会导致损坏 release 永久跳过。已改为"release+asset 齐全才判重跳过，缺 asset 自动补传"（B9 验证）。
- 发现并修复：旧实现 `curl -sf ... || true` 把 401/403/5xx 当"release 不存在"；现仅在 404 时走创建，其他一律 exit 2（B5/B8/C7 验证）。
- 并发创建竞态（GET 404 后他人已建）→ POST 409 → 重新 GET：version 降级为跳过、nightly 原地更新（B7）。
- versionCode 8 位（≤26112995）远小于 2^31；nn 随时间推进，同日单调不减；同 15 分钟窗口等值时 Android 仍允许覆盖安装（仅拒绝更低值），已在 workflow 注释说明。

### 安全

- token 只从 `TOKEN` 环境变量读取；发布与判重全部走 python 脚本（urllib header），**不进进程 argv**（沿用 checkout 步骤的 ps 可见性立场）。resolve 步骤已从 curl -H 改为脚本判重，消除该步骤的 argv 泄露面。
- release body/asset 名均来自受控来源（package.json version、固定模板）；`--tag`/`--asset-name` 有格式校验。
- 不泄露 secret 到日志：错误信息含 HTTP 状态码与响应体片段，不含 Authorization。
- `build.gradle` 仅改 versionName 读取方式；`abiFilters` 占位符、签名配置等未动。

### 错误处理

- 网络/5xx 重试 3 次（指数退避），耗尽 exit 2；multipart 经临时文件流式转发，重试可重放（seek 0）。
- 删除 asset 的 404 容忍（已被并发删除）；PATCH/上传要求 2xx。
- 上传超时 600s 独立放大（APK 百 MB 级）。

### 兼容性

- `quality` job 与 `on:` 触发器（除新增 dispatch input 外）不变；PR 路径过滤不变。
- GitHub 侧 `.github/workflows/client.yml` 未动（非目标）。
- 本地构建：`versionName` 从 `0.0.1`→package.json 值（原硬编码 "1.0"），不影响签名/install。
- Forgejo runner 需支持 `env` context 于 step `if`（GitHub Actions 语义）；`actions/cache`/`setup-node` 带 `if` 是常规用法，风险低。

### 性能

- main 版本未变 → 整个构建链路跳过（此前每次 push 都要冷/热构建约 30 分钟）。
- SDK/Gradle 缓存 key 未变，缓存命中行为不变。
- timeout 30→60 分钟：push 触发的冷缓存构建需要余量（原 30 是按 schedule 估的）。

## 已知限制（如实）

1. **Gradle 构建与 aapt 校验无法在沙箱执行**：无 Android SDK/Gradle。由 Gitea runner 实跑验证；若 runner 排队（infra），如实记录为"未执行"，不算通过。
2. **真实 Forgejo API 写入未预演**：mock 覆盖了状态机分支，但真实实例的字段差异（如 asset 上传响应结构）只能由实跑确认。
3. tag `nightly` 不随 commit 移动（release body 携带最新 sha）——issue 只要求 release id 不变 + asset 替换，tag 移动未列入需求，避免 tag/release 分离操作风险。
4. schedule 与 main push 共享 concurrency group（ref=main），极端情况 schedule 被 main push 取消——原配置即如此，未在本 issue 改动。

## 结论

实现覆盖 issue 全部验收标准的可本地验证部分（23 个新增测试 + 全仓 57 个测试通过）；构建与发布需 runner 实跑确认，失败会以红 job + 可定位错误暴露。
