package lanlu.integration

/**
 * 服务端 L2 集成测试包（issue #25）。
 *
 * 该包只承载 `*_test.cj`；生产构建时本文件保证包存在。把 DB/HTTP 测试放在
 * 生产依赖图之外，测试基座（`lanlu.shared.testing`）才可以安全地 import
 * `lanlu.bootstrap.buildLanluApp`，而不会与 routes/contexts 形成编译期环。
 *
 * 注意（issue #53）：任何子包都不得 import 根包 `lanlu` 的符号——根包是
 * executable，`cjpm build` 时子包解析不到它；共享代码必须放在子包中。
 * 静态守卫：`tools/check-server-package-layout.py`。
 */
