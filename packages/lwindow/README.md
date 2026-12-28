# lwindow

## backend.lwp / backend.headless（计划 §6、§9.5）

- `src/backend_lwp.cj`：把 `LwpMessage` 解成 `LWindowEvent` 的**唯一事件漏斗**（`decodeLwpEvent`）+
  主循环入口 `pollLwpEvents(ch)`。
- `src/backend_headless.cj`：内存通道上的假壳（`HeadlessShell`），用于不启动真壳就跑通
  「壳 → 通道 → 漏斗 → 事件」；也是 `lwtrace` 回放的载体。
- 回放：`channel.replay("x.lwtrace")` 把录制的壳侧消息重放进通道，引擎走同一条漏斗——
  `backend_test.cj` 的 `recordThenReplayYieldsSameEvents` 断言回放后事件序列与录制时逐字段一致。

### 宿主单测注意

本包依赖真实系统库（vlc/rocksdb 等）与仓库内构建的 LWP/lgpu 原生库。CI 装了 apt 依赖并提供原生库，直接可跑：

```bash
export LWP_LIB_DIR="$PWD/packages/lwp/lib"
export LGPU_LIB_DIR="$PWD/packages/lgpu/native/target/release"
bash packages/lwp/native/build.sh
(cd packages/lwindow && cjpm test)
```

本机若缺这些库，可在 `LWP_LIB_DIR`/`LGPU_LIB_DIR` 指向的目录放**空符号 stub**
（不入库；只为让链接通过，运行时这些路径不会被测试用到）。

### 输入来源（全平台统一）

引擎从 LWP 协议通道取事件（`nextLwpEvent`），文件桥已删除；所有平台都产出同一个
`LWindowEvent`。

壳侧对应要求（`docs/l-layer.md` M0-4 结论）：`liblwp_native.so` 必须以 `RTLD_GLOBAL` 加载、
且早于引擎；壳先 `lwp_open("lanlu")` 建通道，引擎同名 `lwp_open` 拿到同一实例。

### 两个 Cangjie 语言坑（已踩，务必注意）

1. `match (x) { case SOME_LET_CONST => ... }` 里的 `case` 是**绑定模式**，会匹配一切，
   后面的分支永远不可达（编译器只给 unreachable-pattern 警告）。协议 opcode 判等必须用 `if/else`。
2. `UInt32(floatValue)` 是**数值转换**（截断/溢出抛异常），不是 IEEE-754 位模式。
   浮点上线必须用 `CPointer<Float32>` 写原始字节。
