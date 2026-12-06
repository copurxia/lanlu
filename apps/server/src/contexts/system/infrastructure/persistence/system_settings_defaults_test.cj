package lanlu.contexts.system.infrastructure.persistence

/**
 * 「用户没改过默认值就跟随代码默认值更新」的判定逻辑测试。
 *
 * 不依赖数据库：SystemSettingsDefaults 是纯函数，seed 与 RocksDB 启动取值都走它，
 * 两边必须得到同一个结果（否则会再次出现同进程两个缓存根）。
 */
@Test
func settingsDefaultsMissingValueUsesCodeDefaultTest() {
    // 从未存过 → 直接用代码默认值（env 优先）
    @Expect(SystemSettingsDefaults.resolveValue("ROCKSDB_KV_MEMORY_MB", "", ""),
        SystemSettingsDefaults.codeDefault("ROCKSDB_KV_MEMORY_MB"))
}

@Test
func settingsDefaultsUntouchedFollowsNewDefaultTest() {
    // value == default_value（基线）→ 判定未改过，跟随新的代码默认值
    let key = "ROCKSDB_KV_MEMORY_MB"
    let oldDefault = "64"
    @Expect(SystemSettingsDefaults.isUntouched(key, oldDefault, oldDefault))
    @Expect(SystemSettingsDefaults.resolveValue(key, oldDefault, oldDefault),
        SystemSettingsDefaults.codeDefault(key))
}

@Test
func settingsDefaultsUserModifiedIsPreservedTest() {
    // 用户改过（value != 基线）→ 保留用户值，不被新默认值覆盖
    let key = "ROCKSDB_KV_MEMORY_MB"
    @Expect(!SystemSettingsDefaults.isUntouched(key, "32", "64"))
    @Expect(SystemSettingsDefaults.resolveValue(key, "32", "64"), "32")
}

@Test
func settingsDefaultsLegacyWithoutBaselineTest() {
    // 老库没有 default_value 基线：命中历史默认值视为未改过，否则保留用户值
    let key = "ROCKSDB_ALLOW_MMAP_READS"
    @Expect(SystemSettingsDefaults.historicalDefaults(key).contains("true"))
    @Expect(SystemSettingsDefaults.resolveValue(key, "true", ""), SystemSettingsDefaults.codeDefault(key))
    @Expect(SystemSettingsDefaults.resolveValue(key, "false", ""), "false")
}

@Test
func settingsDefaultsPathKeysNeverFollowTest() {
    // 路径类不跟随：自动改路径等于静默搬数据
    @Expect(!SystemSettingsDefaults.followsUpdates("CACHE_PATH"))
    @Expect(!SystemSettingsDefaults.followsUpdates("ASSET_PATH"))
    @Expect(!SystemSettingsDefaults.followsUpdates("PLUGIN_PATH"))
    @Expect(SystemSettingsDefaults.resolveValue("CACHE_PATH", "/mnt/cache", "./data/cache"), "/mnt/cache")
    // 即使 value 恰好等于旧默认值也不跟随
    @Expect(SystemSettingsDefaults.resolveValue("CACHE_PATH", "./data/cache", "./data/cache"), "./data/cache")
}

@Test
func settingsDefaultsUnmanagedKeyKeepsStoredValueTest() {
    // 非受管键：codeDefault 返回空串（main.cj 靠它判断「证书未配置」），resolveValue 保留库里的值
    @Expect(SystemSettingsDefaults.codeDefault("SSL_CERT_FILE"), "")
    @Expect(SystemSettingsDefaults.resolveValue("SSL_CERT_FILE", "/etc/cert.pem", ""), "/etc/cert.pem")
}

@Test
func settingsDefaultsTunedDefaultsTest() {
    // 本轮调优默认值：关 mmap、开 lz4、write buffer 降到 16MB
    @Expect(SystemSettingsDefaults.codeDefault("ROCKSDB_ALLOW_MMAP_READS"), "false")
    @Expect(SystemSettingsDefaults.codeDefault("ROCKSDB_COMPRESSION"), "lz4")
    @Expect(SystemSettingsDefaults.codeDefault("ROCKSDB_KV_MEMORY_MB"), "16")
}

@Test
func settingsDefaultsWebUiManagedKeysTest() {
    // 备用 WebUI 的两个键由 SystemSettingsDefaults 统一管理（codeDefault 非空）。
    // 不断言具体取值：codeDefault 是 env 优先，断言字面量会被部署环境的
    // WEBUI_PATH / WEBUI_ALTERNATIVE_ENABLED 打翻。
    @Expect(SystemSettingsDefaults.codeDefault("WEBUI_ALTERNATIVE_ENABLED").size > 0)
    @Expect(SystemSettingsDefaults.codeDefault("WEBUI_PATH").size > 0)
}

@Test
func settingsDefaultsWebUiNeverFollowsTest() {
    // 备用 WebUI 的开关与路径都不跟随新默认值：用户显式配置必须保留，
    // 不能被一次代码默认值变更静默改写（尤其路径会改变实际服务的目录）。
    @Expect(!SystemSettingsDefaults.followsUpdates("WEBUI_ALTERNATIVE_ENABLED"))
    @Expect(!SystemSettingsDefaults.followsUpdates("WEBUI_PATH"))
    @Expect(SystemSettingsDefaults.resolveValue("WEBUI_PATH", "/srv/custom-webui", "./data/webui"),
        "/srv/custom-webui")
    @Expect(SystemSettingsDefaults.resolveValue("WEBUI_ALTERNATIVE_ENABLED", "true", "false"), "true")
}
