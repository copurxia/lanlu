# Issue #22 方案设计

## 总体

最小变更集中在三个文件 + 一个新脚本 + 一个测试文件：

| 文件 | 变更 |
| --- | --- |
| `.gitea/workflows/client.yml` | `android-release` 按事件/ref 门控；schedule 强制 checkout nightly；新增"解析通道与参数"步骤；构建步骤 versionCode 粒度细化；发布改为调用独立脚本 |
| `scripts/gitea-release-publish.py` | 新增。stdlib 实现的发布状态机（GET 判重 → create/patch → asset 替换），404 与其他错误严格区分，失败退出码 2 |
| `apps/mobile/android/app/build.gradle` | `versionName` 从 `apps/mobile/package.json` 读取（JsonSlurper），删除硬编码 `"1.0"` |
| `tests/test_client_release.py` | 新增。静态回归（workflow 文本断言，模仿 test_merge_window.py）+ 功能测试（stdlib mock Forgejo API 服务器跑发布脚本） |

## 通道判定

| 事件 | ref | 通道 |
| --- | --- | --- |
| push | refs/heads/nightly | nightly |
| push | refs/heads/main | version |
| schedule | （默认分支触发） | nightly，且强制 checkout `origin/nightly` |
| workflow_dispatch | refs/heads/nightly | nightly |
| workflow_dispatch | refs/heads/main | version |
| workflow_dispatch | 其他 ref | 仅构建验证（不发布） |
| pull_request / 其他 push | — | job 不运行（只有 quality） |

新增 dispatch 输入 `publish`（boolean，默认 true）；false 时仅构建。job 级 `if` 拦住 PR 与普通分支 push。

"解析通道与参数"步骤（checkout 之后）写 `GITHUB_ENV`：`CHANNEL`、`PUBLISH`、`RELEASE_TAG`（nightly 或 `v<version>`）、`ASSET_NAME`（`lanlu-client-nightly.apk` 或 `lanlu-client-<version>.apk`）、`BUILD_SHA`（`git rev-parse HEAD`，schedule 下即 nightly sha）、`SKIP_BUILD`。

version 通道且 release 已存在 → `SKIP_BUILD=true`：整体跳过构建与发布（满足验收 4，且省 30 分钟冷构建）。查询时 404 = 未发布；非 200/404 = 判定失败，job 红并输出 HTTP 码——不许 `|| true` 吞错。

## 版本号

- **单一事实源**：`apps/mobile/package.json`。workflow 用 python3 解析得 version；Gradle 侧同样直接读该文件（`groovy.json.JsonSlurper`，Gradle 自带 Groovy 运行时），`versionName` 不再硬编码。两个通道的 versionName 都来自它。
- **versionCode**：沿用 yymmddnn（8 位 < 2^31），nn 由固定 `3` 改为 `HH*4 + MM/15`（0–95，15 分钟粒度）：push 触发的同日多次构建 code 随时间递增；同 15 分钟窗口内两次构建 code 相同，等值覆盖安装仍允许（Android 仅拒绝更低 versionCode），日志注明。
- `version-code.txt` 仍由构建步骤在 runner 上生成，不回写仓库。

## 发布状态机（scripts/gitea-release-publish.py）

```
GET /repos/{repo}/releases/tags/{tag}
  ├─ 404 → POST 创建（nightly: prerelease=true；version: prerelease=false + target_commitish=BUILD_SHA）
  │         → POST 上传 asset（multipart attachment，name=<asset-name>）
  ├─ 200 → nightly：PATCH body（sha + run 链接 + debug 签名说明）→ 按名删旧 asset → 上传新 asset（release id 不变）
  │         version：release+asset 齐全 → 打印"已存在，跳过"，exit 0（不触碰 release/asset）
  │                 release 已建但缺 asset → 补传 asset + PATCH body（上次发布中断的自愈路径，不重建）
  └─ 其他 → 打印 HTTP 码与响应体，exit 2（job 红）
```

`--check-only` 模式供 resolve 步骤判重（token 走 env 不进 argv）：退出码 0=已发布
（release+asset 齐全），3=未完成发布（404 或缺 asset），2=查询错误。只有 0 才
触发 SKIP_BUILD；3 继续构建（构建后走上面的自愈/创建分支）。

- 网络/5xx 错误重试 3 次（指数退避）；重试耗尽 → exit 2。
- token 只从环境变量 `TOKEN` 读取，不进 argv/日志。
- bypass 代理直连本实例（`ProxyHandler({})`），避免 http_proxy 劫持内网 Gitea。
- body 模板含：短 sha、run URL、`debug.keystore` debug 签名与非商店分发说明。
- 上传超时单独放大（APK 百 MB 级）。

## 为什么发布逻辑抽成 python 脚本而非内联 bash

- 404/其他错误区分、重试、multipart 上传、判重跳过 —— bash + curl 单行难以测试且正是 issue 指出的缺陷来源。
- stdlib unittest + 本地 mock HTTP 服务器即可离线覆盖全部状态机分支（CI 上无法预演真实发布）。

## 替代方案（不采用）

- `-PversionName=<version>` 由 workflow 传给 Gradle（issue 提示）：需要维护 workflow↔Gradle 传参链，本地构建仍读旧值；Gradle 直接读 package.json 一处搞定，workflow 只为命名解析同一文件。
- 复用 `softprops/action-gh-release`（GitHub 侧做法）：境外 action，违反 docs/ci-runner-china.md 约束。
- 保留 `curl ... || true` 仅修 tag 逻辑：验收 7 要求失败红 + 可定位，`|| true` 必须消失。

## 追加：client.yml 去境外化（run 1642 事故后，第二轮）

nightly 端到端首跑暴露：quality 卡在 `actions/setup-node@v4` 境外拉 node 近 20 分钟，
撞 job `timeout-minutes: 20` 被杀（"exceeds the maximum run time"），android-release
连带 skip——**境外依赖使 #22 的"稳定构建"在该 runner 上不可达成**。此前国内化改造
（PR #21）只清了 `*.yaml`，`.yml` 成盲区（`tests/test_ci_china.py` glob 修复）。

替换清单（全部沿用仓库既有模式或实测可达镜像，2026-11-29 沙箱逐一 curl 验证）：

| 境外项 | 替换 |
| --- | --- |
| `actions/setup-node@v4`（两 job） | npmmirror 手动装 node v22.20.0（build.yaml 同款模式） |
| npm ci 默认 registry | `npm_config_registry=https://registry.npmmirror.com` |
| `actions/setup-java@v4` | 清华 TUNA Adoptium JDK 17.0.21.1+2 tarball，装 `$HOME` 复用 |
| `actions/cache@v4` ×2 | 移除（Gitea 侧从未命中过，纯冷路径） |
| `actions/upload-artifact@v3` | `scripts/upload-artifact.sh`（实例 Packages API，--soft-fail） |
| Gradle 依赖 google()/mavenCentral() | init.gradle 注入华为云镜像 + `exclusiveContent`（与声明顺序无关地强制优先，project/buildscript/pluginManagement/settings 四面覆盖） |
| gradle wrapper services.gradle.org | 腾讯云镜像 `gradle-9.4.1-bin.zip`（gradle-wrapper.properties，全局受益） |
| Android SDK dl.google.com | 保留（境内一般可达，已有重试参数） |

代价：镜像缺 artifact 时不回落境外源（`exclusiveContent` 的语义），主流 RN 依赖均在
镜像内，缺失会显式报错而非静默。init.gradle 随 job 写入 `$HOME/.gradle`，不入库。

再追加（run 1649）：nightly 第二跑 quality 在 checkout 步骤 39s 失败、日志无
stderr 输出——服务端间歇 git 故障（build.yaml 国内化时已记录 554 形态）。
两 job 的 checkout 补 3 次重试（5s/10s 退避，build.yaml 同款）+ 错误信息走 stdout。

再追加（run 1660）：第三跑 quality 通过（2m10s，npmmirror/重试生效），android-release
真实执行 20m21s 后败于 Gradle：`exclusiveContent` 触发 Gradle 9 独占模式，与 RN
gradle-plugin included build 的 buildscript.repositories 冲突。init.gradle 改经典
"init allprojects 先于 build.gradle → 镜像优先 + mavenCentral/google 兜底"模式，
去掉 exclusiveContent 与 settingsEvaluated。

## 回滚

单 commit revert 即可恢复原 workflow/build.gradle；新增脚本与测试为独立新文件，删除无副作用。发布产物（release/asset）不受回滚影响。
