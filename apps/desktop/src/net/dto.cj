package lanlu_client_next.net

import std.collection.{ArrayList, HashMap}
import std.convert.*
import std.io.ByteBuffer
import std.sort.sort
import stdx.encoding.json.stream.*

// ---- 标量快路径（#32）----
// decodeRaw 对每字段做 fromUtf8 + ByteBuffer 重写 + JsonReader 二次 tokenize（3 次拷贝 +
// 重新解析）。readValueBytes 拿到的原始字节若是规范 JSON 整数字面量（可选负号、无前导零、
// ≤18 位——18 位最大 10^18-1 < Int64.Max，绝无溢出），直接手工累积，跳过整个 JsonReader。
// 任何非规范形态（空白、null、浮点、指数、前导零、超长）一律回退 decodeRaw 旧路径，
// 因此对任意输入与旧实现逐字节等价（dto_test 有等价性用例守住这一点）。
func fastInt64(b: Array<UInt8>, fallback: Int64): Int64 {
    var i: Int64 = 0
    let negative = b.size > 0 && b[0] == 0x2Du8 // '-'
    if (negative) {
        i = 1
    }
    let digits = b.size - i
    if (digits < 1 || digits > 18) {
        return decodeRaw<Int64>(b, fallback)
    }
    if (b[i] == 0x30u8 && digits > 1) {
        return decodeRaw<Int64>(b, fallback) // 前导零：非规范形态回退
    }
    var v: Int64 = 0
    while (i < b.size) {
        let c = b[i]
        if (c < 0x30u8 || c > 0x39u8) {
            return decodeRaw<Int64>(b, fallback)
        }
        v = v * 10 + Int64(c - 0x30u8)
        i++
    }
    if (negative) {
        return -v
    }
    v
}

// 兼容服务端把整数序列化为 JSON 数字或数字字符串（如 attachment.coverAssetId/pagecount）。
func looseInt64(b: Array<UInt8>): Int64 {
    if (b.size > 0 && b[0] != 0x22u8) {
        return fastInt64(b, 0)
    }
    let raw = decodeRaw<String>(b, "").trimAscii()
    if (raw.size == 0) {
        return 0
    }
    try {
        Int64.parse(raw)
    } catch (_: Exception) {
        0
    }
}

// Bool 快路径：逐字节等于 "true"/"false" 直接定值，其余（null、空白、异常形态）回退
// decodeRaw 旧路径，语义等价。
func fastBool(b: Array<UInt8>, fallback: Bool): Bool {
    if (b.size == 4 && b[0] == 0x74u8 && b[1] == 0x72u8 && b[2] == 0x75u8 && b[3] == 0x65u8) {
        return true
    }
    if (b.size == 5 && b[0] == 0x66u8 && b[1] == 0x61u8 && b[2] == 0x6Cu8 && b[3] == 0x73u8 && b[4] == 0x65u8) {
        return false
    }
    decodeRaw<Bool>(b, fallback)
}

public class Envelope {
    public var code: Int64 = 0
    public var message: String = ""
    public var dataRaw: String = ""
}

public func parseEnvelope(body: String): Envelope {
    let env = Envelope()
    var buf = ByteBuffer()
    unsafe { buf.write(body.rawData()) }
    let r = JsonReader(buf)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    let n = r.readName()
                    match (n) {
                        case "code" => env.code = fastInt64(r.readValueBytes(), 0)
                        case "message" => env.message = decodeRaw<String>(r.readValueBytes(), "")
                        case "data" => env.dataRaw = rawText(r.readValueBytes())
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => throw Exception("invalid json envelope")
        }
    }
    return env
}

// dataRaw 本身可能是对象/数组，不能按 String 解码 —— 用原始字节重新构造 reader 的辅助。
private func readerOf(s: String): JsonReader {
    var buf = ByteBuffer()
    unsafe { buf.write(s.rawData()) }
    JsonReader(buf)
}

public func parseStringArray(raw: String): ArrayList<String> {
    let list = ArrayList<String>()
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    list.add(decodeRaw<String>(r.readValueBytes(), ""))
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

// 部分端点（metadata、info 等）返回裸 JSON 对象，无 {code,message,data} 包络。
// 顶层存在 "data" 键时返回其原始 JSON 文本；否则原样返回整个 body（含空串）。
public func unwrapDataRaw(body: String): String {
    var raw = ""
    let r = readerOf(body)
    try {
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "data" => raw = rawText(r.readValueBytes())
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => break
            }
        }
    } catch (_: Exception) {
        return body
    }
    if (raw.size == 0) {
        return body
    }
    raw
}

public class ServerInfo <: JsonDeserializable<ServerInfo> {
    public var name: String = ""
    public var version: String = ""
    public var versionName: String = ""
    public var versionDesc: String = ""
    public var motd: String = ""
    public var totalArchives: Int64 = 0
    public var totalPagesRead: Int64 = 0
    public let dbExtensions = ArrayList<DbExtension>()

    public static func fromJson(r: JsonReader): ServerInfo {
        let res = ServerInfo()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "name" => res.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "version" => res.version = decodeRaw<String>(r.readValueBytes(), "")
                            case "version_name" => res.versionName = decodeRaw<String>(r.readValueBytes(), "")
                            case "version_desc" => res.versionDesc = decodeRaw<String>(r.readValueBytes(), "")
                            case "motd" => res.motd = decodeRaw<String>(r.readValueBytes(), "")
                            case "total_archives" => res.totalArchives = fastInt64(r.readValueBytes(), 0)
                            case "total_pages_read" => res.totalPagesRead = fastInt64(r.readValueBytes(), 0)
                            case "db_extensions" =>
                                r.startArray()
                                while (r.peek() != EndArray) {
                                    res.dbExtensions.add(DbExtension.fromJson(r))
                                }
                                r.endArray()
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid json")
            }
        }
        return res
    }
}

public class DbExtension <: JsonDeserializable<DbExtension> {
    public var name: String = ""
    public var enabled: Bool = false
    public var version: String = ""

    public static func fromJson(r: JsonReader): DbExtension {
        let ext = DbExtension()
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "name" => ext.name = decodeRaw<String>(r.readValueBytes(), "")
                case "enabled" => ext.enabled = fastBool(r.readValueBytes(), false)
                case "version" => ext.version = decodeRaw<String>(r.readValueBytes(), "")
                case _ => r.skip()
            }
        }
        r.endObject()
        ext
    }
}

public class LoginData <: JsonDeserializable<LoginData> {
    public var token: String = ""
    public var username: String = ""
    public var isAdmin: Bool = false
    public var userId: Int64 = 0
    public var avatarAssetId: Int64 = 0

    public static func fromJson(r: JsonReader): LoginData {
        let res = LoginData()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "user" => res.readUser(r)
                            case "token" => res.readToken(r)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid json")
            }
        }
        return res
    }

    private func readUser(r: JsonReader): Unit {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "id" => userId = fastInt64(r.readValueBytes(), 0)
                case "username" => username = decodeRaw<String>(r.readValueBytes(), "")
                case "isAdmin" => isAdmin = fastBool(r.readValueBytes(), false)
                case "avatarAssetId" => avatarAssetId = fastInt64(r.readValueBytes(), 0)
                case _ => r.skip()
            }
        }
        r.endObject()
    }

    private func readToken(r: JsonReader): Unit {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "token" => token = decodeRaw<String>(r.readValueBytes(), "")
                case _ => r.skip()
            }
        }
        r.endObject()
    }
}

// 登录 202 响应的 data：{"requiresTotp":true,"challengeId":"...","methods":[...]}，只取 challengeId。
public class LoginPendingTotp <: JsonDeserializable<LoginPendingTotp> {
    public var challengeId: String = ""

    public static func fromJson(r: JsonReader): LoginPendingTotp {
        let res = LoginPendingTotp()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "challengeId" => res.challengeId = r.readValue<String>()
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid pending totp json")
            }
        }
        return res
    }
}

public class SearchItem <: JsonDeserializable<SearchItem> {
    public var arcid: String = ""
    public var title: String = ""
    public var description: String = ""
    public var tagsCsv: String = ""
    public var archivetype: String = ""
    public var filename: String = ""
    public var coverAssetId: Int64 = 0
    public var coverUrl: String = ""
    public var pagecount: Int64 = 0
    public var progress: Int64 = 0
    public var size: Int64 = 0
    public var lastreadtime: Int64 = 0
    public var isnew: Bool = false
    public var isfavorite: Bool = false
    // 合集聚合（groupby_tanks=true）时合辑条目：type="tankoubon"、arcid 为空、
    // tankoubonId/archiveCount 有效（服务端 search_controller 聚合响应结构）。
    public var itemType: String = ""
    public var tankoubonId: String = ""
    public var archiveCount: Int64 = 0
    // 合集条目首个成员档案 id（children[0]）：用于卡片右键菜单「开始阅读」。
    public var firstArchiveId: String = ""

    public static func fromJson(r: JsonReader): SearchItem {
        let res = SearchItem()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "arcid" => res.arcid = decodeRaw<String>(r.readValueBytes(), "")
                            case "type" => res.itemType = decodeRaw<String>(r.readValueBytes(), "")
                            case "tankoubon_id" => res.tankoubonId = decodeRaw<String>(r.readValueBytes(), "")
                            case "archive_count" => res.archiveCount = fastInt64(r.readValueBytes(), 0)
                            case "children" => res.firstArchiveId = firstChildArcid(r.readValueBytes())
                            case "title" => res.title = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => res.description = decodeRaw<String>(r.readValueBytes(), "")
                            case "tags" => res.tagsCsv = decodeRaw<String>(r.readValueBytes(), "")
                            case "archivetype" => res.archivetype = decodeRaw<String>(r.readValueBytes(), "")
                            case "filename" => res.filename = decodeRaw<String>(r.readValueBytes(), "")
                            case "pagecount" => res.pagecount = fastInt64(r.readValueBytes(), 0)
                            case "progress" => res.progress = fastInt64(r.readValueBytes(), 0)
                            case "size" => res.size = fastInt64(r.readValueBytes(), 0)
                            case "lastreadtime" => res.lastreadtime = fastInt64(r.readValueBytes(), 0)
                            case "isnew" => res.isnew = fastBool(r.readValueBytes(), false)
                            case "isfavorite" => res.isfavorite = fastBool(r.readValueBytes(), false)
                            case "assets" => res.coverAssetId = parseCoverFromAssetsObject(r.readValueBytes())
                            case "cover_url" => res.coverUrl = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid json")
            }
        }
        return res
    }
}

// search 条目的 assets 是对象：{"cover": 42, ...}
private func parseCoverFromAssetsObject(b: Array<UInt8>): Int64 {
    var id: Int64 = 0
    let r = readerOf(rawText(b))
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "cover" => id = fastInt64(r.readValueBytes(), 0)
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    return id
}

public class SearchPage {
    public var items: SearchItemView = SearchItemView.empty()
    public var page: Int64 = 1
    public var pageSize: Int64 = 0
    public var recordsFiltered: Int64 = 0
    public var recordsTotal: Int64 = 0
}

public func parseSearchPage(body: String): SearchPage {
    let res = SearchPage()
    // G3：rows 是首页高频路径；服务端 pageSize 上限 200，常规页 20~48，预 reserve 64。
    let items = ArrayList<SearchItem>()
    items.reserve(64)
    let r = readerOf(body)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "data" =>
                            r.startArray()
                            while (r.peek() != EndArray) {
                                items.add(SearchItem.fromJson(r))
                            }
                            r.endArray()
                        case "page" => res.page = fastInt64(r.readValueBytes(), 1)
                        case "pageSize" => res.pageSize = fastInt64(r.readValueBytes(), 0)
                        case "recordsFiltered" => res.recordsFiltered = fastInt64(r.readValueBytes(), 0)
                        case "recordsTotal" => res.recordsTotal = fastInt64(r.readValueBytes(), 0)
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => throw Exception("invalid json")
        }
    }
    res.items = SearchItemView.memory("parsed", "", items)
    return res
}

public class CategoryItem {
    public var id: Int64 = 0
    public var catid: String = ""
    public var name: String = ""
    public var archiveCount: Int64 = 0
}

public func parseCategoryList(body: String): ArrayList<CategoryItem> {
    // G3：分类数量通常 < 100，预 reserve 避免 parse 期间反复扩容拷贝。
    let list = ArrayList<CategoryItem>()
    list.reserve(64)
    let env = parseEnvelope(body)
    if (env.dataRaw.size == 0) {
        return list
    }
    // 容忍两种形态：data 直接是数组；或 data 是对象、内部再嵌套一层 "data" 键。
    var raw = env.dataRaw
    let probe = readerOf(raw)
    if (let Some(BeginObject) <- probe.peek()) {
        raw = extractNestedDataRaw(raw)
    }
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let item = CategoryItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => item.id = fastInt64(r.readValueBytes(), 0)
                            case "catid" => item.catid = decodeRaw<String>(r.readValueBytes(), "")
                            case "name" => item.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "archive_count" => item.archiveCount = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(item)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

// data 是对象时，取其内部 "data" 键的原始 JSON 文本（应为分类数组）。
private func extractNestedDataRaw(dataRaw: String): String {
    var raw = ""
    let r = readerOf(dataRaw)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "data" => raw = rawText(r.readValueBytes())
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    return raw
}

public class ArchiveMeta <: JsonDeserializable<ArchiveMeta> {
    public var arcid: String = ""
    public var title: String = ""
    public var description: String = ""
    public var archivetype: String = ""
    public var filename: String = ""
    public var relativePath: String = ""
    public var thumbnailHash: String = ""
    public var tags: ArrayList<String> = ArrayList<String>()
    public var capabilities: ArrayList<String> = ArrayList<String>()
    public var coverAssetId: Int64 = 0
    public var coverUrl: String = ""
    public var backdropAssetId: Int64 = 0
    public var clearlogoAssetId: Int64 = 0
    public var pagecount: Int64 = 0
    public var progress: Int64 = 0
    public var size: Int64 = 0
    public var isnew: Bool = false
    public var isfavorite: Bool = false
    // 时间戳字段（Unix 秒，0 表示未知/未设置）
    public var release_at: Int64 = 0
    public var created_at: Int64 = 0
    public var updated_at: Int64 = 0
    public var lastreadtime: Int64 = 0

    public static func fromJson(r: JsonReader): ArchiveMeta {
        let res = ArchiveMeta()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "arcid" => res.arcid = decodeRaw<String>(r.readValueBytes(), "")
                            case "title" => res.title = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => res.description = decodeRaw<String>(r.readValueBytes(), "")
                            case "archivetype" => res.archivetype = decodeRaw<String>(r.readValueBytes(), "")
                            case "filename" => res.filename = decodeRaw<String>(r.readValueBytes(), "")
                            case "relative_path" => res.relativePath = decodeRaw<String>(r.readValueBytes(), "")
                            case "thumbnail_hash" => res.thumbnailHash = decodeRaw<String>(r.readValueBytes(), "")
                            case "tags" => res.tags = parseStringArray(rawText(r.readValueBytes()))
                            case "capabilities" => res.capabilities = parseStringArray(rawText(r.readValueBytes()))
                            case "pagecount" => res.pagecount = fastInt64(r.readValueBytes(), 0)
                            case "progress" => res.progress = fastInt64(r.readValueBytes(), 0)
                            case "file_size" => res.size = fastInt64(r.readValueBytes(), 0)
                            case "size" => res.size = fastInt64(r.readValueBytes(), 0)
                            case "isnew" => res.isnew = fastBool(r.readValueBytes(), false)
                            case "isfavorite" => res.isfavorite = fastBool(r.readValueBytes(), false)
                            case "assets" =>
                                let assets = parseDetailAssets(r.readValueBytes())
                                res.coverAssetId = assets[0]
                                res.backdropAssetId = assets[1]
                                res.clearlogoAssetId = assets[2]
                            case "cover_url" => res.coverUrl = decodeRaw<String>(r.readValueBytes(), "")
                            case "release_at" => res.release_at = fastInt64(r.readValueBytes(), 0)
                            case "created_at" => res.created_at = fastInt64(r.readValueBytes(), 0)
                            case "updated_at" => res.updated_at = fastInt64(r.readValueBytes(), 0)
                            case "lastreadtime" => res.lastreadtime = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid json")
            }
        }
        return res
    }
}

// metadata 的 assets 是 [{key,value}] 数组
private func parseDetailAssets(b: Array<UInt8>): (Int64, Int64, Int64) {
    let raw = rawText(b)
    var cover: Int64 = 0
    var backdrop: Int64 = 0
    var clearlogo: Int64 = 0
    if (raw.size == 0) {
        return (cover, backdrop, clearlogo)
    }
    let r = readerOf(raw)
    try {
        match (r.peek()) {
            case Some(BeginArray) =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    var key = ""
                    var value: Int64 = 0
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "key" => key = decodeRaw<String>(r.readValueBytes(), "")
                            case "value" => value = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    match (key) {
                        case "cover" => cover = value
                        case "backdrop" => backdrop = value
                        case "clearlogo" => clearlogo = value
                        case _ => ()
                    }
                }
                r.endArray()
            case Some(BeginObject) =>
                r.startObject()
                while (r.peek() != EndObject) {
                    let key = r.readName()
                    let value = fastInt64(r.readValueBytes(), 0)
                    match (key) {
                        case "cover" => cover = value
                        case "backdrop" => backdrop = value
                        case "clearlogo" => clearlogo = value
                        case _ => ()
                    }
                }
                r.endObject()
            case _ => ()
        }
    } catch (_: Exception) {}
    (cover, backdrop, clearlogo)
}

public func parseArchiveMeta(body: String): ArchiveMeta {
    // 服务端 metadata 端点返回裸对象（无包络），先经 unwrapDataRaw 兼容两种形态。
    let raw = unwrapDataRaw(body)
    if (raw.size == 0) {
        throw Exception("empty metadata")
    }
    JsonCodec.decode<ArchiveMeta>(raw)
}

// 复合在线源 arcid（"source:<ns>:<id>"）→ 插件命名空间；本地档案（非复合 id）返回空串。
public func sourceNamespace(arcid: String): String {
    if (!arcid.startsWith("source:")) {
        return ""
    }
    let rest = arcid[7..arcid.size]
    match (rest.indexOf(":")) {
        case Some(i) => rest[0..i]
        case None => ""
    }
}

public func sourceRemoteId(arcid: String): String {
    let ns = sourceNamespace(arcid)
    if (ns.size == 0) {
        return ""
    }
    let prefix = "source:${ns}:"
    if (arcid.size <= prefix.size) {
        return ""
    }
    arcid[prefix.size..arcid.size]
}

public class ArchiveDownloadPart {
    public var index: Int64 = 0
    public var name: String = ""
    public var size: Int64 = 0
}

public func parseArchiveDownloadParts(body: String): ArrayList<ArchiveDownloadPart> {
    let out = ArrayList<ArchiveDownloadPart>()
    let r = readerOf(body)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "parts" =>
                    r.startArray()
                    while (r.peek() != EndArray) {
                        let part = ArchiveDownloadPart()
                        r.startObject()
                        while (r.peek() != EndObject) {
                            match (r.readName()) {
                                case "index" => part.index = fastInt64(r.readValueBytes(), out.size)
                                case "name" => part.name = decodeRaw<String>(r.readValueBytes(), "")
                                case "size" => part.size = fastInt64(r.readValueBytes(), 0)
                                case _ => r.skip()
                            }
                        }
                        r.endObject()
                        out.add(part)
                    }
                    r.endArray()
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (e: Exception) {
        throw Exception("下载分卷响应解析失败: ${e.message}")
    }
    out
}

// /api/tags/translations 的 data.map：canonical tag -> translated text。
public func parseTagTranslationMap(body: String): HashMap<String, String> {
    let out = HashMap<String, String>()
    // G3：标签翻译响应 ~1.4MB（数千条），预留桶避免 parse 期间反复 rehash；
    // 小响应不值得预分配，按响应体大小门控。
    if (body.size > 65536) {
        out.reserve(4096)
    }
    let raw = unwrapDataRaw(body)
    if (raw.size == 0) {
        return out
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "map" =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let canonical = r.readName()
                        let translated = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                        if (canonical.size > 0 && translated.size > 0) {
                            out[canonical] = translated
                        }
                    }
                    r.endObject()
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    out
}

// Unix 时间戳（秒）→ "YYYY-MM-DD"；0 表示未知，返回 "未知"。
public func formatTimestamp(ts: Int64): String {
    if (ts <= 0) {
        return "未知"
    }
    // 从 1970-01-01 起逐 year 减天数，再逐 month 减天数。
    var remaining = ts / 86400
    var year: Int64 = 1970
    while (true) {
        let yd = if (isLeapYear(year)) {
            366
        } else {
            365
        }
        if (remaining < yd) {
            break
        }
        remaining -= yd
        year++
    }
    let leap = isLeapYear(year)
    let monthDays = if (leap) {
        [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    } else {
        [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    }
    var month: Int64 = 1
    for (md in monthDays) {
        if (remaining < md) {
            break
        }
        remaining -= md
        month++
    }
    let day = remaining + 1
    let mStr = if (month < 10) {
        "0${month}"
    } else {
        "${month}"
    }
    let dStr = if (day < 10) {
        "0${day}"
    } else {
        "${day}"
    }
    "${year}-${mStr}-${dStr}"
}

private func isLeapYear(y: Int64): Bool {
    (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0)
}

// 页面元数据 attachments 中 slot=subtitle 的外挂字幕条目（多选字幕面板的数据源，
// 对齐 client/frontend 的 getSubtitleAttachments：order_index 升序、同名按字典序）。
public class SubtitleAttachment {
    public var assetId: Int64 = 0
    public var kind: String = ""
    public var name: String = ""
    public var language: String = ""
    public var orderIndex: Int64 = 0
}

// 页面附件全量条目（编辑保存时需原样回写，避免丢掉歌词/字幕/其他附件）。
public class PageAttachment {
    public var slot: String = ""
    public var name: String = ""
    public var assetId: Int64 = 0
    public var path: String = ""
    public var mimeType: String = ""
    public var kind: String = ""
    public var language: String = ""
    public var orderIndex: Int64 = 0
}

public class PageInfo {
    public var id: String = ""
    public var sourcePath: String = ""
    public var pageType: String = ""
    public var title: String = ""
    public var description: String = ""
    public var releaseAt: String = ""
    public var orderIndex: Int64 = 0
    public var hiddenInFiles: Bool = false
    public var lyricsAssetId: Int64 = 0
    public var thumbAssetId: Int64 = 0
    public var attachments = ArrayList<PageAttachment>()
    public var subtitleAttachments = ArrayList<SubtitleAttachment>()
}

public func parsePages(body: String): ArrayList<PageInfo> {
    // 容忍两种形态：顶层 {"pages":[...]}，或 envelope 的 data.pages。
    var raw = ""
    let top = readerOf(body)
    while (let Some(tok) <- top.peek()) {
        match (tok) {
            case BeginObject =>
                top.startObject()
                while (top.peek() != EndObject) {
                    match (top.readName()) {
                        case "pages" => raw = rawText(top.readValueBytes())
                        case "data" =>
                            let dataRaw = rawText(top.readValueBytes())
                            if (raw.size == 0) {
                                raw = extractPagesRaw(dataRaw)
                            }
                        case _ => top.skip()
                    }
                }
                top.endObject()
                break
            case _ => break
        }
    }
    return parsePageArray(raw)
}

private func extractPagesRaw(dataRaw: String): String {
    var raw = ""
    if (dataRaw.size == 0) {
        return raw
    }
    let r = readerOf(dataRaw)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "pages" => raw = rawText(r.readValueBytes())
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    return raw
}

private func parsePageArray(raw: String): ArrayList<PageInfo> {
    // G3：阅读页数量常见几十~几百，预 reserve 64（不足时仍会扩容）。
    let list = ArrayList<PageInfo>()
    list.reserve(64)
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            r.startObject()
            let p = PageInfo()
            var sourceMetadataRaw = ""
            var pageMetadataRaw = ""
            while (r.peek() != EndObject) {
                match (r.readName()) {
                    case "id" => p.id = decodeRaw<String>(r.readValueBytes(), "")
                    case "default_source" =>
                        let sourceRaw = rawText(r.readValueBytes())
                        p.sourcePath = pageSourcePath(sourceRaw)
                        p.lyricsAssetId = pageLyricsAssetId(sourceRaw)
                        p.thumbAssetId = pageThumbAssetId(sourceRaw)
                        sourceMetadataRaw = pageSourceMetadataRaw(sourceRaw)
                    case "defaultSource" =>
                        let sourceRaw = rawText(r.readValueBytes())
                        p.sourcePath = pageSourcePath(sourceRaw)
                        p.lyricsAssetId = pageLyricsAssetId(sourceRaw)
                        p.thumbAssetId = pageThumbAssetId(sourceRaw)
                        sourceMetadataRaw = pageSourceMetadataRaw(sourceRaw)
                    case "metadata" => pageMetadataRaw = rawText(r.readValueBytes())
                    case "type" => p.pageType = decodeRaw<String>(r.readValueBytes(), "")
                    case "title" => p.title = decodeRaw<String>(r.readValueBytes(), "")
                    case _ => r.skip()
                }
            }
            r.endObject()
            // 页面级元数据是通用兜底；默认源元数据更贴近当前展示文件，优先覆盖。
            applyPageMetadata(p, pageMetadataRaw)
            applyPageMetadata(p, sourceMetadataRaw)
            if (p.sourcePath.size == 0) {
                p.sourcePath = p.id
            }
            list.add(p)
        }
        r.endArray()
    } catch (_: Exception) {}
    return list
}

private func pageSourceMetadataRaw(raw: String): String {
    if (raw.size == 0) {
        return ""
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        var metadataRaw = ""
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "metadata" => metadataRaw = rawText(r.readValueBytes())
                case _ => r.skip()
            }
        }
        r.endObject()
        metadataRaw
    } catch (_: Exception) {
        ""
    }
}

private func applyPageMetadata(page: PageInfo, raw: String): Unit {
    if (raw.size == 0) {
        return
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "title" =>
                    let title = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                    if (title.size > 0) {
                        page.title = title
                    }
                case "description" => page.description = decodeRaw<String>(r.readValueBytes(), "")
                case "release_at" => page.releaseAt = decodeRaw<String>(r.readValueBytes(), "")
                case "order_index" => page.orderIndex = fastInt64(r.readValueBytes(), 0)
                case "hidden_in_files" => page.hiddenInFiles = fastBool(r.readValueBytes(), false)
                case "thumb_asset_id" =>
                    let thumbId = fastInt64(r.readValueBytes(), 0)
                    if (thumbId > 0) {
                        page.thumbAssetId = thumbId
                    }
                case "attachments" =>
                    let attachmentsArray = rawText(r.readValueBytes())
                    let attachmentsRaw = "{\"attachments\":${attachmentsArray}}"
                    let assetId = metadataLyricsAssetId(attachmentsRaw)
                    if (assetId > 0) {
                        page.lyricsAssetId = assetId
                    }
                    // 源级元数据后应用：仅当含字幕条目时覆盖页级（同歌词的"存在即优先"语义）。
                    let subtitles = metadataSubtitleAttachments(attachmentsRaw)
                    if (!subtitles.isEmpty()) {
                        page.subtitleAttachments = subtitles
                    }
                    let full = parsePageAttachments(attachmentsArray)
                    if (!full.isEmpty()) {
                        page.attachments = full
                    }
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
}

private func pageThumbAssetId(raw: String): Int64 {
    if (raw.size == 0) {
        return 0
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        var assetId: Int64 = 0
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "metadata" => assetId = metadataThumbAssetId(rawText(r.readValueBytes()))
                case _ => r.skip()
            }
        }
        r.endObject()
        assetId
    } catch (_: Exception) {
        0
    }
}

private func metadataThumbAssetId(raw: String): Int64 {
    if (raw.size == 0) {
        return 0
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        var assetId: Int64 = 0
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "thumb_asset_id" => assetId = fastInt64(r.readValueBytes(), 0)
                case _ => r.skip()
            }
        }
        r.endObject()
        assetId
    } catch (_: Exception) {
        0
    }
}

private func pageLyricsAssetId(raw: String): Int64 {
    if (raw.size == 0) {
        return 0
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        var assetId: Int64 = 0
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "metadata" => assetId = metadataLyricsAssetId(rawText(r.readValueBytes()))
                case _ => r.skip()
            }
        }
        r.endObject()
        assetId
    } catch (_: Exception) {
        0
    }
}

private func metadataLyricsAssetId(raw: String): Int64 {
    if (raw.size == 0) {
        return 0
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        var assetId: Int64 = 0
        while (r.peek() != EndObject) {
            if (r.readName() == "attachments") {
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    var slot = ""
                    var id: Int64 = 0
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "slot" => slot = decodeRaw<String>(r.readValueBytes(), "").trimAscii().toAsciiLower()
                            case "asset_id" => id = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    if (assetId <= 0 && slot == "lyrics" && id > 0) {
                        assetId = id
                    }
                }
                r.endArray()
            } else {
                r.skip()
            }
        }
        r.endObject()
        assetId
    } catch (_: Exception) {
        0
    }
}

private func metadataSubtitleAttachments(raw: String): ArrayList<SubtitleAttachment> {
    let list = ArrayList<SubtitleAttachment>()
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            if (r.readName() == "attachments") {
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let item = SubtitleAttachment()
                    var slot = ""
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "slot" => slot = decodeRaw<String>(r.readValueBytes(), "").trimAscii().toAsciiLower()
                            case "asset_id" => item.assetId = fastInt64(r.readValueBytes(), 0)
                            case "kind" => item.kind = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                            case "name" => item.name = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                            case "language" => item.language = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                            case "order_index" => item.orderIndex = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    if (slot == "subtitle" && item.assetId > 0) {
                        list.add(item)
                    }
                }
                r.endArray()
            } else {
                r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {
        return ArrayList<SubtitleAttachment>()
    }
    sort(list, lessThan: {a, b =>
        if (a.orderIndex != b.orderIndex) {
            a.orderIndex < b.orderIndex
        } else {
            a.name < b.name
        }
    }, stable: true)
    list
}

// 解析页面 metadata.attachments 数组全量条目（保留 slot/kind/language/order_index 等字段）。
private func parsePageAttachments(raw: String): ArrayList<PageAttachment> {
    let list = ArrayList<PageAttachment>()
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            match (r.peek()) {
                case Some(BeginObject) => ()
                case Some(_) =>
                    r.skip()
                    continue
                case None => break
            }
            r.startObject()
            let item = PageAttachment()
            while (r.peek() != EndObject) {
                match (r.readName()) {
                    case "slot" => item.slot = decodeRaw<String>(r.readValueBytes(), "").trimAscii().toAsciiLower()
                    case "name" => item.name = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                    case "asset_id" => item.assetId = fastInt64(r.readValueBytes(), 0)
                    case "path" => item.path = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                    case "mime_type" => item.mimeType = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                    case "kind" => item.kind = decodeRaw<String>(r.readValueBytes(), "").trimAscii()
                    case "language" => item.language = decodeRaw<String>(r.readValueBytes(), "").trimAscii().toAsciiLower()
                    case "order_index" => item.orderIndex = fastInt64(r.readValueBytes(), 0)
                    case _ => r.skip()
                }
            }
            r.endObject()
            if (item.slot.size > 0 || item.assetId > 0 || item.path.size > 0) {
                list.add(item)
            }
        }
        r.endArray()
    } catch (_: Exception) {
        return ArrayList<PageAttachment>()
    }
    list
}

private func pageSourcePath(raw: String): String {
    if (raw.size == 0) {
        return ""
    }
    let r = readerOf(raw)
    try {
        r.startObject()
        var path = ""
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "path" => path = decodeRaw<String>(r.readValueBytes(), "")
                case _ => r.skip()
            }
        }
        r.endObject()
        path
    } catch (_: Exception) {
        ""
    }
}

// ===== 合集（tankoubon）=====
// 端点（src/routes/api/tankoubons.cj、archives.cj 核实）：
//   GET /api/tankoubons                 → 裸 {"filtered":N,"result":[...],"total":N}
//   GET /api/archives/:id/tankoubons    → 同上形态
//   GET /api/tankoubons/:id/metadata    → 单个裸对象
// 均无 {code,message,data} 包络；result 通常是数组，frontend normalizeResult 兼容单对象。
// 列表形态 children 为字符串数组；metadata 形态 children 为 member 对象（entity_id）。
public class TankoubonInfo <: JsonDeserializable<TankoubonInfo> {
    public var id: String = ""
    public var name: String = ""
    public var description: String = ""
    public var tags: ArrayList<String> = ArrayList<String>()
    public var archiveCount: Int64 = 0
    public var totalPages: Int64 = 0
    // 服务端 progress 为各成员档案平均进度（页码，AVG(uas.progress)）。
    public var progress: Float32 = 0.0
    // 封面档案 id = 首个成员档案（children[0]），对齐 frontend TankoubonCard firstArchiveId。
    public var coverArcid: String = ""
    // 封面资产 id：列表形态 assets 为 {"cover":N} 对象，metadata 形态为 [{key,value}] 数组。
    public var coverAssetId: Int64 = 0
    public var coverUrl: String = ""
    public var backdropAssetId: Int64 = 0
    public var clearlogoAssetId: Int64 = 0
    public var createdAt: String = ""
    public var updatedAt: String = ""
    public var isfavorite: Bool = false

    public static func fromJson(r: JsonReader): TankoubonInfo {
        let res = TankoubonInfo()
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        let n = r.readName()
                        match (n) {
                            case "tankoubon_id" => res.id = decodeRaw<String>(r.readValueBytes(), "")
                            case "title" => res.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => res.description = decodeRaw<String>(r.readValueBytes(), "")
                            case "tags" => res.tags = parseTankTags(r.readValueBytes())
                            case "archive_count" => res.archiveCount = fastInt64(r.readValueBytes(), 0)
                            case "pagecount" => res.totalPages = fastInt64(r.readValueBytes(), 0)
                            case "progress" => res.progress = Float32(decodeRaw<Float64>(r.readValueBytes(), 0.0))
                            case "children" => res.coverArcid = firstChildArcid(r.readValueBytes())
                            case "assets" =>
                                let assets = parseDetailAssets(r.readValueBytes())
                                res.coverAssetId = assets[0]
                                res.backdropAssetId = assets[1]
                                res.clearlogoAssetId = assets[2]
                            case "created_at" => res.createdAt = decodeRaw<String>(r.readValueBytes(), "")
                            case "updated_at" => res.updatedAt = decodeRaw<String>(r.readValueBytes(), "")
                            case "cover_url" => res.coverUrl = decodeRaw<String>(r.readValueBytes(), "")
                            case "isfavorite" => res.isfavorite = fastBool(r.readValueBytes(), false)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    break
                case _ => throw Exception("invalid json")
            }
        }
        return res
    }
}

// 合集 tags 两形态：metadata 端点是字符串数组，列表端点是 CSV 字符串。
private func parseTankTags(b: Array<UInt8>): ArrayList<String> {
    let list = ArrayList<String>()
    let raw = rawText(b)
    if (raw.size == 0) {
        return list
    }
    let probe = readerOf(raw)
    match (probe.peek()) {
        case Some(BeginArray) => return parseStringArray(raw)
        case _ => ()
    }
    let csv = decodeRaw<String>(b, "")
    for (t in csv.split(",")) {
        let trimmed = t.trimAscii()
        if (trimmed.size > 0) {
            list.add(trimmed)
        }
    }
    list
}

// 合集 assets 两形态：对象 {"cover":N}（列表/recommendations）或 [{key,value}] 数组（metadata）。
// children 首元素：列表形态是字符串，metadata 形态是 {"entity_id":...} 对象。
func firstChildArcid(b: Array<UInt8>): String {
    var id = ""
    let r = readerOf(rawText(b))
    try {
        r.startArray()
        match (r.peek()) {
            case Some(BeginObject) =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "entity_id" => id = decodeRaw<String>(r.readValueBytes(), "")
                        case _ => r.skip()
                    }
                }
                r.endObject()
            case Some(EndArray) => ()
            case _ => id = decodeRaw<String>(r.readValueBytes(), "")
        }
    } catch (_: Exception) {}
    return id
}

// 列表响应：{"filtered":N,"result":[...] 或 {...},"total":N}；unwrapDataRaw 兜底包络形态。
public func parseTankoubonList(body: String): ArrayList<TankoubonInfo> {
    let list = ArrayList<TankoubonInfo>()
    let raw = unwrapDataRaw(body)
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "result" => match (r.peek()) {
                            case Some(BeginArray) =>
                                r.startArray()
                                while (r.peek() != EndArray) {
                                    list.add(TankoubonInfo.fromJson(r))
                                }
                                r.endArray()
                            case Some(BeginObject) => list.add(TankoubonInfo.fromJson(r))
                            case _ => r.skip()
                        }
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    list.add(TankoubonInfo.fromJson(r))
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

// 单个合集：metadata 端点返回裸对象，unwrapDataRaw 兼容包络形态。
public func parseTankoubon(body: String): TankoubonInfo {
    let raw = unwrapDataRaw(body)
    if (raw.size == 0) {
        throw Exception("empty tankoubon")
    }
    JsonCodec.decode<TankoubonInfo>(raw)
}

// 混合页统计：按 pageType 字符串计数（"image"/"video"/"audio"/"html"），未知类型忽略。
public class PageTypeStat {
    public var image: Int64 = 0
    public var video: Int64 = 0
    public var audio: Int64 = 0
    public var html: Int64 = 0
}

public func statPages(pages: Array<PageInfo>): PageTypeStat {
    let s = PageTypeStat()
    for (p in pages) {
        match (p.pageType) {
            case "image" => s.image += 1
            case "video" => s.video += 1
            case "audio" => s.audio += 1
            case "html" => s.html += 1
            case _ => ()
        }
    }
    return s
}

// 首页混合列表项：档案或合集。去重 key 对齐 frontend HomePageClient :290-309
// （"tankoubon:{tankoubon_id}" / "archive:{arcid}"）。
// 注：简报中的 Arc(ArchiveInfo) 对应本包档案摘要 DTO SearchItem（无单独 ArchiveInfo 类型）。
public enum HomeItem {
    | Arc(SearchItem)
    | Tank(TankoubonInfo)

    public func key(): String {
        match (this) {
            case Arc(a) => "archive:${a.arcid}"
            case Tank(t) => "tankoubon:${t.id}"
        }
    }
}

// ==================== 设置区扩展 DTO（管理/统计端点） ====================
// 响应形态已对照 src/routes/api/** 与 frontend/src/lib/services/** 核实。

public class UserStats {
    public var favoriteCount: Int64 = 0
    public var readCount: Int64 = 0
    public var totalPagesRead: Int64 = 0
    public var totalArchives: Int64 = 0
}

public func parseUserStats(body: String): UserStats {
    let s = UserStats()
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return s
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "favoriteCount" => s.favoriteCount = fastInt64(r.readValueBytes(), 0)
                        case "readCount" => s.readCount = fastInt64(r.readValueBytes(), 0)
                        case "totalPagesRead" => s.totalPagesRead = fastInt64(r.readValueBytes(), 0)
                        case "totalArchives" => s.totalArchives = fastInt64(r.readValueBytes(), 0)
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    return s
}

public class TrendPoint {
    public var date: String = ""
    public var count: Int64 = 0
}

public class CloudTag {
    public var tag: String = ""
    public var display: String = ""
    public var count: Int64 = 0
}

// 顶部搜索框的标签自动补全项：value 是可提交的 namespace:name，
// label/display 是服务端按语言翻译后的展示文案。
public class TagSuggestion {
    public var value: String = ""
    public var label: String = ""
    public var display: String = ""
}

// 对象数组解析的内部通用件：数组可能直接是 data，也可能包在对象 key 内。
// 保持包内可见（不加 private），Task 2 的第二批 DTO 会复用。
func dataArrayRaw(body: String, objectKey: String): String {
    // 部分端点直接返回裸 JSON 数组（如 /api/admin/plugins 的 getAllPlugins），
    // 无 {code,message,data} 包络——原样返回，不能走 parseEnvelope（会抛 invalid json envelope）。
    let trimmed = body.trimAscii()
    if (trimmed.size > 0 && trimmed[0..1] == "[") {
        return trimmed
    }
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return ""
    }
    // data 是对象：取指定键（users/sessions/tokens/credentials/items…）；是数组则原样。
    let probe = readerOf(raw)
    if (let Some(BeginObject) <- probe.peek()) {
        let r = readerOf(raw)
        while (let Some(tok) <- r.peek()) {
            match (tok) {
                case BeginObject =>
                    r.startObject()
                    while (r.peek() != EndObject) {
                        if (r.readName() == objectKey) {
                            return rawText(r.readValueBytes())
                        } else {
                            r.skip()
                        }
                    }
                    r.endObject()
                    return ""
                case _ => return ""
            }
        }
        return ""
    }
    return raw
}

public func parseTrendList(body: String): ArrayList<TrendPoint> {
    let list = ArrayList<TrendPoint>()
    let raw = dataArrayRaw(body, "trend")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let p = TrendPoint()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "date" => p.date = decodeRaw<String>(r.readValueBytes(), "")
                            case "count" => p.count = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(p)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public func parseCloudTags(body: String): ArrayList<CloudTag> {
    let list = ArrayList<CloudTag>()
    let raw = dataArrayRaw(body, "items")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let t = CloudTag()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "tag" => t.tag = decodeRaw<String>(r.readValueBytes(), "")
                            case "display" => t.display = decodeRaw<String>(r.readValueBytes(), "")
                            case "count" => t.count = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    // 服务端 display 可缺省，前端列表直接展示，回落 tag。
                    if (t.display.size == 0) {
                        t.display = t.tag
                    }
                    list.add(t)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public func parseTagSuggestions(body: String): ArrayList<TagSuggestion> {
    let list = ArrayList<TagSuggestion>()
    let raw = dataArrayRaw(body, "suggestions")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let suggestion = TagSuggestion()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "value" => suggestion.value = decodeRaw<String>(r.readValueBytes(), "")
                            case "label" => suggestion.label = decodeRaw<String>(r.readValueBytes(), "")
                            case "display" => suggestion.display = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    if (suggestion.value.size > 0) {
                        if (suggestion.label.size == 0) {
                            suggestion.label = suggestion.value
                        }
                        if (suggestion.display.size == 0) {
                            suggestion.display = suggestion.label
                        }
                        list.add(suggestion)
                    }
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class TotpStatus {
    public var enabled: Bool = false
    public var credentialName: String = ""
    public var createdAt: String = ""
    public var recoveryCodesRemaining: Int64 = 0
}

public func parseTotpStatus(body: String): TotpStatus {
    let s = TotpStatus()
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return s
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "enabled" => s.enabled = fastBool(r.readValueBytes(), false)
                        case "credentialName" => s.credentialName = decodeRaw<String>(r.readValueBytes(), "")
                        case "createdAt" => s.createdAt = decodeRaw<String>(r.readValueBytes(), "")
                        case "recoveryCodesRemaining" => s.recoveryCodesRemaining = fastInt64(r.readValueBytes(), 0)
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    return s
}

public class TotpEnrollment {
    public var challengeId: String = ""
    public var secret: String = ""
    public var manualEntryKey: String = ""
    public var otpauthUri: String = ""
    public var issuer: String = ""
    public var accountName: String = ""
}

public func parseTotpEnrollment(body: String): TotpEnrollment {
    let e = TotpEnrollment()
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return e
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "challengeId" => e.challengeId = decodeRaw<String>(r.readValueBytes(), "")
                        case "secret" => e.secret = decodeRaw<String>(r.readValueBytes(), "")
                        case "manualEntryKey" => e.manualEntryKey = decodeRaw<String>(r.readValueBytes(), "")
                        case "otpauthUri" => e.otpauthUri = decodeRaw<String>(r.readValueBytes(), "")
                        case "issuer" => e.issuer = decodeRaw<String>(r.readValueBytes(), "")
                        case "accountName" => e.accountName = decodeRaw<String>(r.readValueBytes(), "")
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    return e
}

public class TokenPermissionDef {
    public var key: String = ""
    public var label: String = ""
    public var labelEn: String = ""
    public var description: String = ""
    public var descriptionEn: String = ""
}

public func parseTokenPermissions(body: String): ArrayList<TokenPermissionDef> {
    let list = ArrayList<TokenPermissionDef>()
    let raw = dataArrayRaw(body, "permissions")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let d = TokenPermissionDef()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "key" => d.key = decodeRaw<String>(r.readValueBytes(), "")
                            case "label" => d.label = decodeRaw<String>(r.readValueBytes(), "")
                            case "label_en" => d.labelEn = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => d.description = decodeRaw<String>(r.readValueBytes(), "")
                            case "description_en" => d.descriptionEn = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(d)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public func parseStepUpMethods(body: String): ArrayList<String> {
    let raw = dataArrayRaw(body, "methods")
    parseStringArray(raw)
}

public class SessionItem {
    public var id: Int64 = 0
    public var name: String = ""
    public var prefix: String = ""
    public var createdAt: String = ""
    public var lastUsedAt: String = ""
    public var lastUsedIp: String = ""
    public var current: Bool = false
}

public func parseSessionList(body: String): ArrayList<SessionItem> {
    let list = ArrayList<SessionItem>()
    let raw = dataArrayRaw(body, "sessions")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = SessionItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "prefix" => it.prefix = decodeRaw<String>(r.readValueBytes(), "")
                            case "createdAt" => it.createdAt = decodeRaw<String>(r.readValueBytes(), "")
                            case "lastUsedAt" => it.lastUsedAt = decodeRaw<String>(r.readValueBytes(), "")
                            case "lastUsedIp" => it.lastUsedIp = decodeRaw<String>(r.readValueBytes(), "")
                            case "current" => it.current = fastBool(r.readValueBytes(), false)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class TokenItem {
    public var id: Int64 = 0
    public var name: String = ""
    public var prefix: String = ""
    public var token: String = ""
    public var permissions: ArrayList<String> = ArrayList<String>()
    public var hasPermissions: Bool = false
}

public func parseTokenList(body: String): ArrayList<TokenItem> {
    let list = ArrayList<TokenItem>()
    let raw = dataArrayRaw(body, "tokens")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = TokenItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "prefix" => it.prefix = decodeRaw<String>(r.readValueBytes(), "")
                            // token 明文仅创建响应返回一次，列表里没有。
                            case "token" => it.token = decodeRaw<String>(r.readValueBytes(), "")
                            case "permissions" =>
                                it.hasPermissions = true
                                it.permissions = parseStringArray(rawText(r.readValueBytes()))
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class PasskeyItem {
    public var id: Int64 = 0
    public var name: String = ""
    public var credentialId: String = ""
    public var algorithm: String = ""
    public var userVerified: Bool = false
    public var lastUsedAt: String = ""
}

public func parsePasskeyList(body: String): ArrayList<PasskeyItem> {
    let list = ArrayList<PasskeyItem>()
    let raw = dataArrayRaw(body, "credentials")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = PasskeyItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "credentialId" => it.credentialId = decodeRaw<String>(r.readValueBytes(), "")
                            case "algorithm" => it.algorithm = decodeRaw<String>(r.readValueBytes(), "")
                            case "userVerified" => it.userVerified = fastBool(r.readValueBytes(), false)
                            case "lastUsedAt" => it.lastUsedAt = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class AdminUserItem {
    public var id: Int64 = 0
    public var username: String = ""
    public var isAdmin: Bool = false
    public var createdAt: String = ""
}

public func parseAdminUserList(body: String): ArrayList<AdminUserItem> {
    let list = ArrayList<AdminUserItem>()
    let raw = dataArrayRaw(body, "users")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = AdminUserItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "username" => it.username = decodeRaw<String>(r.readValueBytes(), "")
                            case "isAdmin" => it.isAdmin = fastBool(r.readValueBytes(), false)
                            case "createdAt" => it.createdAt = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class SysSetting {
    public var key: String = ""
    public var value: String = ""
    public var valueType: String = ""
    public var category: String = ""
    public var descriptionZh: String = ""
    public var descriptionEn: String = ""
}

public func parseSysSettings(body: String): ArrayList<SysSetting> {
    let list = ArrayList<SysSetting>()
    let raw = dataArrayRaw(body, "settings")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = SysSetting()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "key" => it.key = decodeRaw<String>(r.readValueBytes(), "")
                            case "value" => it.value = decodeRaw<String>(r.readValueBytes(), "")
                            // 服务端序列化键未在仓库内固定写死，驼峰/下划线两种都收。
                            case "valueType" => it.valueType = decodeRaw<String>(r.readValueBytes(), "")
                            case "value_type" => it.valueType = decodeRaw<String>(r.readValueBytes(), "")
                            case "category" => it.category = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" =>
                                let description = rawText(r.readValueBytes())
                                it.descriptionZh = parseDescription(description, "zh")
                                it.descriptionEn = parseDescription(description, "en")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

// description 是多语言对象 {"zh":"…","en":"…"}。
private func parseDescription(raw: String, language: String): String {
    if (raw.size == 0) {
        return ""
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    if (r.readName() == language) {
                        return decodeRaw<String>(r.readValueBytes(), "")
                    } else {
                        r.skip()
                    }
                }
                r.endObject()
                return ""
            case _ => return ""
        }
    }
    return ""
}

// 创建用户响应 data 内含服务端生成的初始密码（auth.admin.user.create）。
public func parseGeneratedPassword(body: String): String {
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return ""
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    if (r.readName() == "password") {
                        return decodeRaw<String>(r.readValueBytes(), "")
                    } else {
                        r.skip()
                    }
                }
                r.endObject()
                return ""
            case _ => return ""
        }
    }
    return ""
}

// ==================== 设置区扩展 DTO 第二批（内容/任务/插件） ====================

public class AdminCategoryItem {
    public var id: Int64 = 0
    public var catid: String = ""
    public var name: String = ""
    public var scanPath: String = ""
    public var description: String = ""
    public var sortOrder: Int64 = 0
    public var enabled: Bool = false
    public var plugins = ArrayList<String>()
    public var coverAssetId: Int64 = 0
    public var archiveCount: Int64 = 0
}

public func parseAdminCategoryList(body: String): ArrayList<AdminCategoryItem> {
    let list = ArrayList<AdminCategoryItem>()
    let raw = dataArrayRaw(body, "categories")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = AdminCategoryItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "catid" => it.catid = decodeRaw<String>(r.readValueBytes(), "")
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "scan_path" => it.scanPath = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => it.description = decodeRaw<String>(r.readValueBytes(), "")
                            case "sort_order" => it.sortOrder = fastInt64(r.readValueBytes(), 0)
                            case "enabled" => it.enabled = fastBool(r.readValueBytes(), false)
                            case "plugins" => it.plugins = parseStringArray(rawText(r.readValueBytes()))
                            case "cover_asset_id" => it.coverAssetId = fastInt64(r.readValueBytes(), 0)
                            case "archive_count" => it.archiveCount = fastInt64(r.readValueBytes(), 0)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class AdminTagItem {
    public var id: Int64 = 0
    public var namespace: String = ""
    public var name: String = ""
    public var zhText: String = ""
    public var zhIntro: String = ""
    public var enText: String = ""
    public var enIntro: String = ""
    public var links: String = ""
    public var iconAssetId: Int64 = 0
    public var backgroundAssetId: Int64 = 0
}

public class TagListPage {
    public var items = ArrayList<AdminTagItem>()
    public var total: Int64 = 0
}

// translations 是 {"zh":{"text":"…"},"en":{"text":"…"}}，展平到 zhText/enText。
private func parseTranslationText(raw: String, lang: String): String {
    if (raw.size == 0) {
        return ""
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    if (r.readName() == lang) {
                        let inner = readerOf(rawText(r.readValueBytes()))
                        while (let Some(t2) <- inner.peek()) {
                            match (t2) {
                                case BeginObject =>
                                    inner.startObject()
                                    while (inner.peek() != EndObject) {
                                        if (inner.readName() == "text") {
                                            return decodeRaw<String>(inner.readValueBytes(), "")
                                        } else {
                                            inner.skip()
                                        }
                                    }
                                    inner.endObject()
                                    return ""
                                case _ => return ""
                            }
                        }
                        return ""
                    } else {
                        r.skip()
                    }
                }
                r.endObject()
                return ""
            case _ => return ""
        }
    }
    return ""
}

// translations[lang] 既可能是 {"text": "...", "intro": "..."} 也可能是纯字符串。
private func parseTranslationField(raw: String, lang: String, field: String): String {
    if (raw.size == 0) {
        return ""
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    if (r.readName() == lang) {
                        let valueRaw = rawText(r.readValueBytes())
                        if (valueRaw.trimAscii().size == 0) {
                            return ""
                        }
                        if (valueRaw.trimAscii() == "null") {
                            return ""
                        }
                        if (valueRaw.trimAscii().startsWith("\"")) {
                            return decodeRaw<String>(valueRaw.toArray(), "")
                        }
                        let inner = readerOf(valueRaw)
                        while (let Some(t2) <- inner.peek()) {
                            match (t2) {
                                case BeginObject =>
                                    inner.startObject()
                                    while (inner.peek() != EndObject) {
                                        if (inner.readName() == field) {
                                            return decodeRaw<String>(inner.readValueBytes(), "")
                                        } else {
                                            inner.skip()
                                        }
                                    }
                                    inner.endObject()
                                    return ""
                                case _ => return ""
                            }
                        }
                        return ""
                    } else {
                        r.skip()
                    }
                }
                r.endObject()
                return ""
            case _ => return ""
        }
    }
    ""
}

public func parseTagListPage(body: String): TagListPage {
    let page = TagListPage()
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return page
    }
    var itemsRaw = ""
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "total" => page.total = fastInt64(r.readValueBytes(), 0)
                        case "items" => itemsRaw = rawText(r.readValueBytes())
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    if (itemsRaw.size == 0) {
        return page
    }
    let ir = readerOf(itemsRaw)
    while (let Some(tok) <- ir.peek()) {
        match (tok) {
            case BeginArray =>
                ir.startArray()
                while (ir.peek() != EndArray) {
                    ir.startObject()
                    let it = AdminTagItem()
                    while (ir.peek() != EndObject) {
                        match (ir.readName()) {
                            case "id" => it.id = fastInt64(ir.readValueBytes(), 0)
                            case "namespace" => it.namespace = decodeRaw<String>(ir.readValueBytes(), "")
                            case "name" => it.name = decodeRaw<String>(ir.readValueBytes(), "")
                            case "links" => it.links = decodeRaw<String>(ir.readValueBytes(), "")
                            case "translations" =>
                                let tr = rawText(ir.readValueBytes())
                                it.zhText = parseTranslationField(tr, "zh", "text")
                                it.zhIntro = parseTranslationField(tr, "zh", "intro")
                                it.enText = parseTranslationField(tr, "en", "text")
                                it.enIntro = parseTranslationField(tr, "en", "intro")
                            case "iconAssetId" => it.iconAssetId = fastInt64(ir.readValueBytes(), 0)
                            case "icon_asset_id" => it.iconAssetId = fastInt64(ir.readValueBytes(), 0)
                            case "backgroundAssetId" => it.backgroundAssetId = fastInt64(ir.readValueBytes(), 0)
                            case "background_asset_id" => it.backgroundAssetId = fastInt64(ir.readValueBytes(), 0)
                            case _ => ir.skip()
                        }
                    }
                    ir.endObject()
                    page.items.add(it)
                }
                ir.endArray()
                break
            case _ => break
        }
    }
    return page
}

public class SmartFilterItem {
    public var id: Int64 = 0
    public var name: String = ""
    public var enName: String = ""
    public var icon: String = ""
    public var query: String = ""
    public var sortBy: String = ""
    public var sortOrder: String = "desc"
    public var dateFrom: String = ""
    public var dateTo: String = ""
    public var newonly: Bool = false
    public var untaggedonly: Bool = false
    public var sortOrderNum: Int64 = 0
    public var enabled: Bool = false
}

public func parseSmartFilterList(body: String): ArrayList<SmartFilterItem> {
    let list = ArrayList<SmartFilterItem>()
    let raw = dataArrayRaw(body, "items")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = SmartFilterItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "icon" => it.icon = decodeRaw<String>(r.readValueBytes(), "")
                            case "query" => it.query = decodeRaw<String>(r.readValueBytes(), "")
                            case "sort_by" => it.sortBy = decodeRaw<String>(r.readValueBytes(), "")
                            case "sort_order" => it.sortOrder = decodeRaw<String>(r.readValueBytes(), "desc")
                            case "date_from" => it.dateFrom = decodeRaw<String>(r.readValueBytes(), "")
                            case "date_to" => it.dateTo = decodeRaw<String>(r.readValueBytes(), "")
                            case "newonly" => it.newonly = fastBool(r.readValueBytes(), false)
                            case "untaggedonly" => it.untaggedonly = fastBool(r.readValueBytes(), false)
                            case "sort_order_num" => it.sortOrderNum = fastInt64(r.readValueBytes(), 0)
                            case "translations" =>
                                let tr = rawText(r.readValueBytes())
                                it.enName = parseTranslationField(tr, "en", "text")
                            case "enabled" => it.enabled = fastBool(r.readValueBytes(), false)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class TaskRecord {
    public var id: Int64 = 0
    public var name: String = ""
    public var status: String = ""
    public var phase: String = ""
    public var message: String = ""
    public var taskType: String = ""
    public var pluginNamespace: String = ""
    public var result: String = ""
    public var waitingReason: String = ""
    public var triggerSource: String = ""
    public var progress: Int64 = 0
    public var priority: Int64 = 0
    public var createdAt: String = ""
    public var startedAt: String = ""
    public var completedAt: String = ""
}

public class TaskListPage {
    public var tasks = ArrayList<TaskRecord>()
    public var total: Int64 = 0
}

// 入参是 SSE data 帧原文（裸 JSON {"tasks":[...],"total":N}，无 envelope）——
// taskpool_controller.getTasks 是 SSE 端点，不走 parseEnvelope。
public func parseTaskListPage(data: String): TaskListPage {
    let page = TaskListPage()
    if (data.size == 0) {
        return page
    }
    // SSE 快照负载形态：{"v":2,"event_type":"snapshot","data":{"tasks":[...],"total":N}}——
    // tasks/total 在嵌套的 data 对象里（taskpool_controller.buildTaskListStreamData）。
    var payload = data
    let probe = readerOf(data)
    if (let Some(BeginObject) <- probe.peek()) {
        let pr = readerOf(data)
        while (let Some(tok) <- pr.peek()) {
            match (tok) {
                case BeginObject =>
                    pr.startObject()
                    while (pr.peek() != EndObject) {
                        if (pr.readName() == "data") {
                            payload = rawText(pr.readValueBytes())
                            break
                        } else {
                            pr.skip()
                        }
                    }
                    pr.endObject()
                    break
                case _ => break
            }
        }
    }
    var tasksRaw = ""
    let r = readerOf(payload)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "total" => page.total = fastInt64(r.readValueBytes(), 0)
                        case "tasks" => tasksRaw = rawText(r.readValueBytes())
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    if (tasksRaw.size == 0) {
        return page
    }
    let tr = readerOf(tasksRaw)
    while (let Some(tok) <- tr.peek()) {
        match (tok) {
            case BeginArray =>
                tr.startArray()
                while (tr.peek() != EndArray) {
                    tr.startObject()
                    let it = TaskRecord()
                    while (tr.peek() != EndObject) {
                        match (tr.readName()) {
                            case "id" => it.id = fastInt64(tr.readValueBytes(), 0)
                            case "name" => it.name = decodeRaw<String>(tr.readValueBytes(), "")
                            case "status" => it.status = decodeRaw<String>(tr.readValueBytes(), "")
                            case "phase" => it.phase = decodeRaw<String>(tr.readValueBytes(), "")
                            case "message" => it.message = decodeRaw<String>(tr.readValueBytes(), "")
                            case "task_type" => it.taskType = decodeRaw<String>(tr.readValueBytes(), "")
                            case "plugin_namespace" => it.pluginNamespace = decodeRaw<String>(tr.readValueBytes(), "")
                            case "result" => it.result = rawText(tr.readValueBytes())
                            case "waiting_reason" => it.waitingReason = decodeRaw<String>(tr.readValueBytes(), "")
                            case "trigger_source" => it.triggerSource = decodeRaw<String>(tr.readValueBytes(), "")
                            case "progress" => it.progress = fastInt64(tr.readValueBytes(), 0)
                            case "priority" => it.priority = fastInt64(tr.readValueBytes(), 0)
                            case "created_at" => it.createdAt = decodeRaw<String>(tr.readValueBytes(), "")
                            case "started_at" => it.startedAt = decodeRaw<String>(tr.readValueBytes(), "")
                            case "completed_at" => it.completedAt = decodeRaw<String>(tr.readValueBytes(), "")
                            case _ => tr.skip()
                        }
                    }
                    tr.endObject()
                    page.tasks.add(it)
                }
                tr.endArray()
                break
            case _ => break
        }
    }
    return page
}

public class CronTask {
    public var id: Int64 = 0
    public var name: String = ""
    public var cronExpression: String = ""
    public var taskType: String = ""
    public var taskParameters: String = ""
    public var enabled: Bool = false
    public var priority: Int64 = 0
    public var timeoutSeconds: Int64 = 0
    public var runCount: Int64 = 0
    public var lastRunAt: String = ""
    public var nextRunAt: String = ""
    public var lastRunSuccess: Bool = false
    public var hasLastRun: Bool = false
}

public class CronStatus {
    public var running: Bool = false
    public var totalTasks: Int64 = 0
    public var enabledTasks: Int64 = 0
}

public class CronTaskType {
    public var value: String = ""
    public var label: String = ""
    public var description: String = ""
}

public class CronValidateResult {
    public var valid: Bool = false
    public var error: String = ""
    public var nextRuns = ArrayList<String>()
}

// cron 状态/校验共用：取 envelope 的 data 原文并返回 reader。
private func cronDataReader(body: String): ?JsonReader {
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return None
    }
    return readerOf(raw)
}

public func parseCronStatus(body: String): CronStatus {
    let s = CronStatus()
    let r = match (cronDataReader(body)) {
        case Some(x) => x;
        case None => return s
    }
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "running" => s.running = fastBool(r.readValueBytes(), false)
                        case "totalTasks" => s.totalTasks = fastInt64(r.readValueBytes(), 0)
                        case "enabledTasks" => s.enabledTasks = fastInt64(r.readValueBytes(), 0)
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    return s
}

public func parseCronTaskList(body: String): ArrayList<CronTask> {
    let list = ArrayList<CronTask>()
    let raw = dataArrayRaw(body, "tasks")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = CronTask()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "cronExpression" => it.cronExpression = decodeRaw<String>(r.readValueBytes(), "")
                            case "taskType" => it.taskType = decodeRaw<String>(r.readValueBytes(), "")
                            case "taskParameters" =>
                                let parameterBytes = r.readValueBytes()
                                let parameterRaw = rawText(parameterBytes)
                                it.taskParameters = if (parameterRaw.startsWith("\"")) {
                                    decodeRaw<String>(parameterBytes, "")
                                } else if (parameterRaw == "null") {
                                    ""
                                } else {
                                    parameterRaw
                                }
                            case "enabled" => it.enabled = fastBool(r.readValueBytes(), false)
                            case "priority" => it.priority = fastInt64(r.readValueBytes(), 0)
                            case "timeoutSeconds" => it.timeoutSeconds = fastInt64(r.readValueBytes(), 0)
                            case "runCount" => it.runCount = fastInt64(r.readValueBytes(), 0)
                            case "nextRunAt" => it.nextRunAt = decodeRaw<String>(r.readValueBytes(), "")
                            case "lastRunSuccess" => it.lastRunSuccess = fastBool(r.readValueBytes(), false)
                            case "lastRunAt" =>
                                it.lastRunAt = decodeRaw<String>(r.readValueBytes(), "")
                                it.hasLastRun = it.lastRunAt.size > 0
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public func parseCronTaskTypes(body: String): ArrayList<CronTaskType> {
    let list = ArrayList<CronTaskType>()
    let raw = dataArrayRaw(body, "types")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = CronTaskType()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "value" => it.value = decodeRaw<String>(r.readValueBytes(), "")
                            case "label" => it.label = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => it.description = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    // label 缺省时回落 value，供下拉直接展示。
                    if (it.label.size == 0) {
                        it.label = it.value
                    }
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public func parseCronValidate(body: String): CronValidateResult {
    let s = CronValidateResult()
    let r = match (cronDataReader(body)) {
        case Some(x) => x;
        case None => return s
    }
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "valid" => s.valid = fastBool(r.readValueBytes(), false)
                        case "error" => s.error = decodeRaw<String>(r.readValueBytes(), "")
                        case "nextRuns" => s.nextRuns = parseStringArray(rawText(r.readValueBytes()))
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    return s
}

public class PluginItem {
    public var name: String = ""
    public var namespace: String = ""
    public var version: String = ""
    public var pluginType: String = ""
    public var author: String = ""
    public var description: String = ""
    public var updateUrl: String = ""
    public var enabled: Bool = false
    public var installed: Bool = false
    public var hasSchema: Bool = false
}

public func parsePluginList(body: String): ArrayList<PluginItem> {
    let list = ArrayList<PluginItem>()
    let raw = dataArrayRaw(body, "plugins")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = PluginItem()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "namespace" => it.namespace = decodeRaw<String>(r.readValueBytes(), "")
                            case "version" => it.version = decodeRaw<String>(r.readValueBytes(), "")
                            case "plugin_type" => it.pluginType = decodeRaw<String>(r.readValueBytes(), "")
                                .toAsciiLower()
                            case "pluginType" => it.pluginType = decodeRaw<String>(r.readValueBytes(), "")
                                .toAsciiLower()
                            case "author" => it.author = decodeRaw<String>(r.readValueBytes(), "")
                            case "description" => it.description = decodeRaw<String>(r.readValueBytes(), "")
                            case "update_url" => it.updateUrl = decodeRaw<String>(r.readValueBytes(), "")
                            case "enabled" => it.enabled = fastBool(r.readValueBytes(), false)
                            case "installed" => it.installed = fastBool(r.readValueBytes(), false)
                            case "has_schema" => it.hasSchema = fastBool(r.readValueBytes(), false)
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

public class PluginParam {
    public var name: String = ""
    public var `type`: String = ""
    public var desc: String = ""
    public var defaultValue: String = ""
    public var value: String = ""
}

public func parsePluginParams(body: String): ArrayList<PluginParam> {
    let list = ArrayList<PluginParam>()
    let raw = dataArrayRaw(body, "parameters")
    if (raw.size == 0) {
        return list
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginArray =>
                r.startArray()
                while (r.peek() != EndArray) {
                    r.startObject()
                    let it = PluginParam()
                    while (r.peek() != EndObject) {
                        match (r.readName()) {
                            case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                            case "type" => it.`type` = decodeRaw<String>(r.readValueBytes(), "")
                            case "desc" => it.desc = decodeRaw<String>(r.readValueBytes(), "")
                            case "default_value" => it.defaultValue = decodeRaw<String>(r.readValueBytes(), "")
                            case "value" => it.value = decodeRaw<String>(r.readValueBytes(), "")
                            case _ => r.skip()
                        }
                    }
                    r.endObject()
                    list.add(it)
                }
                r.endArray()
                break
            case _ => break
        }
    }
    return list
}

// 创建 Token 响应：data 为单个 TokenView 对象（含一次性明文 token，仅此一次可见）。
public func parseCreatedToken(body: String): TokenItem {
    let t = TokenItem()
    let env = parseEnvelope(body)
    var raw = env.dataRaw
    if (raw.size == 0) {
        raw = unwrapDataRaw(body)
    }
    if (raw.size == 0) {
        return t
    }
    // 服务端 CreateToken 返回 data={"token":{...}}（TokenDataView）；兼容平铺 TokenView。
    let probe = readerOf(raw)
    var nested = ""
    try {
        probe.startObject()
        while (probe.peek() != EndObject) {
            if (probe.readName() == "token") {
                let valueRaw = rawText(probe.readValueBytes()).trimAscii()
                if (valueRaw.startsWith("{")) {
                    nested = valueRaw
                }
            } else {
                probe.skip()
            }
        }
        probe.endObject()
    } catch (_: Exception) {}
    if (nested.size > 0) {
        raw = nested
    }
    let r = readerOf(raw)
    while (let Some(tok) <- r.peek()) {
        match (tok) {
            case BeginObject =>
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "id" => t.id = fastInt64(r.readValueBytes(), 0)
                        case "name" => t.name = decodeRaw<String>(r.readValueBytes(), "")
                        case "prefix" => t.prefix = decodeRaw<String>(r.readValueBytes(), "")
                        case "token" => t.token = decodeRaw<String>(r.readValueBytes(), "")
                        case "permissions" =>
                            t.hasPermissions = true
                            t.permissions = parseStringArray(rawText(r.readValueBytes()))
                        case _ => r.skip()
                    }
                }
                r.endObject()
                break
            case _ => break
        }
    }
    return t
}

// ==================== 在线源（source plugins / source library） ====================

public class SourcePlugin {
    public var namespace: String = ""
    public var name: String = ""
    public var version: String = ""
    public var description: String = ""
    public var author: String = ""
    public var icon: String = ""
    public var enabled: Bool = false
    public var tags: String = ""
}

public func parseSourcePlugins(body: String): ArrayList<SourcePlugin> {
    let list = ArrayList<SourcePlugin>()
    var raw = body.trimAscii()
    if (raw.size == 0) {
        return list
    }
    let probe = readerOf(raw)
    match (probe.peek()) {
        case Some(BeginObject) => raw = unwrapDataRaw(raw).trimAscii()
        case _ => ()
    }
    if (!raw.startsWith("[")) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                let it = SourcePlugin()
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "namespace" => it.namespace = decodeRaw<String>(r.readValueBytes(), "")
                        case "name" => it.name = decodeRaw<String>(r.readValueBytes(), "")
                        case "version" => it.version = decodeRaw<String>(r.readValueBytes(), "")
                        case "description" => it.description = decodeRaw<String>(r.readValueBytes(), "")
                        case "author" => it.author = decodeRaw<String>(r.readValueBytes(), "")
                        case "icon" => it.icon = decodeRaw<String>(r.readValueBytes(), "")
                        case "enabled" => it.enabled = fastBool(r.readValueBytes(), false)
                        case "tags" =>
                            let tagBytes = r.readValueBytes()
                            let rawTags = rawText(tagBytes).trimAscii()
                            if (rawTags.startsWith("[")) {
                                it.tags = joinStringList(parseStringArray(rawTags))
                            } else if (rawTags.startsWith("\"")) {
                                it.tags = decodeRaw<String>(tagBytes, "")
                            }
                        case _ => r.skip()
                    }
                }
                r.endObject()
                if (it.namespace.size > 0) {
                    if (it.name.size == 0) {
                        it.name = it.namespace
                    }
                    list.add(it)
                }
            } else {
                r.skip()
            }
        }
        r.endArray()
    } catch (_: Exception) {}
    return list
}

public func joinStringList(items: ArrayList<String>): String {
    var out = ""
    for (i in 0..items.size) {
        if (i > 0) {
            out += ","
        }
        out += items[i]
    }
    out
}

func sourceTagsFromBytes(b: Array<UInt8>): String {
    let raw = rawText(b).trimAscii()
    if (raw.startsWith("[")) {
        return joinStringList(parseStringArray(raw))
    }
    if (raw.startsWith("\"")) {
        return decodeRaw<String>(b, "")
    }
    return ""
}

public class SourceItem {
    public var sourceNamespace: String = ""
    public var remoteId: String = ""
    public var kind: String = "archive"
    public var title: String = ""
    public var subtitle: String = ""
    public var cover: String = ""
    public var tagsCsv: String = ""
    public var description: String = ""
    public var pageCount: Int64 = 0
    public var children: ArrayList<SourceItem> = ArrayList<SourceItem>()

    public func sourceId(): String {
        "source:${sourceNamespace}:${remoteId}"
    }

    public func displayTitle(): String {
        if (title.trimAscii().size > 0) {
            title
        } else {
            remoteId
        }
    }

    public func displaySummary(): String {
        if (description.trimAscii().size > 0) {
            description
        } else {
            subtitle
        }
    }

    public func firstArchiveChild(): ?SourceItem {
        for (child in children) {
            if (child.kind == "archive") {
                return Some(child)
            }
        }
        None
    }
}

private func readSourceItemValue(r: JsonReader, inheritedNamespace: String): SourceItem {
    r.startObject()
    let it = SourceItem()
    it.sourceNamespace = inheritedNamespace
    while (r.peek() != EndObject) {
        match (r.readName()) {
            case "source_namespace" => it.sourceNamespace = decodeRaw<String>(r.readValueBytes(), "")
            case "remote_id" => it.remoteId = decodeRaw<String>(r.readValueBytes(), "")
            case "kind" => it.kind = decodeRaw<String>(r.readValueBytes(), "archive")
            case "title" => it.title = decodeRaw<String>(r.readValueBytes(), "")
            case "subtitle" => it.subtitle = decodeRaw<String>(r.readValueBytes(), "")
            case "cover" => it.cover = decodeRaw<String>(r.readValueBytes(), "")
            case "tags" => it.tagsCsv = sourceTagsFromBytes(r.readValueBytes())
            case "description" => it.description = decodeRaw<String>(r.readValueBytes(), "")
            case "page_count" => it.pageCount = fastInt64(r.readValueBytes(), 0)
            case "children" =>
                let raw = rawText(r.readValueBytes())
                let cr = readerOf(raw)
                try {
                    if (cr.peek() == Some(BeginArray)) {
                        cr.startArray()
                        while (cr.peek() != EndArray) {
                            if (cr.peek() == Some(BeginObject)) {
                                it.children.add(readSourceItemValue(cr, it.sourceNamespace))
                            } else {
                                cr.skip()
                            }
                        }
                        cr.endArray()
                    }
                } catch (_: Exception) {}
            case _ => r.skip()
        }
    }
    r.endObject()
    it
}

private func appendSourceItemsFromRaw(raw: String, target: ArrayList<SourceItem>, inheritedNamespace: String): Unit {
    let trimmed = raw.trimAscii()
    if (trimmed.size == 0 || !trimmed.startsWith("[")) {
        return
    }
    let r = readerOf(trimmed)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                let it = readSourceItemValue(r, inheritedNamespace)
                let kindOk = it.kind == "archive" || it.kind == "tankoubon"
                if (kindOk && it.remoteId.size > 0 && it.sourceNamespace.size > 0) {
                    if (it.title.trimAscii().size == 0) {
                        it.title = it.remoteId
                    }
                    target.add(it)
                }
            } else {
                r.skip()
            }
        }
        r.endArray()
    } catch (_: Exception) {}
}

public class SourceBrowsePage {
    public var success: Bool = true
    public var error: String = ""
    public var items: ArrayList<SourceItem> = ArrayList<SourceItem>()
    public var nextPage: Int64 = 0
    public var hasNext: Bool = false
}

private func sourceFlexInt(b: Array<UInt8>): Int64 {
    let raw = decodeRaw<String>(b, "").trimAscii()
    if (raw.size == 0) {
        return 0
    }
    try {
        Int64.parse(raw)
    } catch (_: Exception) {
        0
    }
}

public func parseSourceBrowse(body: String): SourceBrowsePage {
    let res = SourceBrowsePage()
    let trimmed = body.trimAscii()
    if (trimmed.size == 0) {
        res.success = false
        res.error = "empty response"
        return res
    }
    var dataRaw = ""
    var rootItemsRaw = ""
    var rootNext: Int64 = 0
    let r = readerOf(trimmed)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "success" => res.success = fastBool(r.readValueBytes(), true)
                case "error" => res.error = decodeRaw<String>(r.readValueBytes(), "")
                case "data" => dataRaw = rawText(r.readValueBytes()).trimAscii()
                case "items" => rootItemsRaw = rawText(r.readValueBytes())
                case "next_page" => rootNext = sourceFlexInt(r.readValueBytes())
                case "nextPage" => rootNext = sourceFlexInt(r.readValueBytes())
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (e: Exception) {
        res.success = false
        res.error = "invalid response: ${e.message}"
        return res
    }
    if (!res.success) {
        if (res.error.size == 0) {
            res.error = "request failed"
        }
        return res
    }
    if (dataRaw.size > 0) {
        if (dataRaw.startsWith("{")) {
            let dr = readerOf(dataRaw)
            try {
                dr.startObject()
                while (dr.peek() != EndObject) {
                    match (dr.readName()) {
                        case "items" => appendSourceItemsFromRaw(rawText(dr.readValueBytes()), res.items, "")
                        case "next_page" => res.nextPage = sourceFlexInt(dr.readValueBytes())
                        case "nextPage" => res.nextPage = sourceFlexInt(dr.readValueBytes())
                        case _ => dr.skip()
                    }
                }
                dr.endObject()
            } catch (_: Exception) {}
        } else if (dataRaw.startsWith("[")) {
            appendSourceItemsFromRaw(dataRaw, res.items, "")
        }
    }
    if (res.items.size == 0 && rootItemsRaw.size > 0) {
        appendSourceItemsFromRaw(rootItemsRaw, res.items, "")
    }
    if (res.nextPage == 0) {
        res.nextPage = rootNext
    }
    res.hasNext = res.nextPage > 0
    res
}

public class SourceFilterOption {
    public var label: String = ""
    public var value: String = ""
}

public class SourceFilter {
    public var key: String = ""
    public var label: String = ""
    public var filterType: String = ""
    public var options: ArrayList<SourceFilterOption> = ArrayList<SourceFilterOption>()
}

public class SourceFilterResult {
    public var success: Bool = true
    public var error: String = ""
    public var filters: ArrayList<SourceFilter> = ArrayList<SourceFilter>()
}

private func parseSourceFilterArray(raw: String): ArrayList<SourceFilter> {
    let out = ArrayList<SourceFilter>()
    let trimmed = raw.trimAscii()
    if (trimmed.size == 0 || !trimmed.startsWith("[")) {
        return out
    }
    let r = readerOf(trimmed)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                let f = SourceFilter()
                r.startObject()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "key" => f.key = decodeRaw<String>(r.readValueBytes(), "")
                        case "label" => f.label = decodeRaw<String>(r.readValueBytes(), "")
                        case "type" => f.filterType = decodeRaw<String>(r.readValueBytes(), "")
                        case "options" =>
                            let optsRaw = rawText(r.readValueBytes())
                            let or = readerOf(optsRaw)
                            try {
                                if (or.peek() == Some(BeginArray)) {
                                    or.startArray()
                                    while (or.peek() != EndArray) {
                                        if (or.peek() == Some(BeginObject)) {
                                            let opt = SourceFilterOption()
                                            or.startObject()
                                            while (or.peek() != EndObject) {
                                                match (or.readName()) {
                                                    case "label" => opt.label = decodeRaw<String>(or.readValueBytes(), "")
                                                    case "value" => opt.value = decodeRaw<String>(or.readValueBytes(), "")
                                                    case _ => or.skip()
                                                }
                                            }
                                            or.endObject()
                                            f.options.add(opt)
                                        } else {
                                            or.skip()
                                        }
                                    }
                                    or.endArray()
                                }
                            } catch (_: Exception) {}
                        case _ => r.skip()
                    }
                }
                r.endObject()
                let validType = f.filterType == "tabs" || f.filterType == "select" ||
                    f.filterType == "multi-select" || f.filterType == "toggle" || f.filterType == "text" ||
                    f.filterType == "range"
                if (f.key.size > 0 && f.label.size > 0 && validType) {
                    out.add(f)
                }
            } else {
                r.skip()
            }
        }
        r.endArray()
    } catch (_: Exception) {}
    return out
}

public func parseSourceFilters(body: String): SourceFilterResult {
    let res = SourceFilterResult()
    let trimmed = body.trimAscii()
    if (trimmed.size == 0) {
        res.success = false
        res.error = "empty response"
        return res
    }
    var dataRaw = ""
    var rootFiltersRaw = ""
    let r = readerOf(trimmed)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "success" => res.success = fastBool(r.readValueBytes(), true)
                case "error" => res.error = decodeRaw<String>(r.readValueBytes(), "")
                case "data" => dataRaw = rawText(r.readValueBytes()).trimAscii()
                case "filters" => rootFiltersRaw = rawText(r.readValueBytes())
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (e: Exception) {
        res.success = false
        res.error = "invalid response: ${e.message}"
        return res
    }
    if (!res.success) {
        if (res.error.size == 0) {
            res.error = "request failed"
        }
        return res
    }
    if (dataRaw.startsWith("{")) {
        let dr = readerOf(dataRaw)
        try {
            dr.startObject()
            while (dr.peek() != EndObject) {
                match (dr.readName()) {
                    case "filters" => res.filters = parseSourceFilterArray(rawText(dr.readValueBytes()))
                    case _ => dr.skip()
                }
            }
            dr.endObject()
        } catch (_: Exception) {}
    } else if (rootFiltersRaw.size > 0) {
        res.filters = parseSourceFilterArray(rootFiltersRaw)
    }
    res
}

public class SourceLibraryItem {
    public var id: Int64 = 0
    public var sourceId: String = ""
    public var sourceNamespace: String = ""
    public var remoteId: String = ""
    public var kind: String = "archive"
    public var categoryId: Int64 = 0
    public var title: String = ""
    public var description: String = ""
    public var tagsCsv: String = ""
    public var cover: String = ""
    public var pageCount: Int64 = 0
    public var progress: Int64 = 0
    public var isnew: Bool = false
    public var isfavorite: Bool = false

    public func normalizedSourceId(): String {
        if (sourceId.size > 0) {
            sourceId
        } else {
            "source:${sourceNamespace}:${remoteId}"
        }
    }

    public func toSearchItem(): SearchItem {
        let it = SearchItem()
        it.arcid = normalizedSourceId()
        it.title = if (title.trimAscii().size > 0) {
            title
        } else {
            remoteId
        }
        it.description = description
        it.tagsCsv = tagsCsv
        it.archivetype = "image"
        it.pagecount = pageCount
        it.progress = progress
        it.isnew = isnew
        it.isfavorite = isfavorite
        it.coverUrl = cover
        it
    }
}

private func readSourceLibraryRow(r: JsonReader): SourceLibraryItem {
    let it = SourceLibraryItem()
    r.startObject()
    while (r.peek() != EndObject) {
        match (r.readName()) {
            case "id" => it.id = fastInt64(r.readValueBytes(), 0)
            case "source_id" => it.sourceId = decodeRaw<String>(r.readValueBytes(), "")
            case "source_namespace" => it.sourceNamespace = decodeRaw<String>(r.readValueBytes(), "")
            case "remote_id" => it.remoteId = decodeRaw<String>(r.readValueBytes(), "")
            case "kind" => it.kind = decodeRaw<String>(r.readValueBytes(), "archive")
            case "category_id" => it.categoryId = sourceFlexInt(r.readValueBytes())
            case "title" => it.title = decodeRaw<String>(r.readValueBytes(), "")
            case "description" => it.description = decodeRaw<String>(r.readValueBytes(), "")
            case "tags" => it.tagsCsv = sourceTagsFromBytes(r.readValueBytes())
            case "cover" => it.cover = decodeRaw<String>(r.readValueBytes(), "")
            case "page_count" => it.pageCount = fastInt64(r.readValueBytes(), 0)
            case "progress" => it.progress = fastInt64(r.readValueBytes(), 0)
            case "isnew" => it.isnew = fastBool(r.readValueBytes(), false)
            case "isfavorite" => it.isfavorite = fastBool(r.readValueBytes(), false)
            case _ => r.skip()
        }
    }
    r.endObject()
    if (it.kind != "tankoubon") {
        it.kind = "archive"
    }
    it
}

public func parseSourceLibraryList(body: String): ArrayList<SourceLibraryItem> {
    let list = ArrayList<SourceLibraryItem>()
    let raw = unwrapDataRaw(body).trimAscii()
    if (raw.size == 0 || !raw.startsWith("[")) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                let it = readSourceLibraryRow(r)
                if (it.sourceNamespace.trimAscii().size > 0 && it.remoteId.trimAscii().size > 0) {
                    if (it.sourceId.size == 0) {
                        it.sourceId = it.normalizedSourceId()
                    }
                    list.add(it)
                }
            } else {
                r.skip()
            }
        }
        r.endArray()
    } catch (_: Exception) {}
    return list
}

public func parseSourceLibraryItem(body: String): ?SourceLibraryItem {
    let raw = unwrapDataRaw(body).trimAscii()
    if (raw.startsWith("{")) {
        let r = readerOf(raw)
        try {
            let it = readSourceLibraryRow(r)
            if (it.sourceNamespace.trimAscii().size > 0 && it.remoteId.trimAscii().size > 0) {
                if (it.sourceId.size == 0) {
                    it.sourceId = it.normalizedSourceId()
                }
                return Some(it)
            }
        } catch (_: Exception) {}
    }
    let list = parseSourceLibraryList(body)
    if (list.size > 0) {
        return Some(list[0])
    }
    None
}

public func sourceTagsList(tagsCsv: String): ArrayList<String> {
    let out = ArrayList<String>()
    for (part in tagsCsv.split(",")) {
        let t = part.trimAscii()
        if (t.size > 0) {
            out.add(t)
        }
    }
    out
}

public class SourceApiResult {
    public var success: Bool = false
    public var error: String = ""
}

public func parseSourceApiResult(body: String): SourceApiResult {
    let res = SourceApiResult()
    let trimmed = body.trimAscii()
    if (trimmed.size == 0) {
        res.error = "empty response"
        return res
    }
    let r = readerOf(trimmed)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "success" =>
                    let b = r.readValueBytes()
                    res.success = fastBool(b, false) || decodeRaw<Int64>(b, 0) == 1
                case "error" => res.error = decodeRaw<String>(r.readValueBytes(), "")
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (e: Exception) {
        res.error = "invalid response: ${e.message}"
    }
    res
}

// ==================== AI 助手 ====================

public class AssistantStatus {
    public var enabled: Bool = false
    public var configured: Bool = false
    public var available: Bool = false
    public var model: String = ""
}

public func parseAssistantStatus(body: String): AssistantStatus {
    let status = AssistantStatus()
    let trimmed = body.trimAscii()
    if (trimmed.size == 0) {
        return status
    }
    // 兼容裸对象与 {data:{...}} 包络。
    let raw = unwrapDataRaw(trimmed)
    let r = readerOf(raw)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "enabled" => status.enabled = fastBool(r.readValueBytes(), false)
                case "configured" => status.configured = fastBool(r.readValueBytes(), false)
                case "available" => status.available = fastBool(r.readValueBytes(), false)
                case "model" => status.model = decodeRaw<String>(r.readValueBytes(), "")
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    status.available = status.available && status.enabled && status.configured
    status
}

public class AssistantAttachment {
    public var kind: String = ""
    public var id: String = ""
    public var title: String = ""
    public var summary: String = ""
    public var tags: String = ""
    public var coverAssetId: Int64 = 0
    public var pagecount: Int64 = 0
}

private func parseAssistantAttachmentArray(raw: String): ArrayList<AssistantAttachment> {
    let list = ArrayList<AssistantAttachment>()
    if (raw.trimAscii().size == 0) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                r.startObject()
                let item = AssistantAttachment()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "kind" => item.kind = decodeRaw<String>(r.readValueBytes(), "")
                        case "id" => item.id = decodeRaw<String>(r.readValueBytes(), "")
                        case "title" => item.title = decodeRaw<String>(r.readValueBytes(), "")
                        case "summary" => item.summary = decodeRaw<String>(r.readValueBytes(), "")
                        case "tags" => item.tags = decodeRaw<String>(r.readValueBytes(), "")
                        case "coverAssetId" => item.coverAssetId = looseInt64(r.readValueBytes())
                        case "pagecount" => item.pagecount = looseInt64(r.readValueBytes())
                        case _ => r.skip()
                    }
                }
                r.endObject()
                if (item.kind.size > 0 && item.id.size > 0) {
                    list.add(item)
                }
            } else {
                r.skip()
            }
        }
        r.endArray()
    } catch (_: Exception) {}
    list
}

public class AssistantStepEvent {
    public var stage: String = ""
    public var round: Int64 = 0
    public var tool: String = ""
    public var arguments: String = ""
    public var ok: Bool = true
    public var resultPreview: String = ""
    public var attachments = ArrayList<AssistantAttachment>()
}

public func parseAssistantStepEvent(data: String): AssistantStepEvent {
    let ev = AssistantStepEvent()
    let r = readerOf(data)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "stage" => ev.stage = decodeRaw<String>(r.readValueBytes(), "")
                case "round" => ev.round = looseInt64(r.readValueBytes())
                case "tool" => ev.tool = decodeRaw<String>(r.readValueBytes(), "")
                case "arguments" => ev.arguments = decodeRaw<String>(r.readValueBytes(), "")
                case "ok" => ev.ok = fastBool(r.readValueBytes(), true)
                case "resultPreview" => ev.resultPreview = decodeRaw<String>(r.readValueBytes(), "")
                case "attachments" => ev.attachments = parseAssistantAttachmentArray(rawText(r.readValueBytes()))
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    ev
}

public class AssistantDoneEvent {
    public var toolCalls = ArrayList<String>()
    public var attachments = ArrayList<AssistantAttachment>()
}

public func parseAssistantDoneEvent(data: String): AssistantDoneEvent {
    let ev = AssistantDoneEvent()
    let r = readerOf(data)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "toolCalls" => ev.toolCalls = parseStringArray(rawText(r.readValueBytes()))
                case "attachments" => ev.attachments = parseAssistantAttachmentArray(rawText(r.readValueBytes()))
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    ev
}

public func parseAssistantMessageEvent(data: String, field: String, fallback: String): String {
    let r = readerOf(data)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case name =>
                    if (name == field) {
                        let value = decodeRaw<String>(r.readValueBytes(), "")
                        if (value.size > 0) {
                            return value
                        }
                    } else {
                        r.skip()
                    }
            }
        }
        r.endObject()
    } catch (_: Exception) {}
    fallback
}

public func parseAssistantErrorBody(body: String, fallback: String): String {
    let trimmed = body.trimAscii()
    if (trimmed.size == 0) {
        return fallback
    }
    let fromMessage = parseAssistantMessageEvent(trimmed, "message", "")
    if (fromMessage.size > 0) {
        return fromMessage
    }
    let fromError = parseAssistantMessageEvent(trimmed, "error", "")
    if (fromError.size > 0) {
        return fromError
    }
    fallback
}

// ==================== 插件在线目录与安装结果 ====================

public class PluginCatalogEntry {
    public var plugin: String = ""
    public var artifact: String = ""
    public var asset: String = ""
    public var namespace: String = ""
    public var name: String = ""
    public var version: String = ""
    public var pluginType: String = ""
    public var description: String = ""
    public var icon: String = ""
    public var author: String = ""
    public var tags: String = ""
    public var pre = ArrayList<String>()
    public var sizeBytes: Int64 = 0
}

public class PluginCatalogSource {
    public var url: String = ""
    public var ok: Bool = false
    public var error: String = ""
    public var plugins = ArrayList<PluginCatalogEntry>()
}

private func parseCatalogPlugins(raw: String): ArrayList<PluginCatalogEntry> {
    let list = ArrayList<PluginCatalogEntry>()
    if (raw.trimAscii().size == 0) {
        return list
    }
    let r = readerOf(raw)
    try {
        r.startArray()
        while (r.peek() != EndArray) {
            if (r.peek() == Some(BeginObject)) {
                r.startObject()
                let item = PluginCatalogEntry()
                while (r.peek() != EndObject) {
                    match (r.readName()) {
                        case "plugin" => item.plugin = decodeRaw<String>(r.readValueBytes(), "")
                        case "artifact" => item.artifact = decodeRaw<String>(r.readValueBytes(), "")
                        case "asset" => item.asset = decodeRaw<String>(r.readValueBytes(), "")
                        case "namespace" => item.namespace = decodeRaw<String>(r.readValueBytes(), "")
                        case "name" => item.name = decodeRaw<String>(r.readValueBytes(), "")
                        case "version" => item.version = decodeRaw<String>(r.readValueBytes(), "")
                        case "type" => item.pluginType = decodeRaw<String>(r.readValueBytes(), "").toAsciiLower()
                        case "description" => item.description = decodeRaw<String>(r.readValueBytes(), "")
                        case "icon" => item.icon = decodeRaw<String>(r.readValueBytes(), "")
                        case "author" => item.author = decodeRaw<String>(r.readValueBytes(), "")
                        case "tags" => item.tags = decodeRaw<String>(r.readValueBytes(), "")
                        case "pre" => item.pre = parseStringArray(rawText(r.readValueBytes()))
                        case "size_bytes" => item.sizeBytes = looseInt64(r.readValueBytes())
                        case _ => r.skip()
                    }
                }
                r.endObject()
                list.add(item)
            } else {
                r.skip()
            }
        }
        r.endArray()
    } catch (_: Exception) {}
    list
}

public func parsePluginCatalog(body: String): ArrayList<PluginCatalogSource> {
    let sources = ArrayList<PluginCatalogSource>()
    let raw0 = unwrapDataRaw(body)
    let r = readerOf(raw0)
    try {
        r.startObject()
        while (r.peek() != EndObject) {
            match (r.readName()) {
                case "sources" =>
                    let sourcesRaw = rawText(r.readValueBytes())
                    let sr = readerOf(sourcesRaw)
                    sr.startArray()
                    while (sr.peek() != EndArray) {
                        if (sr.peek() == Some(BeginObject)) {
                            sr.startObject()
                            let s = PluginCatalogSource()
                            var pluginsRaw = ""
                            while (sr.peek() != EndObject) {
                                match (sr.readName()) {
                                    case "url" => s.url = decodeRaw<String>(sr.readValueBytes(), "")
                                    case "ok" => s.ok = fastBool(sr.readValueBytes(), false)
                                    case "error" => s.error = decodeRaw<String>(sr.readValueBytes(), "")
                                    case "catalog" =>
                                        let catRaw = rawText(sr.readValueBytes())
                                        let cr = readerOf(catRaw)
                                        cr.startObject()
                                        while (cr.peek() != EndObject) {
                                            if (cr.readName() == "plugins") {
                                                pluginsRaw = rawText(cr.readValueBytes())
                                            } else {
                                                cr.skip()
                                            }
                                        }
                                        cr.endObject()
                                    case _ => sr.skip()
                                }
                            }
                            sr.endObject()
                            s.plugins = parseCatalogPlugins(pluginsRaw)
                            sources.add(s)
                        } else {
                            sr.skip()
                        }
                    }
                    sr.endArray()
                case _ => r.skip()
            }
        }
        r.endObject()
    } catch (_: Exception) {
        sources.clear()
    }
    sources
}

