package lanlu.integration

/**
 * 服务端 L2 集成测试包（issue #25）。
 *
 * 该包只承载 `*_test.cj`；生产构建时本文件保证包存在。把 DB/HTTP 测试放在
 * 生产依赖图之外，测试基座（`lanlu.shared.testing`）才可以安全地 import
 * 根包 `lanlu.buildLanluApp`，而不会与 routes/contexts 形成编译期环。
 */
