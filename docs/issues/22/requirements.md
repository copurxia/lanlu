# Issue #22 需求分析：Gitea 构建 RN Android 包并按分支发布

## 问题

Gitea 侧 RN Android 发布链路不满足"按分支发布"：

- `.gitea/workflows/client.yml` 的 `android-release` 仅在 `schedule`/`workflow_dispatch` 触发，push 到 nightly/main 不构建 APK。
- schedule 只在默认分支 main 触发，现有 "nightly release" 实际从 main 构建。
- 发布步骤只维护 tag `nightly`，没有按版本号发布的路径。
- 版本号不统一：`build.gradle` 硬编码 `versionName "1.0"`，`package.json` 是 `0.0.1`。
- 发布脚本 `curl -sf ... || true` 把鉴权/网络错误误判为 "release 不存在"。
- Gitea Releases 为 0 条（该 job 在 Gitea 上从未成功发布过）。

## 验收标准（逐条，来自 issue）

1. 向 nightly 推送 `apps/mobile/**`：run 成功，Releases 出现/更新 tag `nightly`（prerelease），asset `lanlu-client-nightly.apk`，body 含 commit sha。
2. 连续两次 nightly 触发：release id 不变，asset 被替换，无重复 release。
3. main 上把 `package.json` version bump 到 0.1.0 推送：出现 tag `v0.1.0` 非 prerelease release，asset `lanlu-client-0.1.0.apk`，`aapt dump badging` 显示 versionName=0.1.0。
4. main 版本未 bump 再次推送：跳过发布、日志明确，不覆盖既有 release、不报错。
5. 每日 04:30（北京时间）schedule 从 nightly 分支构建（checkout sha 属于 nightly），发布到 tag `nightly`。
6. `workflow_dispatch` 在 nightly/main ref 分别走对应通道；可选 `publish=false` 仅构建验证。
7. token 无写权限 / 资产上传失败时 job 变红，错误信息可定位。
8. versionCode 保持单调递增（yymmddnn），同版本可覆盖安装。
9. release 说明标注 debug 签名（`debug.keystore`），明确非商店分发产物。

## 边界

- 仅 Gitea 侧（`.gitea/workflows/client.yml`）；`.github/workflows/client.yml` 保持现状（非目标）。
- 仅 Android APK；iOS/桌面/商店上架/正式签名非目标。
- `quality` job 不动。
- 凭据沿用现有 `secrets.TOKEN`；不新增 secret。

## 风险

- android-release 改为 push 也构建后，单 runner 冷缓存 Gradle 构建频繁触发（原注释正是为此门控）。缓解：main 版本未变时整体跳过构建（release 已存在即 skip）；SDK/Gradle 缓存保留。
- 该 job 在 Gitea 上从未成功跑完过（Releases 为 0），构建/发布都可能暴露新问题；发布失败必须红，便于定位。
- versionCode 8 位上限 2^31：yymmddnn 方案 26112995 << 2^31，安全；同日 15 分钟粒度内的两次构建 code 相同（等值仍可覆盖安装，仅"严格递增"破例，日志注明）。
- schedule 事件 `github.sha` 指向 main 默认分支头，若直接用会冒充 nightly：必须显式 checkout `origin/nightly` 并以 `git rev-parse HEAD` 作为发布 sha。

## 假设

- `secrets.TOKEN` 具备 repo contents write（能建 release/tag/asset）；若无，验收第 7 条会以红 job + 可定位错误暴露，属预期行为。
- Forgejo 15 的 Releases API 语义与现有脚本用法一致（GET/POST/PATCH/DELETE/asset upload）。
- runner 有 `python3`（现有发布步骤已依赖）。
