# Issue #18 方案设计：musl 工具链安装单一来源

## 最小变更方案

### 1. 新增 `scripts/setup-musl-toolchain.sh`

幂等的 POSIX/bash 脚本，封装 CI 已验证的 5 步配方：

```bash
#!/usr/bin/env bash
set -eux
# 1. apt 安装 musl-tools、curl、zip（sudo 兼容 root 容器；zip 供 Package step 用）
if command -v sudo >/dev/null 2>&1; then
  SUDO=sudo
else
  SUDO=
fi
$SUDO apt-get update
$SUDO apt-get install -y --no-install-recommends musl-tools curl zip
# 2. 引导安装 rustup（runner/容器镜像不带 Rust 工具链）
if ! command -v rustup >/dev/null 2>&1; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
fi
# 3. 本 shell 注入 PATH（子进程继承；CI 后续 step 需各自 source）
. "$HOME/.cargo/env"
# 4. 添加 musl target
rustup target add x86_64-unknown-linux-musl
```

关键决策：

- `set -eux` 对齐现有 CI 步骤，任一步失败即中止，避免“半装”状态被误用。
- `rustup` 已存在时跳过安装但继续 source env + add target，保证在预装 Rust 的镜像上也能工作。
- `sudo` 探测而非硬编码：Gitea/GitHub runner 用 `sudo`；root 容器无 `sudo` 时直接 `apt-get`（issue 复现环境）。
- 保留 `--proto '=https' --tlsv1.2`，与现有 CI 一致，避免降级攻击。
- 不改 `CARGO_HOME`/`RUSTUP_HOME`；若用户已设置，`. "$HOME/.cargo/env"` 仍是 rustup 标准入口（默认安装位置不变）。

### 2. 四处 workflow 的 Install musl toolchain step 改为调用脚本

| 文件 | step |
| --- | --- |
| `.gitea/workflows/cli.yaml` | `Install musl toolchain`（L68） |
| `.gitea/workflows/build.yaml` | `Install musl toolchain`（L740） |
| `.github/workflows/cli.yml` | `Install musl toolchain`（L19） |
| `.github/workflows/build.yml` | `Install musl toolchain`（L493） |

替换后统一为：

```yaml
      - name: Install musl toolchain
        run: |
          bash scripts/setup-musl-toolchain.sh
```

保留 Build/Test 步骤中的 `. "$HOME/.cargo/env"`（PATH 不跨 step，脚本无法改变父 shell）。

### 3. `apps/mcp/README.md` 增补「手动搭建 musl 构建环境」小节

在「构建」章节加入先决条件命令块：

```bash
bash scripts/setup-musl-toolchain.sh
. "$HOME/.cargo/env"   # 每个新 shell 都要 source
cd apps/mcp
CC_x86_64_unknown_linux_musl=musl-gcc \
  cargo build --release --target x86_64-unknown-linux-musl
```

并补充文字说明：镜像不带 Rust 工具链、`musl-tools` 不含 rustup、默认安装到 `$HOME/.cargo`/`$HOME/.rustup`、PATH 不跨 shell。

## 追加修复：CNB mcp 流水线的真实失败点

issue 的原始日志来自 `.cnb.yml` 的 mcp 流水线，而非 GitHub/Gitea workflow。该流水线
已使用 `rust:1.98.1-slim`（自带 rustup/cargo，`CARGO_HOME=/usr/local/cargo`），失败
原因是 Debian `/etc/profile` 为 root 重写 `PATH`，`bash -lc` 丢掉 `/usr/local/cargo/bin`。

因此追加：

1. `.cnb.yml` 的 mcp 流水线改用 `bash -c`（非 login shell）；Build step 显式
   `export PATH="${CARGO_HOME:-/usr/local/cargo}/bin:$PATH"`；
2. Install step 复用 `scripts/setup-musl-toolchain.sh`；
3. `ifModify` 加入 `.cnb.yml` 与脚本路径，避免只改脚本/配置时不触发验证；
4. 脚本兼容预装镜像：先探测 `${CARGO_HOME}/bin`、`$HOME/.cargo/bin`、
   `/usr/local/cargo/bin` 下的 rustup，再决定是否 curl 安装；`$HOME/.cargo/env`
   仅在存在时 source。

## 替代方案（未采纳）

- **只修 README，不动 CI**：无法防止 CI 与手动步骤再次漂移，issue 根因是“两处配方”，单一来源更稳。
- **只改脚本，不写 README**：用户无法发现脚本入口，手动搭建仍可能踩坑。
- **把 rustup 安装直接粘到 README 的 5 行命令里**：与 CI 重复，未来改一处忘另一处。
- **让脚本输出 `export PATH=...` 由调用方 eval**：复杂且易错；rustup 官方 `. "$HOME/.cargo/env"` 已解决 PATH 注入。

## 验证方式

1. 静态测试：新增 `tests/test_musl_setup.py`（unittest，无外部依赖）：
   - `bash -n scripts/setup-musl-toolchain.sh` 语法通过；
   - 脚本包含 rustup 引导、`target add`、`. "$HOME/.cargo/env"`、`musl-tools` 安装、`--proto/--tlsv1.2` 安全参数；
   - 四处 workflow 的 install step 调用脚本且不再内联 rustup 命令；
   - README 包含手动步骤与 PATH 注意事项。
2. `python3 -m unittest discover -s tests -v`（lane 内无 rust 工具链也能跑）。
3. `python3 -m tools.xtask doctor --json` 与 `test --changed --dry-run --json` 记录环境限制。
4. 若 CI 可用，path filter（`scripts/**` 不在 `apps/mcp/**` 内）可能不触发 cli run；需在 PR/issue 中说明此限制，并建议合并后由 build.yaml 的 push run 或人工验证实际脚本执行。

## 回滚方式

- 代码层：`git revert <commit>` 恢复四个 workflow 的 inline 配方、删除脚本与测试、回退 README 小节。
- 脚本本身不修改已安装的工具链之外的系统状态；无需清理。
- 无数据库迁移、无数据变更。

## 兼容性

- Gitea runner（Ubuntu + sudo）与 GitHub Actions（`ubuntu-latest`）均支持 `bash scripts/...` 调用。
- root 容器（无 sudo）与本地非 root 用户（有 sudo）均支持。
- 不依赖 Bash 4+ 特性；`set -eux`、条件判断均为 Bash 3 兼容写法。
