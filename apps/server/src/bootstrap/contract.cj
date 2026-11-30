package lanlu.bootstrap

import ignite.*

/**
 * 运行期 /swagger 与导出 artifact 共用同一份元信息，避免两处漂移。
 *
 * 放在 `lanlu.bootstrap` 而不是根包：根包是 executable，子包不能 import
 * 根包符号（issue #53）。契约导出壳 `lanlu.exportContract` 与本包
 * `buildLanluApp` 都从这里取 SwaggerInfo。
 */
public func contractSwaggerInfo(): SwaggerInfo {
    SwaggerInfo(
        title: "Lanlu API",
        description: "Lanlu 漫画归档管理 API（由 ignite RouteOption 生成，v1 只允许追加字段）",
        version: "1.0.0"
    )
}
