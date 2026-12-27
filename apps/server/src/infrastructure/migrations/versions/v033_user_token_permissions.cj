package lanlu.infrastructure.migrations.versions

import csorm.*
import lanlu.infrastructure.migrations.*

/**
 * V033: user_tokens 增加权限列。
 *
 * 历史令牌默认 "*"（不受限，保持兼容）；新建 API 令牌默认写入全部权限键，
 * 用户可通过令牌管理界面/接口调整具体权限。AI 使用同一套 API token 鉴权。
 */
public class V033_UserTokenPermissions <: Migration {
    public func version(): String {
        return "V033"
    }

    public func description(): String {
        return "Add permissions column to user tokens"
    }

    public func up(db: Database): Bool {
        if (!MigrationHelpers.tableExists(db, "user_tokens")) {
            return true
        }
        MigrationHelpers.addColumnIfNotExists(db, "user_tokens", "permissions", "TEXT NOT NULL DEFAULT '*'")
        return true
    }
}
