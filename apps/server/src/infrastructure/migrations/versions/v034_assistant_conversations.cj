package lanlu.infrastructure.migrations.versions

import csorm.*
import lanlu.infrastructure.migrations.*

/**
 * V034: AI 助手会话历史与消息持久化表。
 *
 * - assistant_conversations：每个用户的多轮会话，title 由首条用户消息自动生成；
 * - assistant_messages：会话内按 seq 递增的消息；assistant 消息的 status 为
 *   streaming / done / error，extra 保存 steps/attachments/choices/toolCalls/error 等 JSON，
 *   用于刷新后恢复流式过程与结果。
 */
public class V034_AssistantConversations <: Migration {
    public func version(): String {
        return "V034"
    }

    public func description(): String {
        return "Create assistant_conversations and assistant_messages tables"
    }

    public func up(db: Database): Bool {
        if (!MigrationHelpers.createTableIfNotExists(db, "assistant_conversations", """
            CREATE TABLE IF NOT EXISTS assistant_conversations (
                id VARCHAR(64) PRIMARY KEY,
                user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                title TEXT NOT NULL DEFAULT '',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            )
        """)) {
            return false
        }
        if (!MigrationHelpers.createIndexIfNotExists(
            db,
            "idx_assistant_conversations_user_updated",
            "assistant_conversations",
            "user_id, updated_at DESC"
        )) {
            return false
        }
        if (!MigrationHelpers.createTableIfNotExists(db, "assistant_messages", """
            CREATE TABLE IF NOT EXISTS assistant_messages (
                id VARCHAR(64) PRIMARY KEY,
                conversation_id VARCHAR(64) NOT NULL REFERENCES assistant_conversations(id) ON DELETE CASCADE,
                user_id BIGINT NOT NULL,
                seq BIGINT NOT NULL,
                role VARCHAR(16) NOT NULL,
                content TEXT NOT NULL DEFAULT '',
                status VARCHAR(16) NOT NULL DEFAULT 'done',
                extra TEXT NOT NULL DEFAULT '{}',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                UNIQUE (conversation_id, seq)
            )
        """)) {
            return false
        }
        if (!MigrationHelpers.createIndexIfNotExists(
            db,
            "idx_assistant_messages_conversation_seq",
            "assistant_messages",
            "conversation_id, seq"
        )) {
            return false
        }
        true
    }
}
