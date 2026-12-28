package lanlu.contexts.ai.domain

/**
 * 助手消息附带的结构化附件。
 *
 * - kind="archive"：归档卡片（id/title/summary/tags/coverAssetId/pagecount）；
 * - kind="image" | "audio" | "file"：通用媒体附件（url/name/mimeType/size/localPath）。
 */
public class AiAttachment {
    public let kind: String
    public let id: String
    public let title: String
    public let summary: String
    public let tags: String
    public let coverAssetId: Int64
    public let pagecount: Int64
    public let url: String
    public let name: String
    public let mimeType: String
    public let size: Int64
    public let localPath: String

    public init(
        kind: String,
        id: String,
        title: String,
        summary: String,
        tags: String,
        coverAssetId: Int64,
        pagecount: Int64,
        url!: String = "",
        name!: String = "",
        mimeType!: String = "",
        size!: Int64 = 0,
        localPath!: String = ""
    ) {
        this.kind = kind
        this.id = id
        this.title = title
        this.summary = summary
        this.tags = tags
        this.coverAssetId = coverAssetId
        this.pagecount = pagecount
        this.url = url
        this.name = name
        this.mimeType = mimeType
        this.size = size
        this.localPath = localPath
    }

    public static func media(
        kind: String,
        id: String,
        url: String,
        name: String,
        mimeType: String,
        size: Int64,
        localPath: String
    ): AiAttachment {
        AiAttachment(
            kind,
            id,
            name,
            "",
            "",
            0,
            0,
            url: url,
            name: name,
            mimeType: mimeType,
            size: size,
            localPath: localPath
        )
    }
}
