package lanlu.contexts.search.interfaces.http

import stdx.serialization.serialization.*
import stdx.unittest.data.*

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

// ===== Cangjie 1.2.0 unittest 新特性：参数化 / property-based / 数据驱动 =====

@Test[sortby in ["RANDOM()", " RANDOM() ", "   RANDOM()  "]]
func randomSortVariantsMustNotBeCachedTest(sortby: String) {
    @Assert(!SearchController.isSearchResultCacheable(sortby, ""))
    @Assert(!SearchController.isSearchResultCacheable(sortby, "category"))
}

@Test[sortby in ["title", "created_at", "id", "updated_at"]]
func normalSortVariantsAreCacheableTest(sortby: String) {
    @Assert(SearchController.isSearchResultCacheable(sortby, ""))
}

// 任意输入经过缓存键片段转义后都可无歧义还原，且不会残留字段边界字符。
@Test[raw in random<String>()]
@Configure[randomSeed: 42, generationSteps: 64, reductionSteps: 32]
func searchCacheKeyPartRoundTripsArbitraryInputTest(raw: String) {
    let encoded = SearchController.encodeSearchCacheKeyPart(raw)
    let decoded = encoded
        .replace("%5D", "]")
        .replace("%5B", "[")
        .replace("%25", "%")
    @Expect(decoded, raw)
    @Assert(!encoded.contains("["))
    @Assert(!encoded.contains("]"))
}

@Test[policy in json<SearchCachePolicyCase>("fixtures/search_cache_policy_cases.json")]
func searchCachePolicyJsonCasesTest(policy: SearchCachePolicyCase) {
    @Expect(
        SearchController.isSearchResultCacheable(policy.sortby, policy.aggregateBy),
        policy.expectedCacheable
    )
}

@Test[policy in csv<SearchCachePolicyCase>("fixtures/search_cache_policy_cases.csv")]
func searchCachePolicyCsvCasesTest(policy: SearchCachePolicyCase) {
    @Expect(
        SearchController.isSearchResultCacheable(policy.sortby, policy.aggregateBy),
        policy.expectedCacheable
    )
}

class SearchCachePolicyCase <: Serializable<SearchCachePolicyCase> {
    var sortby: String = ""
    var aggregateBy: String = ""
    var expectedCacheable: Bool = true

    public func serialize(): DataModel {
        DataModelStruct()
            .add(field<String>("sortby", sortby))
            .add(field<String>("aggregateBy", aggregateBy))
            .add(field<Bool>("expectedCacheable", expectedCacheable))
    }

    public static func deserialize(dm: DataModel): SearchCachePolicyCase {
        let dms = match (dm) {
            case s: DataModelStruct => s
            case _ => throw Exception("SearchCachePolicyCase: not a DataModelStruct")
        }
        let r = SearchCachePolicyCase()
        r.sortby = readStringField(dms, "sortby")
        r.aggregateBy = readStringField(dms, "aggregateBy")
        r.expectedCacheable = readBoolField(dms, "expectedCacheable")
        return r
    }
}

private func readStringField(dms: DataModelStruct, name: String): String {
    match (dms.get(name)) {
        case x: DataModelString => x.getValue()
        case _ => throw Exception("SearchCachePolicyCase: missing string field " + name)
    }
}

private func readBoolField(dms: DataModelStruct, name: String): Bool {
    match (dms.get(name)) {
        // JSON provider 给出有类型的 DataModelBool；CSV provider 把单元格统一给出为 DataModelString。
        case x: DataModelBool => x.getValue()
        case x: DataModelString =>
            let v = x.getValue().trimAscii().toAsciiLower()
            v == "true" || v == "1"
        case _ => throw Exception("SearchCachePolicyCase: missing bool field " + name)
    }
}
