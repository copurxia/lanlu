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

## 第二轮审查（run 1642 事故后）

**事故**：nightly 端到端首跑，quality 在 checkout 成功后卡死 `actions/setup-node@v4`
境外拉 node 19 分钟，被 job 超时击杀；android-release 因 `needs` 连带 skip。
**根因**：client.yml 仍含 4 类境外 action（setup-node/setup-java/cache/upload-artifact），
此前国内化守卫 `test_ci_china.py` 只 glob `*.yaml`，`.yml` 逃逸。
**修复**：见 design.md「去境外化」表——全部替换为已落地模式（build.yaml 的
npmmirror node、upload-artifact.sh）或沙箱 curl 验证 200/302 的国内镜像
（TUNA Adoptium、腾讯 gradle、华为云 maven）；守卫扩到 `*.yml` 并禁用
setup-java/cache，防止回归。

**剩余风险**：
1. 华为云镜像若缺个别 artifact，构建显式报错（不静默回落）——主流 RN 依赖已抽查。
2. dl.google.com（SDK/NDK）在 runner 网络的实际吞吐未验证，首跑才见分晓。
3. 移除 cache 后每次全量冷构建，耗时换取确定性。
4. gradle-wrapper.properties 的镜像 URL 同时作用于 GitHub 侧/本地——腾讯镜像全球可达，风险低。

## 第三轮审查（run 1667：40 分钟 runner 上限）

run 1667（nightly 14902fa4）：**quality 首次通过（1m43s）**；android-release 真实执行
39m16s，完成 checkout/npmmirror node/TUNA JDK/SDK 安装/华为云依赖解析，深入第三方库
NDK 编译（nitro-modules → reanimated → worklets）后被 `RUN signal: terminated` 击杀。

**击杀时刻对账（40 分钟上限证据）**：
- 1667：task 接收 16:58:31Z + 40m = 17:38:31Z 击杀（秒级吻合）。
- 7275：quality 接收 15:02:55Z + 20m（其 timeout-minutes: 20）= 15:22:55Z 击杀（秒级吻合）。
- 结论：act_runner `runner.timeout` ≈ 40 分钟，job 实际上限 = min(job timeout-minutes, 40m)。
  仓库侧 `timeout-minutes: 60` 无法超越宿主机上限。

**已验证可用**（在 40m 内）：checkout 重试、npmmirror node、TUNA JDK、dl.google.com SDK、
华为云 maven 全量依赖解析、腾讯 gradle wrapper、Gradle 配置与主工程编译。
**被 40m 卡住**：第三方库 C++ 全量编译（单机双 worker 冷构建 >40m）。

**未采取的方案**：跨 run 保留 node_modules/build 目录做增量续建（需放弃 `npm ci` 与
全量 clean，给发布产物正确性引入状态风险——发布链路优先可复现性）。
**给 owner 的 infra 选项**：① act_runner config.yml `runner.timeout` 提到 2h+；
② 为 client 构建提供多核 runner；③ 可选：client.yml 并入 `lanlu-ci-queue` 串行组
（防与其他 workflow 并发时 OOM，历史 run 1614-1616 同形态）。

## 结论

实现覆盖 issue 全部验收标准的可本地验证部分（23 个新增测试 + 全仓 57 个测试通过）；构建与发布需 runner 实跑确认，失败会以红 job + 可定位错误暴露。
