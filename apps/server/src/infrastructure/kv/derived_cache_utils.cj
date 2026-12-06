package lanlu.infrastructure.kv

import std.collection.*

/**
 * Shared namespace/version helpers for derived-data caches backed by PersistentCacheService.
 *
 * Keep this in infrastructure.kv so DAOs can reuse invalidation helpers without
 * pulling kv dependencies into shared.utils and creating package cycles.
 */
public class DerivedCacheUtils {
    private static let tagTranslationSearchNamespace = "tag_translation_search"
    private static let tankoubonAggregatedPayloadNamespace = "tankoubon_aggregated_metadata"
    private static let tankoubonAggregatedContentNamespace = "tankoubon_aggregated_metadata_content"
    private static let tankoubonAggregatedUserNamespacePrefix = "tankoubon_aggregated_metadata_user"
    private static let tankoubonChildrenPayloadNamespace = "tankoubon_children_cache"
    private static let tankoubonChildrenNamespace = "tankoubon_children"
    private static let archiveAssetsRawPayloadNamespace = "archive_assets_raw_cache"
    private static let archiveAssetsRawNamespace = "archive_assets_raw"
    private static let archiveBasePathPayloadNamespace = "archive_base_path_cache"
    private static let archiveBasePathNamespace = "archive_base_path"
    private static let tagTranslationsMapPayloadNamespace = "tag_translations_map_cache"
    private static let tagTranslationsMapNamespace = "tag_translations_map"
    private static let tagCloudPayloadNamespace = "tag_cloud_cache"
    private static let tagCloudNamespace = "tag_cloud"
    private static let searchResultPayloadNamespace = "search_result_cache"
    private static let searchResultNamespace = "search_result"
    // 收藏状态版本：合集列表的序列化片段缓存需要它（收藏变更不影响聚合元数据版本）。
    private static let userFavoriteNamespace = "user_favorite"
    private static let tankoubonListResultNamespace = "tankoubon_list_result"

    public static func normalizeUniqueIds(ids: Array<String>): Array<String> {
        let deduped = ArrayList<String>()
        let seen = HashMap<String, Bool>()
        for (rawId in ids) {
            let id = rawId.trimAscii()
            if (id.size == 0) {
                continue
            }
            match (seen.get(id)) {
                case Some(_) => ()
                case None =>
                    seen[id] = true
                    deduped.add(id)
            }
        }
        return deduped.toArray()
    }

    public static func getTagTranslationSearchNamespace(): String {
        return tagTranslationSearchNamespace
    }

    public static func getTagTranslationSearchVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(tagTranslationSearchNamespace)
    }

    public static func bumpTagTranslationSearchVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(tagTranslationSearchNamespace)
    }

    public static func getTankoubonAggregatedPayloadNamespace(): String {
        return tankoubonAggregatedPayloadNamespace
    }

    public static func getTankoubonAggregatedContentVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(tankoubonAggregatedContentNamespace)
    }

    public static func bumpTankoubonAggregatedContentVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(tankoubonAggregatedContentNamespace)
    }

    public static func getTankoubonAggregatedUserVersion(userId: Int64): Int64 {
        return PersistentCacheService.getNamespaceVersion(buildTankoubonAggregatedUserNamespace(userId))
    }

    public static func bumpTankoubonAggregatedUserVersion(userId: Int64, reason: String): Int64 {
        if (userId <= 0) {
            return 1
        }
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(buildTankoubonAggregatedUserNamespace(userId))
    }

    public static func getTankoubonChildrenVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(tankoubonChildrenNamespace)
    }

    public static func getTankoubonChildrenPayloadNamespace(): String {
        return tankoubonChildrenPayloadNamespace
    }

    public static func bumpTankoubonChildrenVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(tankoubonChildrenNamespace)
    }

    /**
     * 收藏状态版本（全局）。收藏变更不影响聚合元数据/children 版本，但合集列表响应里的
     * isfavorite 会变，因此序列化片段缓存必须把它纳入 key。
     */
    public static func getUserFavoriteVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(userFavoriteNamespace)
    }

    public static func bumpUserFavoriteVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(userFavoriteNamespace)
    }

    /** 合集列表「整段 result 数组 JSON」的缓存命名空间。 */
    public static func getTankoubonListResultNamespace(): String {
        return tankoubonListResultNamespace
    }

    public static func getArchiveAssetsRawVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(archiveAssetsRawNamespace)
    }

    public static func getArchiveAssetsRawPayloadNamespace(): String {
        return archiveAssetsRawPayloadNamespace
    }

    public static func bumpArchiveAssetsRawVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(archiveAssetsRawNamespace)
    }

    public static func getArchiveBasePathVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(archiveBasePathNamespace)
    }

    public static func getArchiveBasePathPayloadNamespace(): String {
        return archiveBasePathPayloadNamespace
    }

    public static func bumpArchiveBasePathVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(archiveBasePathNamespace)
    }

    public static func getTagTranslationsMapPayloadNamespace(): String {
        return tagTranslationsMapPayloadNamespace
    }

    public static func getTagTranslationsMapVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(tagTranslationsMapNamespace)
    }

    public static func bumpTagTranslationsMapVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(tagTranslationsMapNamespace)
    }

    public static func getTagCloudPayloadNamespace(): String {
        return tagCloudPayloadNamespace
    }

    public static func getTagCloudVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(tagCloudNamespace)
    }

    public static func bumpTagCloudVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(tagCloudNamespace)
    }

    public static func getSearchResultPayloadNamespace(): String {
        return searchResultPayloadNamespace
    }

    public static func getSearchResultVersion(): Int64 {
        return PersistentCacheService.getNamespaceVersion(searchResultNamespace)
    }

    public static func bumpSearchResultVersion(reason: String): Int64 {
        let _ = reason
        return PersistentCacheService.bumpNamespaceVersion(searchResultNamespace)
    }

    private static func buildTankoubonAggregatedUserNamespace(userId: Int64): String {
        return "${tankoubonAggregatedUserNamespacePrefix}:${userId.toString()}"
    }
}
