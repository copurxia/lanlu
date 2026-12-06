package lanlu.contexts.tankoubon.domain
import lanlu.contexts.tankoubon.infrastructure.persistence.*
import lanlu.contexts.user.infrastructure.persistence.UserTankoubonFavoriteDao
import lanlu.infrastructure.kv.{DerivedCacheUtils, PersistentCacheService}
import std.collection.*
import std.io.{ByteBuffer, readToEnd}
import stdx.encoding.json.stream.*

/**
 * 单行本数据模型
 */
public class Tankoubon {
    public var id: String
    public var name: String
    public var summary: String
    public var tags: String
    public var archives: Array<String>
    public var cover_asset_id: Int64 = 0
    public var assets_raw: String = "{}"
    public var release_at: String = ""
    public var created_at: String = ""
    public var updated_at: String = ""

    // 聚合字段（用于搜索结果显示）
    public var pagecount: Int32 = 0
    public var progress: Int32 = 0
    public var last_read_time: Int64 = 0
    public var isnew: Bool = false
    public var archive_count: Int32 = 0
    public var isfavorite: Bool = false

    public init(id: String, name: String, summary: String, tags: String, archives: Array<String>) {
        this.id = id
        this.name = name
        this.summary = summary
        this.tags = tags
        this.archives = archives
    }

    /**
     * 转换为JSON字符串
     */
    public func writeJson(w: JsonWriter): Unit {
        let rawAssets = assets_raw.trimAscii()
        let normalizedAssets = if (rawAssets.size > 0) { rawAssets } else { "{}" }
        w.startObject()
        w.writeName("tankoubon_id").writeValue(id)
        w.writeName("title").writeValue(name)
        w.writeName("description").writeValue(summary)
        w.writeName("tags").writeValue(tags)
        w.writeName("assets").jsonValue(normalizedAssets)
        w.writeName("children")
        w.startArray()
        for (archive in archives) {
            w.writeValue(archive)
        }
        w.endArray()
        w.writeName("archive_count").writeValue(archive_count)
        w.writeName("pagecount").writeValue(pagecount)
        w.writeName("progress").writeValue(progress)
        w.writeName("lastreadtime").writeValue(last_read_time)
        w.writeName("release_at").writeValue(release_at)
        w.writeName("created_at").writeValue(created_at)
        w.writeName("updated_at").writeValue(updated_at)
        w.writeName("isnew").writeValue(isnew)
        w.writeName("isfavorite").writeValue(isfavorite)
        w.endObject()
    }

    public func toJson(): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        writeJson(w)
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    /**
     * 转换为带聚合数据的JSON字符串（用于搜索结果）
     */
    public func toAggregatedJson(): String {
        let rawAssets = assets_raw.trimAscii()
        let normalizedAssets = if (rawAssets.size > 0) { rawAssets } else { "{}" }
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("tankoubon_id").writeValue(id)
        w.writeName("title").writeValue(name)
        w.writeName("description").writeValue(summary)
        w.writeName("tags").writeValue(tags)
        w.writeName("assets").jsonValue(normalizedAssets)
        w.writeName("children")
        w.startArray()
        for (archive in archives) {
            w.writeValue(archive)
        }
        w.endArray()
        w.writeName("pagecount").writeValue(pagecount)
        w.writeName("progress").writeValue(progress)
        w.writeName("lastreadtime").writeValue(last_read_time)
        w.writeName("release_at").writeValue(release_at)
        w.writeName("created_at").writeValue(created_at)
        w.writeName("updated_at").writeValue(updated_at)
        w.writeName("isnew").writeValue(isnew)
        w.writeName("archive_count").writeValue(archive_count)
        w.writeName("isfavorite").writeValue(isfavorite)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }
}

/**
 * 单行本数据访问层
 */
public class TankoubonModel {
    private static let listResultCacheTtlSeconds: Int64 = 24 * 60 * 60

    /**
     * 获取所有单行本（带聚合 tags/progress 等），用于列表展示。
     * 批量路径：基础行 + 批量聚合元数据（RocksDB 缓存）+ 批量 children + 批量收藏状态，
     * 每请求 SQL 条数恒定（≤5 条），替代旧版每合集 4+ 条的 N+1 逐条查询。
     */
    public static func getAllTankoubonsWithUser(userId: Int64): Array<Tankoubon> {
        let daoData = TankoubonDao.getAllTankoubons(includeArchives: false)
        if (daoData.size == 0) {
            return []
        }
        return assembleTankoubonList(daoData, userId)
    }

    /**
     * 列表接口专用的「完整响应体 JSON」版本：命中缓存时跳过对象装配与 JSON 序列化。
     *
     * 背景（本地压测）：GET /api/tankoubons 在 2,319 个合集下每请求约 119ms CPU，其中
     * 4,638 次 KV 点查只占约 21ms，其余是对象装配 + 1.16MB 响应的序列化。
     *
     * 缓存粒度是**完整响应体**（含 filtered/result/total/next_cursor 外层），而不是
     * 单纯的 result 数组：命中时外层包装也省掉，控制器直接 ctx.json(response) 即可。
     *
     * value 走字节通道（PersistentCacheService.getBytes/setBytes）：JSON TTL 包装会把
     * 1.16MB value 转义存储，实测读一次分配 7.9MB / 16ms、写一次 6.6MB / 7ms；二进制
     * TTL 头只需一次整份拷贝。
     *
     * 失效维度（与既有缓存同源，不新增表结构）：
     * - contentVersion：合集/子归档元数据变化；
     * - userVersion：该用户的阅读进度 / isNew 变化；
     * - childrenVersion：合集成员变化；
     * - favoriteVersion：收藏变化（此前收藏变更不 bump 任何版本，已在写路径补齐）；
     * - 行集指纹：行数 + 有序 tankoubon_id 哈希，防止行集变化但版本未变时命中旧数组；
     * - 数据指纹（双保险）：直接从数据侧聚合合集标题/简介/发布时间/更新时间与全部标签，
     *   任何写路径漏 bump 都不会返回陈旧数据；指纹不可用（DB 异常）时直接绕过缓存。
     *
     * 存储上界：每个用户只保留一个条目（写入前按指针删除旧键），避免版本频繁 bump 时堆积。
     */
    public static func getAllTankoubonResponseJson(userId: Int64): (String, Int64) {
        let daoData = TankoubonDao.getAllTankoubons(includeArchives: false)
        if (daoData.size == 0) {
            return (buildEmptyResponseJson(), 0)
        }

        let dataFingerprint = TankoubonDao.getListCacheFingerprint()
        let cacheNamespace = DerivedCacheUtils.getTankoubonListResultNamespace()
        let pointerKey = "current:u${userId.toString()}"
        let cacheKey = if (dataFingerprint.size > 0) {
            buildListResultCacheKey(userId, daoData, dataFingerprint)
        } else {
            ""
        }

        if (cacheKey.size > 0) {
            match (PersistentCacheService.getBytes(cacheNamespace, cacheKey)) {
                case Some(payload) =>
                    if (payload.size > 0) {
                        try {
                            return (String.fromUtf8(payload), daoData.size)
                        } catch (_: Exception) {
                            // 缓存字节不是合法 UTF-8：当作未命中，走重建。
                        }
                    }
                case None => ()
            }
        }

        let tankoubons = assembleTankoubonList(daoData, userId)
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("filtered").writeValue(daoData.size)
        w.writeName("result")
        w.startArray()
        for (i in 0..tankoubons.size) {
            tankoubons[i].writeJson(w)
        }
        w.endArray()
        w.writeName("total").writeValue(daoData.size)
        w.writeName("next_cursor").writeValue("")
        w.endObject()
        w.flush()
        let bytes = readToEnd(out)

        if (cacheKey.size > 0) {
            // 先回收该用户上一版条目，再写入新条目：每个用户最多保留一个 1.16MB 级条目。
            match (PersistentCacheService.get(cacheNamespace, pointerKey)) {
                case Some(previousKey) =>
                    if (previousKey != cacheKey) {
                        let _ = PersistentCacheService.delete(cacheNamespace, previousKey)
                    }
                case None => ()
            }
            let _ = PersistentCacheService.setBytes(cacheNamespace, cacheKey, bytes, listResultCacheTtlSeconds)
            let _ = PersistentCacheService.set(cacheNamespace, pointerKey, cacheKey, listResultCacheTtlSeconds)
        }

        return (String.fromUtf8(bytes), daoData.size)
    }

    /** 空列表响应体：与控制器原有的 JsonWriter 输出逐字节一致。 */
    private static func buildEmptyResponseJson(): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("filtered").writeValue(0)
        w.writeName("result")
        w.startArray()
        w.endArray()
        w.writeName("total").writeValue(0)
        w.writeName("next_cursor").writeValue("")
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    private static func buildListResultCacheKey(userId: Int64, daoData: Array<TankoubonData>,
        dataFingerprint: String): String {
        let fingerprint = StringBuilder()
        for (i in 0..daoData.size) {
            fingerprint.append(daoData[i].tankoubon_id)
            fingerprint.append(",")
        }
        // :r2 标识「缓存的是完整响应体」。旧条目存的是裸 result 数组，必须避免被读到。
        return "cv${DerivedCacheUtils.getTankoubonAggregatedContentVersion().toString()}" +
            ":uv${DerivedCacheUtils.getTankoubonAggregatedUserVersion(userId).toString()}" +
            ":chv${DerivedCacheUtils.getTankoubonChildrenVersion().toString()}" +
            ":fv${DerivedCacheUtils.getUserFavoriteVersion().toString()}" +
            ":u${userId.toString()}:n${daoData.size.toString()}:h${fingerprint.toString().hashCode().toString()}" +
            ":d${dataFingerprint.hashCode().toString()}:r2"
    }

    /**
     * keyset（游标）分页获取合集列表（带聚合元数据）。
     * 游标基于 tankoubons.id（BIGSERIAL 确定序），返回 (列表, 总数, 下一页游标 id)。
     * 游标为 0 表示无下一页。基础行/聚合/children/收藏全部走批量路径，SQL 条数恒定。
     */
    public static func getTankoubonsKeysetWithUser(userId: Int64, limit: Int32, cursorId: Int64, ascending: Bool): (Array<Tankoubon>, Int64, Int64) {
        let cappedLimit = if (limit <= 0) { 20i32 } else if (limit > 500) { 500i32 } else { limit }
        let daoData = TankoubonDao.getTankoubonsKeysetPage(cappedLimit, ascending, cursorId)
        let total = TankoubonDao.countTankoubons()
        if (daoData.size == 0) {
            return ([], total, 0)
        }
        let tankoubons = assembleTankoubonList(daoData, userId)
        // 满页才产出下一页游标
        var nextCursorId: Int64 = 0
        if (daoData.size == Int64(cappedLimit)) {
            nextCursorId = daoData[daoData.size - 1].id
        }
        return (tankoubons, total, nextCursorId)
    }

    /** 批量装配：基础行 + 批量聚合元数据（RocksDB 缓存）+ 批量 children + 批量收藏状态。 */
    private static func assembleTankoubonList(daoData: Array<TankoubonData>, userId: Int64): Array<Tankoubon> {
        var ids = ArrayList<String>()
        for (data in daoData) {
            ids.add(data.tankoubon_id)
        }
        let idArray = ids.toArray()

        let aggMap = TankoubonDao.getBatchAggregatedMetadata(idArray, userId)
        let childrenMap = TankoubonDao.getBatchArchivesInTankoubon(idArray)
        var favoriteMap = HashMap<String, Bool>()
        if (userId > 0) {
            favoriteMap = UserTankoubonFavoriteDao.getBatchFavoriteStatus(userId, idArray)
        }

        var tankoubons: ArrayList<Tankoubon> = ArrayList<Tankoubon>()
        for (data in daoData) {
            let t = Tankoubon(data.tankoubon_id, data.name, data.summary, "", data.archives)
            t.cover_asset_id = data.cover_asset_id
            t.assets_raw = data.assets_raw
            t.release_at = data.release_at
            t.created_at = data.created_at
            t.updated_at = data.updated_at

            // 聚合元数据：无子档案的空合集批量 SQL 不产生行（与旧 getAggregatedMetadata 的
            // JOIN 语义一致），此时保留基础字段，仅补 children 与收藏状态。
            match (aggMap.get(data.tankoubon_id)) {
                case Some(agg) =>
                    if (agg.tags.size > 0) {
                        t.tags = agg.tags
                    }
                    if (agg.cover_asset_id > 0) {
                        t.cover_asset_id = agg.cover_asset_id
                    }
                    t.assets_raw = agg.assets_raw
                    if (agg.release_at.size > 0) {
                        t.release_at = agg.release_at
                    }
                    if (agg.created_at.size > 0) {
                        t.created_at = agg.created_at
                    }
                    if (agg.updated_at.size > 0) {
                        t.updated_at = agg.updated_at
                    }
                    t.pagecount = agg.pagecount
                    t.archive_count = agg.archive_count
                    t.progress = agg.progress
                    t.last_read_time = agg.last_read_time
                    t.isnew = agg.isnew
                case None => ()
            }

            match (childrenMap.get(data.tankoubon_id)) {
                case Some(children) =>
                    if (children.size > 0) {
                        t.archives = children
                    }
                case None => ()
            }

            if (userId > 0) {
                match (favoriteMap.get(data.tankoubon_id)) {
                    case Some(isFav) => t.isfavorite = isFav
                    case None => ()
                }
            }
            tankoubons.add(t)
        }
        return tankoubons.toArray()
    }

    /**
     * 根据ID获取单行本
     */
    public static func getTankoubonById(id: String): Tankoubon {
        match (TankoubonDao.getTankoubonById(id)) {
            case Some(data) => return buildTankoubonFromData(data)
            case None => return Tankoubon("", "", "", "", [])
        }
    }

    public static func getTankoubonByIdWithUser(id: String, userId: Int64): Tankoubon {
        match (TankoubonDao.getTankoubonById(id)) {
            case Some(data) =>
                let tankoubon = buildTankoubonFromData(data)
                applyAggregatedMetadata(tankoubon, userId)
                return tankoubon
            case None => return Tankoubon("", "", "", "", [])
        }
    }

    /**
     * 获取某个归档所属的所有Tankoubon（包含archives列表）
     */
    public static func getTankoubonsForArchive(archiveArcid: String): Array<Tankoubon> {
        let ids = TankoubonDao.getTankoubonsForArchive(archiveArcid)
        if (ids.size == 0) { return [] }

        var list: ArrayList<Tankoubon> = ArrayList<Tankoubon>()
        for (id in ids) {
            let tank = getTankoubonById(id)
            if (tank.id.size > 0) {
                list.add(tank)
            }
        }
        return list.toArray()
    }

    public static func getTankoubonsForArchiveWithUser(archiveArcid: String, userId: Int64): Array<Tankoubon> {
        let ids = TankoubonDao.getTankoubonsForArchive(archiveArcid)
        if (ids.size == 0) { return [] }

        var list: ArrayList<Tankoubon> = ArrayList<Tankoubon>()
        for (id in ids) {
            let tank = getTankoubonByIdWithUser(id, userId)
            if (tank.id.size > 0) {
                list.add(tank)
            }
        }
        return list.toArray()
    }

    private static func buildTankoubonFromData(data: TankoubonData): Tankoubon {
        let tankoubon = Tankoubon(data.tankoubon_id, data.name, data.summary, "", data.archives)
        tankoubon.cover_asset_id = data.cover_asset_id
        tankoubon.assets_raw = data.assets_raw
        tankoubon.release_at = data.release_at
        tankoubon.created_at = data.created_at
        tankoubon.updated_at = data.updated_at
        let (archiveCount, totalPages) = TankoubonDao.getTankoubonArchiveStats(data.tankoubon_id)
        tankoubon.archive_count = archiveCount
        tankoubon.pagecount = totalPages
        return tankoubon
    }

    private static func applyAggregatedMetadata(tankoubon: Tankoubon, userId: Int64): Unit {
        match (TankoubonDao.getAggregatedMetadata(tankoubon.id, userId)) {
            case Some(agg) =>
                if (agg.tags.size > 0) {
                    tankoubon.tags = agg.tags
                }
                if (agg.cover_asset_id > 0) {
                    tankoubon.cover_asset_id = agg.cover_asset_id
                }
                tankoubon.assets_raw = agg.assets_raw
                if (agg.release_at.size > 0) {
                    tankoubon.release_at = agg.release_at
                }
                if (agg.created_at.size > 0) {
                    tankoubon.created_at = agg.created_at
                }
                if (agg.updated_at.size > 0) {
                    tankoubon.updated_at = agg.updated_at
                }
                tankoubon.pagecount = agg.pagecount
                tankoubon.archive_count = agg.archive_count
                tankoubon.progress = agg.progress
                tankoubon.last_read_time = agg.last_read_time
                tankoubon.isnew = agg.isnew
            case None => ()
        }
        // 收藏状态：合集下任一子 archive 被收藏即为 true
        if (userId > 0) {
            tankoubon.isfavorite = UserTankoubonFavoriteDao.isFavorite(userId, tankoubon.id)
        }
    }

    /**
     * 获取带聚合元数据的单行本（用于搜索结果）
     */
    public static func getTankoubonWithAggregatedMetadata(id: String, userId: Int64): Tankoubon {
        let aggDataOpt = TankoubonDao.getAggregatedMetadata(id, userId)
        match (aggDataOpt) {
            case Some(aggData) =>
                let tankoubon = Tankoubon(aggData.tankoubon_id, aggData.name, aggData.summary, aggData.tags, [])
                tankoubon.cover_asset_id = aggData.cover_asset_id
                tankoubon.assets_raw = aggData.assets_raw
                tankoubon.release_at = aggData.release_at
                tankoubon.created_at = aggData.created_at
                tankoubon.updated_at = aggData.updated_at
                tankoubon.pagecount = aggData.pagecount
                tankoubon.progress = aggData.progress
                tankoubon.last_read_time = aggData.last_read_time
                tankoubon.isnew = aggData.isnew
                tankoubon.archive_count = aggData.archive_count
                return tankoubon
            case None =>
                return Tankoubon("", "", "", "", [])
        }
    }

    /**
     * 创建新单行本
     */
    public static func createTankoubon(name: String): Tankoubon {
        let newId = TankoubonDao.createTankoubon(name)
        if (newId != "") {
            return Tankoubon(newId, name, "", "", [])
        }
        return Tankoubon("", "", "", "", [])
    }

}
