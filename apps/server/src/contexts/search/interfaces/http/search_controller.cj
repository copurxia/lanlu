package lanlu.contexts.search.interfaces.http
import lanlu.contexts.tankoubon.infrastructure.persistence.*
import lanlu.contexts.tag.infrastructure.persistence.*

import ignite.*
import lanlu.contexts.archive.domain.*
import lanlu.contexts.plugin.application.SourceArchiveReadService
import lanlu.shared.utils.*
import lanlu.shared.views.*
import lanlu.contexts.archive.infrastructure.persistence.*
import lanlu.contexts.user.infrastructure.persistence.*
import lanlu.contexts.category.infrastructure.persistence.*
import lanlu.infrastructure.middleware.*
import lanlu.infrastructure.kv.{DerivedCacheUtils, PersistentCacheService}
import std.convert.*
import std.collection.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*
@When[cjc_version >= "1.3.0"]
import std.concurrent.*
@When[cjc_version >= "1.3.0"]
import stdx.contract.macros.*
@When[cjc_version >= "1.3.0"]
import stdx.contract.runtime.*

/**
 * 搜索控制器
 */
public class SearchController {
    private static let invalidCategorySentinel: String = "__invalid_category__"
    private static func writeArchiveAssetsJson(w: JsonWriter, assetsRaw: String): Unit {
        let raw = assetsRaw.trimAscii()
        let normalized = if (raw.size > 0) { raw } else { "{}" }
        w.writeName("assets").jsonValue(normalized)
    }

    /**
     * 从逗号分隔的 tags 字符串中提取并去重标签（namespace:name），用于批量翻译。
     */
    private static func collectUniqueTags(tagsString: String, seen: HashMap<String, Bool>, out: ArrayList<String>) {
        if (tagsString.size == 0) { return }
        let parts = tagsString.split(",")
        for (p in parts) {
            let t = p.trimAscii()
            if (t.size == 0) { continue }
            match (seen.get(t)) {
                case Some(_) => ()
                case None =>
                    seen[t] = true
                    out.add(t)
            }
        }
    }

    private static func normalizeCategoryToken(raw: String): String {
        let normalized = raw.trimAscii()
        if (normalized.size == 0) {
            return ""
        }
        let parsed = try { Int64.parse(normalized) } catch (_: Exception) { 0i64 }
        if (parsed > 0i64) {
            return parsed.toString()
        }
        let internalId = CategoryDao.getInternalId(normalized)
        return if (internalId > 0) { internalId.toString() } else { "" }
    }

    private static func parseCategoryIds(raw: String): ArrayList<String> {
        var categoryIds = ArrayList<String>()
        var seen = HashMap<String, Bool>()
        for (token in raw.split(",")) {
            let normalized = normalizeCategoryToken(token)
            if (normalized.size == 0 || seen.contains(normalized)) {
                continue
            }
            seen[normalized] = true
            categoryIds.add(normalized)
        }
        return categoryIds
    }

    private static func joinCategoryIds(categoryIds: ArrayList<String>): String {
        var joined = ""
        for (i in 0..categoryIds.size) {
            if (i > 0) {
                joined += ","
            }
            joined += categoryIds[i]
        }
        return joined
    }

    /**
     * 加载搜索页关联数据。5 个批量查询互不依赖：
     * Cangjie 1.3+ 用 std.concurrent.threadScope 并发执行，1.2 保持顺序回退。
     */
    @When[cjc_version >= "1.3.0"]
    private static func loadSearchPageRelatedData(
        archiveIds: Array<String>,
        tankoubonIds: Array<String>,
        userId: Int64
    ): SearchPageRelatedData {
        let data = SearchPageRelatedData()
        threadScope<Unit, Unit> {
            group =>
            group.launch {
                data.archiveAssetsMap = ArchiveDao.getBatchArchiveAssetsRaw(archiveIds)
                ()
            }
            group.launch {
                data.tankoubonDataCache = TankoubonDao.getBatchAggregatedMetadata(tankoubonIds, userId)
                ()
            }
            group.launch {
                data.tankFavoriteMap = UserTankoubonFavoriteDao.getBatchFavoriteStatus(userId, tankoubonIds)
                ()
            }
            group.launch {
                data.tankFavoriteTimeMap = UserTankoubonFavoriteDao.getBatchFavoriteTime(userId, tankoubonIds)
                ()
            }
            group.launch {
                data.tankoubonArchivesCache = TankoubonDao.getBatchArchivesInTankoubon(tankoubonIds)
                ()
            }
            for (_ in group) {}
        }
        return data
    }

    @When[cjc_version < "1.3.0"]
    private static func loadSearchPageRelatedData(
        archiveIds: Array<String>,
        tankoubonIds: Array<String>,
        userId: Int64
    ): SearchPageRelatedData {
        let data = SearchPageRelatedData()
        data.archiveAssetsMap = ArchiveDao.getBatchArchiveAssetsRaw(archiveIds)
        data.tankoubonDataCache = TankoubonDao.getBatchAggregatedMetadata(tankoubonIds, userId)
        data.tankFavoriteMap = UserTankoubonFavoriteDao.getBatchFavoriteStatus(userId, tankoubonIds)
        data.tankFavoriteTimeMap = UserTankoubonFavoriteDao.getBatchFavoriteTime(userId, tankoubonIds)
        data.tankoubonArchivesCache = TankoubonDao.getBatchArchivesInTankoubon(tankoubonIds)
        return data
    }

    /**
     * 加载用户维度搜索关联数据。4 个批量查询互不依赖：
     * Cangjie 1.3+ 用 std.concurrent.threadScope 并发执行，1.2 保持顺序回退。
     */
    @When[cjc_version >= "1.3.0"]
    private static func loadUserSearchRelatedData(userId: Int64, archiveIds: Array<Int64>): UserSearchRelatedData {
        let data = UserSearchRelatedData()
        threadScope<Unit, Unit> {
            group =>
            group.launch {
                data.isNewMap = UserArchiveStatusDao.getBatchStatus(userId, archiveIds)
                ()
            }
            group.launch {
                data.isFavoriteMap = UserFavoriteDao.getBatchFavoriteStatus(userId, archiveIds)
                ()
            }
            group.launch {
                data.favoriteTimeMap = UserFavoriteDao.getBatchFavoriteTime(userId, archiveIds)
                ()
            }
            group.launch {
                let (progressMap, lastReadTimeMap) = UserArchiveStatusDao.getBatchProgressAndTime(userId, archiveIds)
                data.progressMap = progressMap
                data.lastReadTimeMap = lastReadTimeMap
                ()
            }
            for (_ in group) {}
        }
        return data
    }

    @When[cjc_version < "1.3.0"]
    private static func loadUserSearchRelatedData(userId: Int64, archiveIds: Array<Int64>): UserSearchRelatedData {
        let data = UserSearchRelatedData()
        data.isNewMap = UserArchiveStatusDao.getBatchStatus(userId, archiveIds)
        data.isFavoriteMap = UserFavoriteDao.getBatchFavoriteStatus(userId, archiveIds)
        data.favoriteTimeMap = UserFavoriteDao.getBatchFavoriteTime(userId, archiveIds)
        let (progressMap, lastReadTimeMap) = UserArchiveStatusDao.getBatchProgressAndTime(userId, archiveIds)
        data.progressMap = progressMap
        data.lastReadTimeMap = lastReadTimeMap
        return data
    }

    private static func loadSearchPageBundle(
        filter: String,
        category: String,
        start: Int32,
        count: Int32,
        sortby: String,
        order: String,
        newOnly: Bool,
        untaggedOnly: Bool,
        groupByTanks: Bool,
        favoriteOnly: Bool,
        dateFrom: String,
        dateTo: String,
        userId: Int64,
        tankoubonId: String
    ): SearchPageBundle {
        let bundle = SearchPageBundle()

        if (groupByTanks) {
            let (groupedRows, groupedTotal) = ArchiveDao.searchArchivesGrouped(
                filter,
                category,
                start,
                count,
                sortby,
                order,
                newOnly,
                untaggedOnly,
                favoriteOnly,
                dateFrom,
                dateTo,
                userId,
                tankoubonId
            )

            bundle.totalCount = groupedTotal
            var pagedArchives = ArrayList<Archive>()
            for (row in groupedRows) {
                let itemType = if (row.group_item_type.size > 0) { row.group_item_type } else { "archive" }
                let itemId = if (row.group_item_id.size > 0) { row.group_item_id } else { row.id }

                bundle.responseItemTypes.add(itemType)
                bundle.responseItemIds.add(itemId)

                if (itemType == "tankoubon") {
                    bundle.tankoubonIdsList.add(itemId)
                    continue
                }

                let archive = Archive()
                archive.id = row.id
                archive.internalId = row.internalId
                archive.title = row.title
                archive.filename = row.filename
                archive.summary = row.summary
                archive.thumbhash = row.thumbhash
                archive.cover_asset_id = row.cover_asset_id
                archive.release_at = row.release_at
                archive.created_at = row.created_at
                archive.updated_at = row.updated_at
                archive.relative_path = row.relative_path
                archive.file_size = row.file_size
                archive.pagecount = row.pagecount
                archive.archive_type = row.archive_type
                archive.tags = row.tags

                pagedArchives.add(archive)
                bundle.archiveMap[archive.id] = archive
            }
            bundle.archives = pagedArchives.toArray()
            return bundle
        }

        let (pagedArchives, pagedTotalCount) = ArchiveModel.searchArchives(
            filter,
            category,
            start,
            count,
            sortby,
            order,
            newOnly,
            untaggedOnly,
            favoriteOnly,
            dateFrom,
            dateTo,
            userId,
            tankoubonId
        )
        bundle.archives = pagedArchives
        bundle.totalCount = pagedTotalCount
        for (archive in bundle.archives) {
            bundle.responseItemTypes.add("archive")
            bundle.responseItemIds.add(archive.id)
            bundle.archiveMap[archive.id] = archive
        }
        return bundle
    }

    private static func writeSearchDataArray(w: JsonWriter, bundle: SearchPageBundle, userId: Int64, lang: String) {
        let archiveIdsForAssets = ArrayList<String>()
        for (archive in bundle.archives) {
            if (archive.id.size > 0) {
                archiveIdsForAssets.add(archive.id)
            }
        }
        let related = loadSearchPageRelatedData(archiveIdsForAssets.toArray(), bundle.tankoubonIdsList.toArray(), userId)
        let archiveAssetsMap = related.archiveAssetsMap
        let tankoubonDataCache = related.tankoubonDataCache
        let tankFavoriteMap = related.tankFavoriteMap
        let tankFavoriteTimeMap = related.tankFavoriteTimeMap
        let tankoubonArchivesCache = related.tankoubonArchivesCache

        var isNewMap = HashMap<Int64, Bool>()
        var isFavoriteMap = HashMap<Int64, Bool>()
        var favoriteTimeMap = HashMap<Int64, Int64>()
        var progressMap = HashMap<Int64, Int32>()
        var lastReadTimeMap = HashMap<Int64, Int64>()
        if (userId > 0) {
            var archiveIds = ArrayList<Int64>()
            for (archive in bundle.archives) {
                if (archive.internalId > 0) {
                    archiveIds.add(archive.internalId)
                }
            }
            if (archiveIds.size > 0) {
                let userRelated = loadUserSearchRelatedData(userId, archiveIds.toArray())
                isNewMap = userRelated.isNewMap
                isFavoriteMap = userRelated.isFavoriteMap
                favoriteTimeMap = userRelated.favoriteTimeMap
                progressMap = userRelated.progressMap
                lastReadTimeMap = userRelated.lastReadTimeMap
            }
        }

        var tagTranslations: HashMap<String, String> = HashMap<String, String>()
        if (lang.size > 0) {
            var uniqueTags = ArrayList<String>()
            var seenTags: HashMap<String, Bool> = HashMap<String, Bool>()
            for (archive in bundle.archives) {
                collectUniqueTags(archive.tags, seenTags, uniqueTags)
            }
            for ((_, tank) in tankoubonDataCache) {
                collectUniqueTags(tank.tags, seenTags, uniqueTags)
            }
            if (uniqueTags.size > 0) {
                tagTranslations = TagDao.batchGetTranslations(uniqueTags.toArray(), lang)
            }
        }

        w.startArray()
        for (i in 0..bundle.responseItemTypes.size) {
            let itemType = bundle.responseItemTypes[i]
            let itemId = bundle.responseItemIds[i]

            if (itemType == "tankoubon") {
                match (tankoubonDataCache.get(itemId)) {
                    case Some(tankoubon) =>
                        let translatedTankTags = if (lang.size > 0) {
                            TagDao.translateTagsString(tankoubon.tags, lang, tagTranslations)
                        } else {
                            tankoubon.tags
                        }

                        var isTankFavorite = false
                        match (tankFavoriteMap.get(itemId)) {
                            case Some(status) => isTankFavorite = status
                            case None => isTankFavorite = false
                        }
                        var tankFavoriteTime = 0
                        match (tankFavoriteTimeMap.get(itemId)) {
                            case Some(time) => tankFavoriteTime = time
                            case None => tankFavoriteTime = 0
                        }

                        w.startObject()
                        w.writeName("type").writeValue("tankoubon")
                        w.writeName("tankoubon_id").writeValue(tankoubon.tankoubon_id)
                        w.writeName("title").writeValue(tankoubon.name)
                        w.writeName("description").writeValue(tankoubon.summary)
                        writeArchiveAssetsJson(w, tankoubon.assets_raw)
                        w.writeName("tags").writeValue(translatedTankTags)
                        w.writeName("children")
                        w.startArray()
                        match (tankoubonArchivesCache.get(itemId)) {
                            case Some(tankoubonArchives) =>
                                for (archiveId in tankoubonArchives) {
                                    w.writeValue(archiveId)
                                }
                            case None => ()
                        }
                        w.endArray()
                        w.writeName("pagecount").writeValue(tankoubon.pagecount)
                        w.writeName("progress").writeValue(tankoubon.progress)
                        w.writeName("lastreadtime").writeValue(tankoubon.last_read_time)
                        w.writeName("release_at").writeValue(tankoubon.release_at)
                        w.writeName("created_at").writeValue(tankoubon.created_at)
                        w.writeName("updated_at").writeValue(tankoubon.updated_at)
                        w.writeName("isnew").writeValue(tankoubon.isnew)
                        w.writeName("archive_count").writeValue(tankoubon.archive_count)
                        w.writeName("isfavorite").writeValue(isTankFavorite)
                        w.writeName("favoritetime").writeValue(tankFavoriteTime)
                        w.endObject()
                    case None => ()
                }
                continue
            }

            match (bundle.archiveMap.get(itemId)) {
                case Some(archive) =>
                    let internalId = archive.internalId
                    var isNew = true
                    var isFavorite = false
                    var favoriteTime: Int64 = 0
                    var progress: Int32 = 0
                    var lastReadTime: Int64 = 0
                    if (internalId > 0) {
                        match (isNewMap.get(internalId)) {
                            case Some(status) => isNew = status
                            case None => isNew = true
                        }
                        match (isFavoriteMap.get(internalId)) {
                            case Some(status) => isFavorite = status
                            case None => isFavorite = false
                        }
                        match (favoriteTimeMap.get(internalId)) {
                            case Some(time) => favoriteTime = time
                            case None => favoriteTime = 0
                        }
                        if (progressMap.contains(internalId)) {
                            match (progressMap.get(internalId)) {
                                case Some(p) => if (p > 0i32) { progress = p }
                                case None => ()
                            }
                        }
                        if (lastReadTimeMap.contains(internalId)) {
                            match (lastReadTimeMap.get(internalId)) {
                                case Some(t) => lastReadTime = t
                                case None => ()
                            }
                        }
                    }

                    let translatedArchiveTags = if (lang.size > 0) {
                        TagDao.translateTagsString(archive.tags, lang, tagTranslations)
                    } else {
                        archive.tags
                    }

                    w.startObject()
                    w.writeName("type").writeValue("archive")
                    w.writeName("arcid").writeValue(archive.id)
                    w.writeName("archivetype").writeValue(archive.archive_type)
                    w.writeName("filename").writeValue(archive.filename)
                    w.writeName("isnew").writeValue(isNew)
                    w.writeName("isfavorite").writeValue(isFavorite)
                    w.writeName("favoritetime").writeValue(favoriteTime)
                    w.writeName("lastreadtime").writeValue(lastReadTime)
                    w.writeName("pagecount").writeValue(archive.pagecount)
                    w.writeName("progress").writeValue(progress)
                    w.writeName("completed").writeValue(ReadingProgressUtils.isCompleted(progress, archive.pagecount))
                    w.writeName("size").writeValue(archive.size())
                    let assetsRaw = match (archiveAssetsMap.get(archive.id)) {
                        case Some(raw) => raw
                        case None => "{}"
                    }
                    writeArchiveAssetsJson(w, assetsRaw)
                    w.writeName("description").writeValue(archive.summary)
                    w.writeName("tags").writeValue(translatedArchiveTags)
                    w.writeName("title").writeValue(archive.title)
                    w.writeName("release_at").writeValue(archive.release_at)
                    w.writeName("created_at").writeValue(archive.created_at)
                    w.writeName("updated_at").writeValue(archive.updated_at)
                    w.endObject()
                case None => ()
            }
        }
        w.endArray()
    }

    /**
     * 搜索归档
     */
    public static func searchArchives(ctx: Ctx) {
        let aggregateBy = (ctx.query("aggregate_by") ?? "").trimAscii().toAsciiLower()
        let rawCategoryIds = (ctx.query("category_ids") ?? "").trimAscii()
        let rawCategory = (ctx.query("category") ?? "").trimAscii()
        let rawCategoryId = (ctx.query("category_id") ?? "").trimAscii()
        var categoryIds = parseCategoryIds(rawCategoryIds)
        var category = ""
        if (categoryIds.size > 0) {
            category = joinCategoryIds(categoryIds)
        } else {
            if (rawCategory.size > 0) {
                category = normalizeCategoryToken(rawCategory)
            }
            if (category.size == 0 && rawCategoryId.size > 0) {
                category = normalizeCategoryToken(rawCategoryId)
            }
            if (category.size == 0 && (rawCategory.size > 0 || rawCategoryId.size > 0 || rawCategoryIds.size > 0)) {
                // 显式传了分类参数但无法解析为任何分类：必须匹配空集，
                // 不能像旧实现那样回退成「全部启用分类」。
                category = invalidCategorySentinel
            }
            if (aggregateBy == "category" && category.size > 0 && category != invalidCategorySentinel) {
                categoryIds.add(category)
            }
        }
        let filter = ctx.query("filter") ?? ""
        let tankoubonId = ctx.query("tankoubon_id") ?? ""

        // 处理分页参数
        let pageStr = ctx.query("page") ?? "1"
        let pageSizeStr = ctx.query("pageSize") ?? "20"
        let sortby = ctx.query("sortby") ?? "title"
        let order = ctx.query("order") ?? "asc"

        // 处理过滤参数
        let newOnlyStr = ctx.query("newonly") ?? "false"
        let untaggedOnlyStr = ctx.query("untaggedonly") ?? "false"
        let groupByTanksStr = ctx.query("groupby_tanks") ?? "false"  // 默认为false
        let favoriteOnlyStr = ctx.query("favoriteonly") ?? "false"
        let newOnly = newOnlyStr == "true" || newOnlyStr == "1"
        let untaggedOnly = untaggedOnlyStr == "true" || untaggedOnlyStr == "1"
        let groupByTanks = groupByTanksStr == "true" || groupByTanksStr == "1"
        let favoriteOnly = favoriteOnlyStr == "true" || favoriteOnlyStr == "1"

        // 处理日期范围参数
        let dateFrom = ctx.query("date_from") ?? ""
        let dateTo = ctx.query("date_to") ?? ""

        // keyset 分页游标：与 page/pageSize 正交；提供时深分页不再走 OFFSET
        let cursorParam = (ctx.query("cursor") ?? "").trimAscii()

        // 处理语言参数（用于标签翻译）
        let lang = ctx.query("lang") ?? ""

        // 解析分页参数：用 Int64 计算偏移并夹紧，避免超大 page 触发 Int32 乘法溢出
        // （例如 page=2147483647 时 (page-1)*pageSize 溢出为负数，SQL OFFSET 报错返回 500）。
        var page = 1i32
        var pageSize = 20i32
        var start = 0i32
        var count = 20i32

        var page64 = try {
            Int64.parse(pageStr.trimAscii())
        } catch (e: Exception) {
            1i64
        }
        if (page64 < 1i64) { page64 = 1i64 }
        if (page64 > 2147483647i64) { page64 = 2147483647i64 }
        page = Int32(page64)

        pageSize = try {
            Int32.parse(pageSizeStr.trimAscii())
        } catch (e: Exception) {
            20i32
        }
        if (pageSize < 1i32) { pageSize = 20i32 }
        if (pageSize > 200i32) { pageSize = 200i32 }

        let start64 = (page64 - 1i64) * Int64(pageSize)
        let maxStart64 = 2147483647i64 - Int64(pageSize)
        start = if (start64 > maxStart64) { Int32(maxStart64) } else { Int32(start64) }
        count = pageSize

        // 获取用户ID（用于 newOnly 过滤）
        let userIdOpt = AuthMiddleware.optionalUser(ctx)
        let userId: Int64 = match (userIdOpt) {
            case Some(id) => id
            case None => 0
        }

        // 处理 source 类型的 tankoubon_id（从 Metadata 插件获取 children 并构造 Archive 列表）
        if (tankoubonId.startsWith("source:")) {
            let detail = SourceArchiveReadService.fetchDetail(tankoubonId)
            if (!detail.hasError() || detail.children.size > 0) {
                let resultOut = ByteBuffer()
                let resultW = JsonWriter(resultOut)
                var recordCount = 0i32

                resultW.startObject()
                resultW.writeName("data")
                resultW.startArray()

                for (child in detail.children) {
                    if (child.entityType != "archive") { continue }
                    let arcid = child.remoteId

                    resultW.startObject()
                    resultW.writeName("arcid").writeValue(arcid)
                    resultW.writeName("title").writeValue(child.title)
                    resultW.writeName("filename").writeValue("")
                    resultW.writeName("description").writeValue(child.description)
                    resultW.writeName("tags").writeValue(String.join(child.tags, delimiter: ","))
                    resultW.writeName("pagecount").writeValue(0)
                    resultW.writeName("progress").writeValue(0)
                    resultW.writeName("isnew").writeValue(true)
                    resultW.writeName("isfavorite").writeValue(false)
                    resultW.writeName("archivetype").writeValue("image")
                    resultW.writeName("lastreadtime").writeValue(0)
                    resultW.writeName("size").writeValue(0)
                    // 档案封面：由 metadata 插件在 archive child 的 assets.cover 上提供（复用合集封面）
                    if (child.coverAssetId > 0) {
                        resultW.writeName("assets")
                        resultW.startObject()
                        resultW.writeName("cover").writeValue(child.coverAssetId)
                        resultW.endObject()
                    } else {
                        resultW.writeName("assets")
                        resultW.startObject()
                        resultW.endObject()
                    }
                    resultW.writeName("release_at").writeValue("")
                    resultW.writeName("created_at").writeValue("")
                    resultW.writeName("updated_at").writeValue("")
                    resultW.endObject()
                    recordCount++
                }

                resultW.endArray()
                resultW.writeName("draw").writeValue(0)
                resultW.writeName("page").writeValue(page)
                resultW.writeName("pageSize").writeValue(pageSize)
                resultW.writeName("recordsFiltered").writeValue(recordCount)
                resultW.writeName("recordsTotal").writeValue(recordCount)
                resultW.endObject()
                resultW.flush()
                ResponseView.json(ctx, String.fromUtf8(readToEnd(resultOut)))
                return
            }
        }

        // 主路径缓存：同参数请求在 TTL 窗口内直接复用上次响应 JSON。
        // 不缓存：source 类型（实时读插件）、按分类聚合（结构不同）、
        // 随机排序（sortby=="RANDOM()" 要求每次重新采样，客户端「换一批」依赖此语义）。
        // 键里除内容版本外还包含用户状态/收藏/翻译版本：用户阅读进度、收藏、标签翻译
        // 变更后立即换键，避免 30s TTL 内返回旧的 isnew/isfavorite/progress/翻译标签。
        let cacheable = isSearchResultCacheable(sortby, aggregateBy)
        let userStatusVersion = if (userId > 0) {
            DerivedCacheUtils.getTankoubonAggregatedUserVersion(userId)
        } else {
            0i64
        }
        let cacheKey = buildSearchResultCacheKey(
            DerivedCacheUtils.getSearchResultVersion(),
            userStatusVersion,
            DerivedCacheUtils.getUserFavoriteVersion(),
            DerivedCacheUtils.getTagTranslationsMapVersion(),
            filter, category, page, pageSize, sortby, order,
            newOnly, untaggedOnly, groupByTanks, favoriteOnly,
            dateFrom, dateTo, userId, tankoubonId, lang, cursorParam
        )
        if (cacheable) {
            match (readSearchResultCache(cacheKey)) {
                case Some(cached) =>
                    ResponseView.json(ctx, cached)
                    return
                case None => ()
            }
        }

        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()

        if (aggregateBy == "category") {
            w.writeName("data")
            w.startArray()
            w.endArray()
            w.writeName("groups")
            w.startArray()
            var aggregateTotal: Int64 = 0
            for (categoryId in categoryIds) {
                let bundle = loadSearchPageBundle(
                    filter,
                    categoryId,
                    0i32,
                    count,
                    sortby,
                    order,
                    newOnly,
                    untaggedOnly,
                    groupByTanks,
                    favoriteOnly,
                    dateFrom,
                    dateTo,
                    userId,
                    tankoubonId
                )
                aggregateTotal += bundle.totalCount
                w.startObject()
                w.writeName("category_id").writeValue(categoryId)
                w.writeName("data")
                writeSearchDataArray(w, bundle, userId, lang)
                w.writeName("recordsFiltered").writeValue(bundle.totalCount)
                w.writeName("recordsTotal").writeValue(bundle.totalCount)
                w.endObject()
            }
            w.endArray()
            w.writeName("draw").writeValue(0)
            w.writeName("page").writeValue(1)
            w.writeName("pageSize").writeValue(pageSize)
            w.writeName("recordsFiltered").writeValue(aggregateTotal)
            w.writeName("recordsTotal").writeValue(aggregateTotal)
            w.writeName("next_cursor").writeValue("")
            w.endObject()
            w.flush()
            ResponseView.json(ctx, String.fromUtf8(readToEnd(out)))
            return
        }

        var nextCursor = ""
        var bundle = SearchPageBundle()
        // keyset（游标）分页：确定性排序键（时间列/id）+ 非分组模式时走游标路径，
        // 深分页不再扫描 OFFSET 之前的行；其余排序保持 OFFSET 兼容回退。
        // release_at 允许为 NULL，元组游标无法安全表达 NULLS FIRST/LAST 边界，
        // 因此不启用游标（继续走 OFFSET 兼容路径），避免丢行或提前结束分页。
        let keysetEligibleSort = sortby == "id" || sortby == "date_added" || sortby == "created_at" || sortby == "updated_at"
        if (!groupByTanks && keysetEligibleSort) {
            let (archiveRows, keysetTotal, keysetNext) = ArchiveDao.searchArchivesKeyset(
                filter, category, start, count, sortby, order,
                newOnly, untaggedOnly, favoriteOnly, dateFrom, dateTo, userId, tankoubonId, cursorParam
            )
            nextCursor = keysetNext
            bundle.totalCount = keysetTotal
            var pagedArchives = ArrayList<Archive>()
            for (data in archiveRows) {
                let archive = Archive()
                archive.id = data.id
                archive.internalId = data.internalId
                archive.title = data.title
                archive.filename = data.filename
                archive.summary = data.summary
                archive.thumbhash = data.thumbhash
                archive.cover_asset_id = data.cover_asset_id
                archive.release_at = data.release_at
                archive.created_at = data.created_at
                archive.updated_at = data.updated_at
                archive.relative_path = data.relative_path
                archive.file_size = data.file_size
                archive.pagecount = data.pagecount
                archive.archive_type = data.archive_type
                archive.tags = data.tags
                pagedArchives.add(archive)
                bundle.responseItemTypes.add("archive")
                bundle.responseItemIds.add(archive.id)
                bundle.archiveMap[archive.id] = archive
            }
            bundle.archives = pagedArchives.toArray()
        } else {
            bundle = loadSearchPageBundle(
                filter,
                category,
                Int32(start),
                Int32(count),
                sortby,
                order,
                newOnly,
                untaggedOnly,
                groupByTanks,
                favoriteOnly,
                dateFrom,
                dateTo,
                userId,
                tankoubonId
            )
        }

        w.writeName("data")
        writeSearchDataArray(w, bundle, userId, lang)
        w.writeName("draw").writeValue(0)
        w.writeName("page").writeValue(page)
        w.writeName("pageSize").writeValue(pageSize)
        w.writeName("recordsFiltered").writeValue(bundle.totalCount)
        w.writeName("recordsTotal").writeValue(bundle.totalCount)
        w.writeName("next_cursor").writeValue(nextCursor)
        w.endObject()
        w.flush()
        let responseBody = String.fromUtf8(readToEnd(out))
        if (cacheable) {
            writeSearchResultCache(cacheKey, responseBody)
        }
        ResponseView.json(ctx, responseBody)
    }

    // ===== 搜索结果缓存（短 TTL + 版本失效）=====
    // 搜索含对聚合表的 COUNT/过滤，是相对贵的读路径；同参数请求在 TTL 窗口内
    // 直接返回缓存 JSON。内容写路径通过 bumpSearchResultVersion 失效；用户阅读
    // 状态、收藏与标签翻译版本单独进键（不依赖每个写路径逐一 bump 搜索版本）。
    private static let searchResultCacheTtlSeconds: Int64 = 30
    private static let searchResultCacheSweepIntervalSeconds: Int64 = 60

    /** 判定某次搜索是否允许结果缓存。随机排序必须每次重新采样（客户端「换一批」）。 */
    public static func isSearchResultCacheable(sortby: String, aggregateBy: String): Bool {
        return aggregateBy != "category" && sortby.trimAscii() != "RANDOM()"
    }

    /**
     * 转义缓存键中的参数片段：括号与百分号转义后，任意参数值都不可能伪造
     * 后续字段边界（防止如 lang="zh]:cur[Q" 与 cursor="Q]:cur[" 碰撞同一键）。
     */
    private static func encodeSearchCacheKeyPartCore(raw: String): String {
        return raw
            .replace("%", "%25")
            .replace("[", "%5B")
            .replace("]", "%5D")
    }

    @When[cjc_version >= "1.3.0"]
    @Contract[
        ensures r: r.size >= raw.size && !r.contains("[") && !r.contains("]")
    ]
    public static func encodeSearchCacheKeyPart(raw: String): String {
        return encodeSearchCacheKeyPartCore(raw)
    }

    @When[cjc_version < "1.3.0"]
    public static func encodeSearchCacheKeyPart(raw: String): String {
        return encodeSearchCacheKeyPartCore(raw)
    }

    public static func buildSearchResultCacheKey(
        version: Int64,
        userStatusVersion: Int64,
        favoriteVersion: Int64,
        translationVersion: Int64,
        filter: String,
        category: String,
        page: Int32,
        pageSize: Int32,
        sortby: String,
        order: String,
        newOnly: Bool,
        untaggedOnly: Bool,
        groupByTanks: Bool,
        favoriteOnly: Bool,
        dateFrom: String,
        dateTo: String,
        userId: Int64,
        tankoubonId: String,
        lang: String,
        cursor: String
    ): String {
        return "v${version.toString()}:usv${userStatusVersion.toString()}:fuv${favoriteVersion.toString()}:tv${translationVersion.toString()}" +
            ":u${userId.toString()}:f[${encodeSearchCacheKeyPart(filter)}]:c[${encodeSearchCacheKeyPart(category)}]" +
            ":p${page.toString()}:${pageSize.toString()}:s[${encodeSearchCacheKeyPart(sortby)}]:o[${encodeSearchCacheKeyPart(order)}]" +
            ":n${if (newOnly) { "1" } else { "0" }}:t${if (untaggedOnly) { "1" } else { "0" }}" +
            ":g${if (groupByTanks) { "1" } else { "0" }}:fv${if (favoriteOnly) { "1" } else { "0" }}" +
            ":df[${encodeSearchCacheKeyPart(dateFrom)}]:dt[${encodeSearchCacheKeyPart(dateTo)}]" +
            ":tk[${encodeSearchCacheKeyPart(tankoubonId)}]:l[${encodeSearchCacheKeyPart(lang)}]:cur[${encodeSearchCacheKeyPart(cursor)}]"
    }

    private static func readSearchResultCache(cacheKey: String): Option<String> {
        // 使用字符串 TTL 通道（JSON 记录）：命名空间可被 sweepExpired 安全扫描清理
        // （二进制 CJT1 记录无法按 UTF-8 扫描，会让过期键清理失效）。
        return PersistentCacheService.get(DerivedCacheUtils.getSearchResultPayloadNamespace(), cacheKey)
    }

    private static func writeSearchResultCache(cacheKey: String, body: String): Unit {
        let namespace = DerivedCacheUtils.getSearchResultPayloadNamespace()
        let _ = PersistentCacheService.set(
            namespace,
            cacheKey,
            body,
            searchResultCacheTtlSeconds
        )
        // 版本推进/参数海量变化会产生不再被读取的过期键；按命名空间节流清理。
        let _ = PersistentCacheService.sweepExpiredThrottled(namespace, searchResultCacheSweepIntervalSeconds)
    }

}

private class SearchPageBundle {
    public var archives: Array<Archive> = Array<Archive>()
    public var totalCount: Int64 = 0
    public var responseItemTypes: ArrayList<String> = ArrayList<String>()
    public var responseItemIds: ArrayList<String> = ArrayList<String>()
    public var archiveMap: HashMap<String, Archive> = HashMap<String, Archive>()
    public var tankoubonIdsList: ArrayList<String> = ArrayList<String>()
}

private class SearchPageRelatedData {
    public var archiveAssetsMap: HashMap<String, String> = HashMap<String, String>()
    public var tankoubonDataCache: HashMap<String, TankoubonAggregatedData> = HashMap<String, TankoubonAggregatedData>()
    public var tankFavoriteMap: HashMap<String, Bool> = HashMap<String, Bool>()
    public var tankFavoriteTimeMap: HashMap<String, Int64> = HashMap<String, Int64>()
    public var tankoubonArchivesCache: HashMap<String, Array<String>> = HashMap<String, Array<String>>()
}

private class UserSearchRelatedData {
    public var isNewMap: HashMap<Int64, Bool> = HashMap<Int64, Bool>()
    public var isFavoriteMap: HashMap<Int64, Bool> = HashMap<Int64, Bool>()
    public var favoriteTimeMap: HashMap<Int64, Int64> = HashMap<Int64, Int64>()
    public var progressMap: HashMap<Int64, Int32> = HashMap<Int64, Int32>()
    public var lastReadTimeMap: HashMap<Int64, Int64> = HashMap<Int64, Int64>()
}
