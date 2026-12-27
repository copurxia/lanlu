package lanlu.contexts.search.interfaces.http

/**
 * 搜索结果缓存键的 1.2.0 @Bench 基准：纯函数、无 DB/IO 依赖，可直接用 `cjpm bench` 运行。
 * 覆盖单片段转义与完整缓存键拼装两条热路径。
 */
@Test
class SearchCacheBench {
    var sink: String = ""

    @Strategy[part in ["", "zh", "zh]:cur[Q", "a%5Bb"]]
    func cacheKeyParts(part: String): String {
        part
    }

    @Bench[part in cacheKeyParts]
    func encodeSearchCacheKeyPart(part: String) {
        sink = SearchController.encodeSearchCacheKeyPart(part)
    }

    @Strategy[lang in ["", "zh", "zh]:cur[Q"]]
    func langVariants(lang: String): String {
        lang
    }

    @Bench[lang in langVariants]
    func buildSearchResultCacheKey(lang: String) {
        sink = SearchController.buildSearchResultCacheKey(
            1, 1, 1, 1, "Alpha", "", 1, 20, "title", "asc",
            false, false, false, false, "", "", 2, "", lang, ""
        )
    }
}
