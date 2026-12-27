package lanlu.contexts.ai.domain

/**
 * 工具结果附带的富媒体附件（用于助手消息的结构化展示，例如归档卡片）。
 *
 * kind 决定前端渲染组件；目前内置 "archive"（字段对应归档卡片）。
 */
public class AiAttachment {
    public let kind: String
    public let id: String
    public let title: String
    public let summary: String
    public let tags: String
    public let coverAssetId: Int64
    public let pagecount: Int64

    public init(
        kind: String,
        id: String,
        title: String,
        summary: String,
        tags: String,
        coverAssetId: Int64,
        pagecount: Int64
    ) {
        this.kind = kind
        this.id = id
        this.title = title
        this.summary = summary
        this.tags = tags
        this.coverAssetId = coverAssetId
        this.pagecount = pagecount
    }
}
