package lanlu.bootstrap

import std.unittest.*
import std.unittest.testmacro.*

/**
 * issue #53：bootstrap 子包承载 main() 与测试基座共用的应用构造。
 *
 * 纯构造测试：不连数据库、不监听端口，只锁住 Swagger 元信息与路由注册，
 * 防止后续搬移/重构让运行期 /swagger 与契约导出再次漂移。
 */
@Test
func contractSwaggerInfoStableTest(): Unit {
    let info = contractSwaggerInfo()
    @Expect(info.title, "Lanlu API")
    @Expect(info.version, "1.0.0")
    @Assert(info.description.contains("RouteOption"))
}

@Test
func buildLanluAppRegistersRoutesTest(): Unit {
    let app = buildLanluApp("issue53-test")
    @Assert(app.router.getRoutes().size > 0)
}
