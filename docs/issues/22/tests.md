# Issue #22 测试用例

测试入口：`python3 -m unittest discover -s tests -v`（仓库约定的 stdlib unittest；不依赖 Node/Gradle/Cangjie/外网）。

新增 `tests/test_client_release.py`，两部分：

## A. 静态回归（workflow / build.gradle 契约）

| # | 用例 | 覆盖验收 |
| --- | --- | --- |
| A1 | `android-release` 的 `if` 含 `schedule`、`workflow_dispatch`、`refs/heads/nightly`、`refs/heads/main` | 1/3/5/6 |
| A2 | schedule 分支显式 checkout `origin/nightly`，且以 `git rev-parse HEAD` 记录 BUILD_SHA | 5 |
| A3 | `workflow_dispatch` 定义 `publish` boolean 输入，默认 true；false 时发布步骤被门控 | 6 |
| A4 | 版本通道 tag `v<version>`、asset `lanlu-client-<version>.apk`，version 解析自 `apps/mobile/package.json` | 3 |
| A5 | `build.gradle` 的 `versionName` 读取 `package.json`，不再硬编码 `"1.0"` | 3 |
| A6 | 发布走 `scripts/gitea-release-publish.py`；发布路径不得出现 `|| true` 吞错 | 2/7 |
| A7 | release body 含短 sha、run URL、debug 签名说明 | 1/2/9 |
| A8 | versionCode 公式为 yymmdd + 日内递增 nn，且结果 < 2^31 | 8 |
| A9 | `.gitea` workflow 无任何境外 `uses:`（`test_ci_china` 守卫扩到 `*.yml`，禁用项含 setup-java/cache） | 1 |
| A10 | 全部 run: 块 `bash -n` 语法校验通过 | 1 |

## B. 功能测试（stdlib mock Forgejo API，跑发布脚本）

启动本地 `http.server` 模拟 Releases API（GET by tag / create / patch / delete asset / upload asset），用子进程跑脚本，断言：

| # | 场景 | 期望 |
| --- | --- | --- |
| B1 | nightly 首次 | 创建 prerelease tag=nightly，上传 asset `lanlu-client-nightly.apk`，body 含 sha 与 run URL |
| B2 | nightly 第二次 | 不新建 release（id 不变），PATCH body，旧 asset 删除、新 asset 上传 |
| B3 | version 首次 | 创建非 prerelease tag=`v0.1.0`，target_commitish=sha，asset `lanlu-client-0.1.0.apk` |
| B4 | version 已发布（release+asset 齐全） | 退出 0，日志含"已存在/跳过"，服务器无任何修改调用 |
| B5 | GET release 返回 500 | 退出 2，stderr 含 HTTP 500（不得误判为"不存在"） |
| B6 | asset 上传返回 500 | 退出 2（重试耗尽后变红） |
| B7 | 创建时 409（并发已建）version 通道 | 退出 0 且不覆盖（判重降级） |
| B8 | `--check-only` 退出码 | 0=已发布（含 asset）、3=未完成发布（404 或缺 asset）、2=查询错误 |
| B9 | release 已建但缺 asset（竞态自愈） | 补传 asset、更新 body、不重建 release |

## C. workflow resolve 步骤矩阵（提取真实 bash 执行）

用 `extract_workflow_step` 从 `client.yml` 提取 resolve 步骤原文，在临时 git 仓库 + mock API 下按事件/ref 矩阵执行：

| # | 场景 | 期望 |
| --- | --- | --- |
| C1 | push nightly | CHANNEL=nightly、PUBLISH=true、tag=nightly、不判重 |
| C2 | push main（无 release） | CHANNEL=version、tag=v<package.json version>、继续构建 |
| C3 | push main（已发布） | SKIP_BUILD=true，日志含"已存在"，零修改调用 |
| C4 | schedule | 恒为 nightly 通道（不论默认分支 ref） |
| C5 | dispatch main + publish=false | PUBLISH=false，仍构建 |
| C6 | dispatch 其他分支 | CHANNEL=none、PUBLISH=false（仅构建验证） |
| C7 | release 查询返回 500 | 步骤失败（红），::error:: 输出，不写通道参数 |
| C8 | BUILD_SHA | 取自实际 `git rev-parse HEAD` |

## 预期失败（编码前）

新增测试在实现前应失败：

- A1–A8 对当前 `client.yml`/`build.gradle` 断言失败（无该逻辑）。
- B1–B7 因 `scripts/gitea-release-publish.py` 不存在而失败（FileNotFoundError）。

## 无法本地验证的部分（如实记录）

- 真实 Gradle/Android SDK 构建与 `aapt dump badging`：沙箱无 Android SDK，由 Gitea runner 验证。
- 真实 Gitea Releases API 写入：由 nightly 合并后的 client.yml run 验证；若 runner 排队/基础设施失败，记录为"排队未执行"，不算通过。
