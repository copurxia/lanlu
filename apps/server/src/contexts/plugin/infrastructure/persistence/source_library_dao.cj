package lanlu.contexts.plugin.infrastructure.persistence

import csorm.*
import std.collection.*
import stdx.log.*
import lanlu.shared.config.*
import lanlu.shared.utils.*

/**
 * 在线源条目加入分类后的持久化记录。
 */
public class SourceLibraryItem {
    public var id: Int64 = 0
    public var sourceId: String = ""
    public var sourceNamespace: String = ""
    public var remoteId: String = ""
    public var kind: String = "archive"
    public var categoryId: Int64 = 0
    public var title: String = ""
    public var description: String = ""
    public var tagsJson: String = "[]"
    public var cover: String = ""
    public var pageCount: Int64 = 0
    public var progress: Int64 = 0
    public var isNew: Bool = true
    public var isFavorite: Bool = false
    public var createdAt: String = ""
    public var updatedAt: String = ""
}

/**
 * source_library_items 数据访问。
 *
 * 列表查询通过 LEFT JOIN user_target_status / EXISTS user_target_favorites
 * 附带当前用户的阅读进度、新标记与收藏状态，避免前端逐条请求。
 */
public class SourceLibraryDao {
    private static let logger = getLogger("source_library_dao")

    private static let SELECT_WITH_STATE = """
        SELECT s.id, s.source_id, s.source_namespace, s.remote_id, s.kind, s.category_id,
               s.title, s.description, s.tags, s.cover, s.page_count, s.created_at, s.updated_at,
               COALESCE(uts.progress, 0) AS progress,
               COALESCE(uts.is_new, true) AS is_new,
               EXISTS (
                   SELECT 1 FROM user_target_favorites utf
                   WHERE utf.user_id = $1
                     AND utf.target_type = 'source_archive'
                     AND utf.target_id = s.source_id
               ) AS is_favorite
        FROM source_library_items s
        LEFT JOIN user_target_status uts
               ON uts.user_id = $1
              AND uts.target_type = 'source_archive'
              AND uts.target_id = s.source_id
    """

    private static func readRow(row: Row): SourceLibraryItem {
        let item = SourceLibraryItem()
        item.id = row.getOrNullInt64(0) ?? 0
        item.sourceId = row.getOrNullText(1) ?? ""
        item.sourceNamespace = row.getOrNullText(2) ?? ""
        item.remoteId = row.getOrNullText(3) ?? ""
        item.kind = row.getOrNullText(4) ?? "archive"
        item.categoryId = row.getOrNullInt64(5) ?? 0
        item.title = row.getOrNullText(6) ?? ""
        item.description = row.getOrNullText(7) ?? ""
        item.tagsJson = row.getOrNullText(8) ?? "[]"
        item.cover = row.getOrNullText(9) ?? ""
        item.pageCount = row.getOrNullInt64(10) ?? 0
        item.createdAt = row.getOrNullText(11) ?? ""
        item.updatedAt = row.getOrNullText(12) ?? ""
        item.progress = row.getOrNullInt64(13) ?? 0
        item.isNew = row.getOrNullBool(14) ?? true
        item.isFavorite = row.getOrNullBool(15) ?? false
        return item
    }

    public static func listAll(userId: Int64): Array<SourceLibraryItem> {
        let sql = SELECT_WITH_STATE + " ORDER BY s.created_at DESC, s.id DESC"
        let params: Array<Value> = [vint(userId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<SourceLibraryItem>(sql, params, { row => readRow(row) })
                } catch (e: Exception) {
                    logger.error("查询在线源收藏失败", ("error", e.message))
                    return Array<SourceLibraryItem>()
                }
            case None => return Array<SourceLibraryItem>()
        }
    }

    public static func listByCategory(categoryId: Int64, userId: Int64): Array<SourceLibraryItem> {
        let sql = SELECT_WITH_STATE + " WHERE s.category_id = $2 ORDER BY s.created_at DESC, s.id DESC"
        let params: Array<Value> = [vint(userId), vint(categoryId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.raw<SourceLibraryItem>(sql, params, { row => readRow(row) })
                } catch (e: Exception) {
                    logger.error("按分类查询在线源收藏失败", ("error", e.message))
                    return Array<SourceLibraryItem>()
                }
            case None => return Array<SourceLibraryItem>()
        }
    }

    public static func getBySourceId(sourceId: String, userId: Int64): Option<SourceLibraryItem> {
        let sql = SELECT_WITH_STATE + " WHERE s.source_id = $2 LIMIT 1"
        let params: Array<Value> = [vint(userId), vtext(sourceId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.rawOne<SourceLibraryItem>(sql, params, { row => readRow(row) })
                } catch (e: Exception) {
                    logger.error("查询在线源收藏条目失败", ("error", e.message))
                    return None
                }
            case None => return None
        }
    }

    public static func getCoverBySourceId(sourceId: String): String {
        let sql = "SELECT cover FROM source_library_items WHERE source_id = $1 LIMIT 1"
        let params: Array<Value> = [vtext(sourceId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.rawOne<String>(sql, params, { row => row.getOrNullText(0) ?? "" }) ?? ""
                } catch (_: Exception) {
                    return ""
                }
            case None => return ""
        }
    }

    public static func upsert(item: SourceLibraryItem): Bool {
        let params: Array<Value> = [
            vtext(item.sourceId),
            vtext(item.sourceNamespace),
            vtext(item.remoteId),
            vtext(item.kind),
            vint(item.categoryId),
            vtext(item.title),
            vtext(item.description),
            vtext(item.tagsJson),
            vtext(item.cover),
            vint(item.pageCount)
        ]
        let sql = """
            INSERT INTO source_library_items (
                source_id, source_namespace, remote_id, kind, category_id,
                title, description, tags, cover, page_count, created_at, updated_at
            )
            VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
            ON CONFLICT (source_id) DO UPDATE SET
                source_namespace = EXCLUDED.source_namespace,
                remote_id = EXCLUDED.remote_id,
                kind = EXCLUDED.kind,
                category_id = EXCLUDED.category_id,
                title = EXCLUDED.title,
                description = EXCLUDED.description,
                tags = EXCLUDED.tags,
                cover = EXCLUDED.cover,
                page_count = EXCLUDED.page_count,
                updated_at = CURRENT_TIMESTAMP
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let affected = db.execRaw(sql, params)
                    return affected > 0
                } catch (e: Exception) {
                    logger.error("保存在线源收藏失败", ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法连接到数据库")
                return false
        }
    }

    public static func remove(sourceId: String): Bool {
        let sql = "DELETE FROM source_library_items WHERE source_id = $1"
        let params: Array<Value> = [vtext(sourceId)]
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    db.execRaw(sql, params)
                    return true
                } catch (e: Exception) {
                    logger.error("删除在线源收藏失败", ("error", e.message))
                    return false
                }
            case None =>
                logger.error("无法连接到数据库")
                return false
        }
    }
}
