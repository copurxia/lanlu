# Cangjie 1.3 特性验证

主线 SDK 固定为 1.2.0（`cangjie-sdk.toml`），但 1.3 特性已经通过以下两种方式落地：

1. **生产代码条件采用**：`apps/server/src/contexts/search/interfaces/http/search_controller.cj`
   - 用 `@When[cjc_version >= "1.3.0"]` 在 1.3 上以 `std.concurrent.threadScope` 并发执行搜索页的
     独立批量查询；1.2.0 仍走顺序回退分支，同一份源码双版本可编译。
   - 用 `@When[cjc_version >= "1.3.0"]` 为 `encodeSearchCacheKeyPart` 附加 `@Contract[ensures ...]`，
     保证编码结果不残留未转义字段边界且长度不回退；1.2.0 自动裁剪该注解与 `stdx.contract` 导入。
2. **nightly 专项验证**：本目录提供 local mode、`std.concurrent`、`stdx.contract`、`cjcompat`
   的端到端验证。这里不提交 `cjpm.toml`（脚本在临时目录生成），以免 1.2.0 CI 的包图尝试构建
   `--enable-local-mode` 或链接只有 1.3 才有的 `stdx.contract.runtime`。

运行：

```bash
bash scripts/cj13-verify/verify.sh
```

脚本会在当前工具链不是 1.3 时自动通过 `cjv run nightly` 重入，结束时输出
`ALL CANGJIE 1.3 VERIFICATION CHECKS PASSED`。
