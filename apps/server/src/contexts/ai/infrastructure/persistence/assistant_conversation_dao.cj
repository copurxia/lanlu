package lanlu.contexts.ai.infrastructure.persistence

import csorm.*
import std.collection.*
import stdx.log.*
import lanlu.shared.config.*
import lanlu.shared.utils.*

/**
 * 助手会话摘要（列表/详情共用）。
 */
public class AssistantConversation {
    public var id: String = ""
    public var userId: Int64 = 0
    public var title: String = ""
    public var createdAt: String = ""
    public var updatedAt: String = ""
    public var messageCount: Int64 = 0
}

/**
 * 持久化的助手消息：extraJson 保存 steps/attachments/choices/toolCalls/error 等 JSON。
 */
public class AssistantStoredMessage {
    public var id: String = ""
    public var conversationId: String = ""
    public var userId: Int64 = 0
    public var seq: Int64 = 0
    public var role: String = ""
    public var content: String = ""
    public var status: String = "done"
    public var extraJson: String = "{}"
    public var createdAt: String = ""
    public var updatedAt: String = ""
}

/**
 * AI 助手会话与消息 DAO。
 * 所有查询都按 user_id 隔离，避免跨用户读取/删除会话。
 */
public class AssistantConversationDao {
    private static let logger = getLogger("assistant_conversation_dao")

    private static func readConversation(row: Row, includeCount: Bool): AssistantConversation {
        let item = AssistantConversation()
        item.id = row.getOrNullText(0) ?? ""
        item.userId = row.getOrNullInt64(1) ?? 0
        item.title = row.getOrNullText(2) ?? ""
        item.createdAt = row.getOrNullText(3) ?? ""
        item.updatedAt = row.getOrNullText(4) ?? ""
        if (includeCount) {
            item.messageCount = row.getOrNullInt64(5) ?? 0
        }
        item
    }

    private static func readMessage(row: Row): AssistantStoredMessage {
        let item = AssistantStoredMessage()
        item.id = row.getOrNullText(0) ?? ""
        item.conversationId = row.getOrNullText(1) ?? ""
        item.userId = row.getOrNullInt64(2) ?? 0
        item.seq = row.getOrNullInt64(3) ?? 0
        item.role = row.getOrNullText(4) ?? ""
        item.content = row.getOrNullText(5) ?? ""
        item.status = row.getOrNullText(6) ?? "done"
        item.extraJson = row.getOrNullText(7) ?? "{}"
        item.createdAt = row.getOrNullText(8) ?? ""
        item.updatedAt = row.getOrNullText(9) ?? ""
        item
    }

    public static func createConversation(userId: Int64, title: String): Option<String> {
        if (userId <= 0) {
            return None
        }
        let id = "conv-" + AuthUtils.generateTokenHex(bytesLen: 12)
        let sql = "INSERT INTO assistant_conversations (id, user_id, title) VALUES ($1, $2, $3)"
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    db.execRaw(sql, [vtext(id), vint(userId), vtext(title)])
                    return Some(id)
                } catch (e: Exception) {
                    logger.error("创建助手会话失败", ("error", e.message))
                    return None
                }
            case None => return None
        }
    }

    public static func listConversations(userId: Int64, limit: Int64): ArrayList<AssistantConversation> {
        let out = ArrayList<AssistantConversation>()
        if (userId <= 0) {
            return out
        }
        let safeLimit = if (limit <= 0 || limit > 100) {
            30
        } else {
            limit
        }
        let sql = """
            SELECT c.id, c.user_id, c.title, c.created_at::text, c.updated_at::text,
                   COALESCE((SELECT COUNT(*) FROM assistant_messages m WHERE m.conversation_id = c.id), 0)
            FROM assistant_conversations c
            WHERE c.user_id = $1
            ORDER BY c.updated_at DESC, c.created_at DESC
            LIMIT $2
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<AssistantConversation>(sql, [vint(userId), vint(safeLimit)], { row => readConversation(row, true) })
                    let result = ArrayList<AssistantConversation>()
                    for (row in rows) {
                        result.add(row)
                    }
                    return result
                } catch (e: Exception) {
                    logger.error("查询助手会话列表失败", ("error", e.message))
                    return out
                }
            case None => return out
        }
    }

    public static func getConversation(id: String, userId: Int64): Option<AssistantConversation> {
        if (id.size == 0 || userId <= 0) {
            return None
        }
        let sql = """
            SELECT c.id, c.user_id, c.title, c.created_at::text, c.updated_at::text,
                   COALESCE((SELECT COUNT(*) FROM assistant_messages m WHERE m.conversation_id = c.id), 0)
            FROM assistant_conversations c
            WHERE c.id = $1 AND c.user_id = $2
            LIMIT 1
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.rawOne<AssistantConversation>(sql, [vtext(id), vint(userId)], { row => readConversation(row, true) })
                } catch (e: Exception) {
                    logger.error("查询助手会话失败", ("error", e.message))
                    return None
                }
            case None => return None
        }
    }

    public static func touchConversation(id: String, userId: Int64): Bool {
        let sql = "UPDATE assistant_conversations SET updated_at = CURRENT_TIMESTAMP WHERE id = $1 AND user_id = $2"
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.execRaw(sql, [vtext(id), vint(userId)]) > 0
                } catch (e: Exception) {
                    logger.error("更新助手会话时间失败", ("error", e.message))
                    return false
                }
            case None => return false
        }
    }

    public static func deleteConversation(id: String, userId: Int64): Bool {
        if (id.size == 0 || userId <= 0) {
            return false
        }
        let sql = "DELETE FROM assistant_conversations WHERE id = $1 AND user_id = $2"
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.execRaw(sql, [vtext(id), vint(userId)]) > 0
                } catch (e: Exception) {
                    logger.error("删除助手会话失败", ("error", e.message))
                    return false
                }
            case None => return false
        }
    }

    public static func appendMessage(
        conversationId: String,
        userId: Int64,
        role: String,
        content: String,
        status: String,
        extraJson: String
    ): Option<AssistantStoredMessage> {
        if (conversationId.size == 0 || userId <= 0 || role.size == 0) {
            return None
        }
        let safeExtra = if (extraJson.trimAscii().size > 0) {
            extraJson
        } else {
            "{}"
        }
        let safeStatus = if (status.trimAscii().size > 0) {
            status
        } else {
            "done"
        }
        let messageId = "msg-" + AuthUtils.generateTokenHex(bytesLen: 12)
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let seq = db.rawOne<Int64>(
                        "SELECT COALESCE(MAX(seq), 0) + 1 FROM assistant_messages WHERE conversation_id = $1",
                        [vtext(conversationId)],
                        { row => row.getOrNullInt64(0) ?? 1 }
                    ) ?? 1
                    let sql = """
                        INSERT INTO assistant_messages
                            (id, conversation_id, user_id, seq, role, content, status, extra)
                        VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
                    """
                    db.execRaw(sql, [
                        vtext(messageId),
                        vtext(conversationId),
                        vint(userId),
                        vint(seq),
                        vtext(role),
                        vtext(content),
                        vtext(safeStatus),
                        vtext(safeExtra)
                    ])
                    let msg = AssistantStoredMessage()
                    msg.id = messageId
                    msg.conversationId = conversationId
                    msg.userId = userId
                    msg.seq = seq
                    msg.role = role
                    msg.content = content
                    msg.status = safeStatus
                    msg.extraJson = safeExtra
                    touchConversation(conversationId, userId)
                    return Some(msg)
                } catch (e: Exception) {
                    logger.error("写入助手消息失败", ("error", e.message))
                    return None
                }
            case None => return None
        }
    }

    public static func updateMessage(
        id: String,
        userId: Int64,
        content: String,
        status: String,
        extraJson: String
    ): Bool {
        if (id.size == 0 || userId <= 0) {
            return false
        }
        let sql = "UPDATE assistant_messages SET content = $1, status = $2, extra = $3, updated_at = CURRENT_TIMESTAMP WHERE id = $4 AND user_id = $5"
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    return db.execRaw(sql, [
                        vtext(content),
                        vtext(status),
                        vtext(extraJson),
                        vtext(id),
                        vint(userId)
                    ]) > 0
                } catch (e: Exception) {
                    logger.error("更新助手消息失败", ("error", e.message))
                    return false
                }
            case None => return false
        }
    }

    public static func listMessages(conversationId: String, userId: Int64): ArrayList<AssistantStoredMessage> {
        let out = ArrayList<AssistantStoredMessage>()
        if (conversationId.size == 0 || userId <= 0) {
            return out
        }
        let sql = """
            SELECT id, conversation_id, user_id, seq, role, content, status, extra,
                   created_at::text, updated_at::text
            FROM assistant_messages
            WHERE conversation_id = $1 AND user_id = $2
            ORDER BY seq ASC, created_at ASC
        """
        match (DatabaseConfig.getDatabase()) {
            case Some(db) =>
                try {
                    let rows = db.raw<AssistantStoredMessage>(sql, [vtext(conversationId), vint(userId)], { row => readMessage(row) })
                    let result = ArrayList<AssistantStoredMessage>()
                    for (row in rows) {
                        result.add(row)
                    }
                    return result
                } catch (e: Exception) {
                    logger.error("查询助手消息失败", ("error", e.message))
                    return out
                }
            case None => return out
        }
    }
}
