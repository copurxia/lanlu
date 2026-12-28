package lanlu.infrastructure.migrations.bootstrap

import std.sync.Mutex
import lanlu.infrastructure.migrations.*
import lanlu.infrastructure.migrations.versions.*
import lanlu.infrastructure.migrations.extensions.*

/**
 * 迁移注册的单一入口（issue #25）。
 *
 * main() 与测试基座（`bootstrapForTest`）都调用 `registerAll()`，避免两处清单漂移。
 * 注册表本身按 version 去重，`registered` 标志只是避免重复遍历。
 */
public class MigrationBootstrap {
    private static let mutex = Mutex()
    private static var registered = false

    public static func registerAll(): Unit {
        mutex.lock()
        try {
            if (registered) {
                return
            }
            MigrationRegistry.register(V001_InitialSchema())
            MigrationRegistry.register(V002_TankoubonMetadataAndAutocreate())
            MigrationRegistry.register(V003_CategoryCoverAssetId())
            MigrationRegistry.register(V004_TankoubonCoverAssetGuard())
            MigrationRegistry.register(V005_ArchivesWithTagsCoverAsset())
            MigrationRegistry.register(V007_TankoubonArchivesOrderIndex())
            MigrationRegistry.register(V008_ArchivesCategoryPathFilenameIndex())
            MigrationRegistry.register(V009_ArchivePageMetadata())
            MigrationRegistry.register(V010_ArchiveTankoubonAssetsJson())
            MigrationRegistry.register(V011_UnifiedMetadataStore())
            MigrationRegistry.register(V012_CanonicalMetadataCleanup())
            MigrationRegistry.register(V013_MetadataTimeSemanticsUnification())
            MigrationRegistry.register(V014_BackfillTagDictionaryFromMetadataTags())
            MigrationRegistry.register(V015_RecommendationTracking())
            MigrationRegistry.register(V016_DropTaskGroupKv())
            MigrationRegistry.register(V017_TaskpoolStateModel())
            MigrationRegistry.register(V018_PageMetadataAttachments())
            MigrationRegistry.register(V019_UserWebauthnCredentials())
            MigrationRegistry.register(V020_UserTotpCredentials())
            MigrationRegistry.register(V021_UserTokensSecurityMetadata())
            MigrationRegistry.register(V022_UserPasswordHashArgon2id())
            MigrationRegistry.register(V023_PluginHooksReplaceLoginFrom())
            MigrationRegistry.register(V024_SearchAndRecommendationHotPathIndexes())
            MigrationRegistry.register(V025_UserTargetState())
            MigrationRegistry.register(V026_AddSourceIdRegexToPlugins())
            MigrationRegistry.register(V027_DropUserTankoubonFavorites())
            MigrationRegistry.register(V028_UserTokensTimestamptz())
            MigrationRegistry.register(V029_SearchDocIndex())
            MigrationRegistry.register(V030_JsonbColumns())
            MigrationRegistry.register(V031_TaskLeaseAndRetry())
            MigrationRegistry.register(V032_SourceLibraryItems())
            MigrationRegistry.register(V033_UserTokenPermissions())
            MigrationRegistry.register(V034_AssistantConversations())
            ExtensionMigrationRegistry.register(X013_PgTrgmCurrentState())
            ExtensionMigrationRegistry.register(X013_UnaccentCurrentState())
            registered = true
        } finally {
            mutex.unlock()
        }
    }
}
