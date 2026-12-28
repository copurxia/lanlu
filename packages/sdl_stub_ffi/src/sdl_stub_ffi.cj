package sdl_stub_ffi

// 历史过渡占位包：全平台统一在 LWP + lgpu 上之后，本包不再声明或链接任何 SDL 库。
// 保留包名与首个源文件以维持依赖闭包/CI 分组映射（见 tools/xtask/tests/test_real_repo_closure.py）。
// 后续若清理受保护规则，可整体删除本包。
public let STUB_PLACEHOLDER_MARKER: UInt8 = 0
