package lanlu.infrastructure.migrations.versions

import csorm.*
import lanlu.infrastructure.migrations.*

/**
 * V032: 在线源收藏（插件条目加入现有分类）持久化表。
 *
 * 设计：
 * - 每条在线源条目以 source_id（source:namespace:remote_id）唯一，归入一个现有分类；
 * - 与本地 archives 类似随分类展示，但不缓存远端页面实体，阅读时仍走在线源插件；
 * - 同一 source_id 再次添加时移动到新分类并刷新标题/封面等展示字段。
 */
public class V032_SourceLibraryItems <: Migration {
    public func version(): String {
        return "V032"
    }

    public func description(): String {
        return "Create source_library_items table for online source favorites organized by category"
    }

    public func up(db: Database): Bool {
        if (!MigrationHelpers.createTableIfNotExists(db, "source_library_items", """
            CREATE TABLE IF NOT EXISTS source_library_items (
                id BIGSERIAL PRIMARY KEY,
                source_id VARCHAR(1024) NOT NULL UNIQUE,
                source_namespace VARCHAR(128) NOT NULL,
                remote_id VARCHAR(768) NOT NULL,
                kind VARCHAR(32) NOT NULL DEFAULT 'archive',
                category_id BIGINT NOT NULL REFERENCES categories(id) ON DELETE CASCADE,
                title TEXT NOT NULL DEFAULT '',
                description TEXT NOT NULL DEFAULT '',
                tags TEXT NOT NULL DEFAULT '[]',
                cover TEXT NOT NULL DEFAULT '',
                page_count INTEGER NOT NULL DEFAULT 0,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )
        """)) {
            return false
        }

        if (!MigrationHelpers.createIndexIfNotExists(
            db,
            "idx_source_library_items_category_id",
            "source_library_items",
            "category_id"
        )) {
            return false
        }

        return true
    }
}
