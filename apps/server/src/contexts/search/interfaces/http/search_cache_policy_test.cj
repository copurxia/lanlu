package lanlu.contexts.search.interfaces.http

/**
 * 搜索结果缓存策略回归测试（无需 DB）。
 * 覆盖 P0-3 引入的回归：随机排序绝不能缓存，否则客户端「换一批」
 * 在 30s TTL 内会拿到完全相同的 arcid 列表。
 */
@Test
func randomSortMustNotBeCachedTest() {
    @Assert(!SearchController.isSearchResultCacheable("RANDOM()", ""))
    @Assert(!SearchController.isSearchResultCacheable(" RANDOM() ", ""))
    @Assert(!SearchController.isSearchResultCacheable("RANDOM()", "category"))
}

@Test
func normalSortIsCacheableTest() {
    @Assert(SearchController.isSearchResultCacheable("title", ""))
    @Assert(SearchController.isSearchResultCacheable("created_at", ""))
    @Assert(SearchController.isSearchResultCacheable("id", ""))
}

@Test
func categoryAggregateMustNotBeCachedTest() {
    // 聚合分支返回结构不同且不写缓存，避免键不覆盖分类维度造成污染。
    // controller 已对 aggregate_by 做 toAsciiLower，此处传的是规范化后的值。
    @Assert(!SearchController.isSearchResultCacheable("title", "category"))
    @Assert(SearchController.isSearchResultCacheable("title", ""))
}

@Test
func searchCacheKeyEscapesFieldBoundariesTest() {
    // 旧实现直接拼接 [value]，lang="zh]:cur[Q" + cursor="" 与 lang="zh" + cursor="Q]:cur["
    // 会生成同一个键，导致不同参数互相命中缓存。转义后必须不同。
    let k1 = SearchController.buildSearchResultCacheKey(
        1, 1, 1, 1, "Alpha", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "zh]:cur[Q", ""
    )
    let k2 = SearchController.buildSearchResultCacheKey(
        1, 1, 1, 1, "Alpha", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "zh", "Q]:cur["
    )
    let k2Again = SearchController.buildSearchResultCacheKey(
        1, 1, 1, 1, "Alpha", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "zh", "Q]:cur["
    )
    @Assert(k1 != k2)
    @Assert(k2 == k2Again)
    @Assert(SearchController.encodeSearchCacheKeyPart("%[]") == "%25%5B%5D")
}

@Test
func searchCacheKeyTracksDynamicVersionsTest() {
    let base = SearchController.buildSearchResultCacheKey(
        1, 1, 1, 1, "", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "", ""
    )
    let statusChanged = SearchController.buildSearchResultCacheKey(
        1, 2, 1, 1, "", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "", ""
    )
    let favoriteChanged = SearchController.buildSearchResultCacheKey(
        1, 1, 2, 1, "", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "", ""
    )
    let translationChanged = SearchController.buildSearchResultCacheKey(
        1, 1, 1, 2, "", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "", ""
    )
    let contentChanged = SearchController.buildSearchResultCacheKey(
        2, 1, 1, 1, "", "", 1, 20, "title", "asc",
        false, false, false, false, "", "", 2, "", "", ""
    )
    @Assert(base != statusChanged)
    @Assert(base != favoriteChanged)
    @Assert(base != translationChanged)
    @Assert(base != contentChanged)
}
