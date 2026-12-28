package lanlu_client_next.app

import cui.{FileDialogRequest, FileDialogResult, PixelReleaser, State, Toaster, ToastKind, clearImageCache, 
    clearPixelImages, onPixelImageEvicted, pixelUploadPerfReset, pixelUploadPerfStats, stageNativePixelImage}
import lanlu_client_next.i18n.*
import lanlu_client_next.img.*
import lcodec.NativeDecodedImage
import lanlu_client_next.net.*
import std.collection.{ArrayList, HashMap, HashSet}
import std.convert.Parsable
import std.env.getVariable
import std.fs.{Directory, File, FileInfo, OpenMode, Path, exists}
import std.io.OutputStream
import std.sync.Mutex
import std.time.{DateTime, MonoTime}
import libavformat_ffi.{ExtractedSubtitleTrack, SubtitleCancelToken, SubtitleStreamInfo, probeSubtitleStreams}

// 真机诊断落盘：应用 stdout/eprintln 不会进 hilog（实测），关键诊断统一写 $HOME/img_diag.txt。
// 保留最近 ~64KB（超限截断前半），避免长跑无限增长。
// remoteImage 三态观测（同 key 只记首见与终态变化）：区分「UI 没触发请求」与「触发了
// 但下载/解码/纹理某一环没走完」。imgDiag 是 app 层函数，ui 层经由本方法调用。
// G2：noteRemoteImageSeen 在 remoteImage 里每图每帧被调一次，入口先判开关再进锁，
// 开关关闭时零成本（不再有 mutex + HashMap 查找 + String 哈希）；开关启动期读一次。
private let IMG_DIAG_ON: Bool = (getVariable("LANLU_IMG_DIAG") ?? "0") == "1"
private var remoteImageSeen: HashMap<String, String> = HashMap<String, String>()
private let remoteImageSeenMutex = Mutex()
private let imgDiagMutex = Mutex()

public func noteRemoteImageSeen(_model: AppModel, key: String, state: String, url: String): Unit {
    if (!IMG_DIAG_ON) {
        return
    }
    synchronized(remoteImageSeenMutex) {
        let first = remoteImageSeen.size == 0
        let last = match (remoteImageSeen.get(key)) {
            case Some(v) => v
            case None => "__init__"
        }
        if (first) {
            // 首次调用即打进程标记（确认装机版本/构建是否生效）。
            imgDiag("[ui] remoteImage observer active (first key=${key})")
        }
        if (last != state) {
            remoteImageSeen[key] = state
            imgDiag("[ui] remoteImage key=${key} state=${last}->${state} url=${url}")
        }
    }
}

public func imgDiag(line: String): Unit {
    // 默认关闭：仅 LANLU_IMG_DIAG=1 时落盘（避免生产环境无谓 IO）。
    // G2：开关启动期读一次，worker 路径上的调用不再反复 getVariable。
    if (!IMG_DIAG_ON) {
        return
    }
    let home = getVariable("HOME") ?? "."
    synchronized(imgDiagMutex) {
        try {
            let path = Path(home + "/img_diag.txt")
            let existing = if (exists(path)) {
                String.fromUtf8(File.readFrom(path))
            } else {
                ""
            }
            let base = if (existing.size > 262144) {
                existing[existing.size - 131072..]
            } else {
                existing
            }
            let ts = DateTime.now().toUnixTimeStamp().toMilliseconds()
            File.writeTo(path, (base + "[${ts}]" + line + "\n").toArray())
        } catch (e: Exception) {
            // 诊断写入本身失败时不能吞掉线索：落到 stderr（Windows/桌面端可见），真机 hilog 亦有概率捕获。
            println("[img] imgDiag write failed: ${e.message}")
        }
    }
}

// 排序字段映射：与 ui 层 SORT_LABELS 按下标一一对应（改动须两边同步）。
public let SEARCH_SORT_FIELDS = ["title", "created_at", "updated_at", "lastread", "pagecount", "release_at"]

// 浏览模式：分类行上限（母计划 §7 防页面过长）与每行条目数（对齐 frontend getDiscover 默认 count=12）。
public let BROWSE_CATEGORY_ROW_LIMIT: Int64 = 8
public let BROWSE_ROW_SIZE: Int64 = 12

// 图片解码上限（最长边物理像素，0=不缩）：封面按最大展示位（详情 hero 200vp @2x）给 400，
// 阅读页按 2000 封顶，侧栏/编辑器缩略图按 300。按 key 前缀分档、档位固定，故内存
// staged/纹理 key 无需带尺寸；磁盘缓存存原始字节，缩小只发生在解码期，各尺寸共用同一
// 磁盘缓存条目（thumb: 与 page: 经 rawKeyFor 映射为同一 page: 原始 key，磁盘只存
// 一份原始字节，解码档不同；athumb: 归并 asset:<id> 与封面共享原始缓存；
// backdrop 与普通封面共享 asset:<id> 原始缓存）。
private let ASSET_DECODE_MAX_DIM: Int32 = 400
private let PAGE_DECODE_MAX_DIM: Int32 = 2000
private let THUMB_DECODE_MAX_DIM: Int32 = 300

// 磁盘缓存 sweep：启动一次之外按周期/写入量补扫（#10）。阈值沿用既有 2GB。
private let SWEEP_MAX_BYTES: Int64 = 2 * 1024 * 1024 * 1024
private let SWEEP_INTERVAL_MS: Int64 = 3600000 // 每小时兜底一次
private let SWEEP_WRITE_TRIGGER_BYTES: Int64 = 512 * 1024 * 1024 // 累计新写入超 512MB 提前补扫

// key 前缀 → 解码尺寸档位（asset:=封面/资产，page:=阅读页，thumb:=缩略图，
// athumb:=资产缩略图，按 thumb 档解码——详情页页面预览的自定义缩略图用，显示位
// 远小于 asset 的 400 档）。
private func decodeMaxDimension(key: String): Int32 {
    if (key.startsWith("asset:")) {
        return ASSET_DECODE_MAX_DIM
    }
    if (key.startsWith("page:")) {
        return PAGE_DECODE_MAX_DIM
    }
    if (key.startsWith("thumb:")) {
        return THUMB_DECODE_MAX_DIM
    }
    if (key.startsWith("athumb:")) {
        return THUMB_DECODE_MAX_DIM
    }
    if (key.startsWith("remote:")) {
        return ASSET_DECODE_MAX_DIM
    }
    if (key.startsWith("avatar:")) {
        return ASSET_DECODE_MAX_DIM
    }
    return 0
}

// 展示 key → 原始资源 key（网络去重与磁盘缓存的粒度）：thumb: 与 page: 共用同一
// 原始页面字节（仅解码档不同），映射为 page: 使磁盘只存一份；athumb: 归并回
// asset:<id>（与封面共享同一原始缓存，磁盘缓存键不变、不重复下载）；backdrop 展示 key
// 不在此映射（其下载方显式使用 asset:<id> 原始 key，见 requestBackdrop 系列）。
// asset:/page: 本身即原始 key，原样返回。
private func rawKeyFor(key: String): String {
    if (key.startsWith("thumb:")) {
        return "page:${key.removePrefix("thumb:")}"
    }
    if (key.startsWith("athumb:")) {
        return "asset:${key.removePrefix("athumb:")}"
    }
    key
}

// 浏览模式的一行（随机推荐或某个分类）。元素内部字段可变；任何变更后须整体重赋值
// browseRows（或赋回原值）推进 State 代次，视图才会重绘。
public class BrowseRow {
    public var key: String = "" // "random" 或 <catid>（worker 任务名 row:<key>）
    public var title: String = ""
    public var catid: String = "" // 随机行为空串
    public var items = SearchItemView.empty()
    public var requested = false // 已提交过加载任务（分类到达后补建行不复用旧任务）
    public var loading = true
    public var failed = false
}

// 上传抽屉的单文件状态。对象字段只在 UI 线程修改；工作线程通过 ApiWorker.post
// 投递不可变进度元组，pump 收件后再推进 uploadFiles 的 State 代次。
public class UploadFileItem {
    public var id: String = ""
    public var path: String = ""
    public var name: String = ""
    public var size: Int64 = 0
    public var categoryId: Int64 = 0
    public var progress: Int64 = 0
    public var status: String = "queued"
    public var message: String = ""
}

// 在线下载任务状态。与 UploadFileItem 同一线程约束：对象字段只在 UI 线程修改，
// 工作线程通过 ApiWorker.post 投递不可变进度元组，pump 收件后再推进 downloadTasks。
public class DownloadTaskItem {
    public var id: String = ""
    public var url: String = ""
    public var categoryId: Int64 = 0
    public var progress: Int64 = 0
    public var status: String = "queued"
    public var message: String = ""
}

private func metadataTagsJson(raw: String): String {
    let out = StringBuilder()
    out.append("[")
    var first = true
    for (part in raw.split(",")) {
        let tag = part.trimAscii()
        if (tag.size == 0) {
            continue
        }
        if (!first) {
            out.append(",")
        }
        out.append(jsonQuote(tag))
        first = false
    }
    out.append("]")
    out.toString()
}

// 页面附件草稿序列化（服务端 attachments 为全量替换语义）。
private func metadataAttachmentsJson(attachments: ArrayList<PageAttachment>): String {
    let out = StringBuilder()
    out.append("[")
    var first = true
    for (att in attachments) {
        if (!first) {
            out.append(",")
        }
        first = false
        out.append("{\"slot\":${jsonQuote(att.slot)},\"name\":${jsonQuote(att.name)},")
        if (att.assetId > 0) {
            out.append("\"asset_id\":${att.assetId},")
        }
        if (att.path.size > 0) {
            out.append("\"path\":${jsonQuote(att.path)},")
        }
        if (att.mimeType.size > 0) {
            out.append("\"mime_type\":${jsonQuote(att.mimeType)},")
        }
        if (att.kind.size > 0) {
            out.append("\"kind\":${jsonQuote(att.kind)},")
        }
        if (att.language.size > 0) {
            out.append("\"language\":${jsonQuote(att.language)},")
        }
        out.append("\"order_index\":${att.orderIndex}}")
    }
    out.append("]")
    out.toString()
}

// 批量编辑请求（对齐 Web BatchEditDialog payload）：作用范围、标题前后缀、简介
// 追加/替换/清空、标签增删，以及可选的元数据插件（写回任务由服务端执行）。
public class BatchEditRequest {
    public var scope: String = "all"
    public var updateTitle: Bool = false
    public var titlePrefix: String = ""
    public var titleSuffix: String = ""
    public var updateSummary: Bool = false
    public var summaryMode: String = "append"
    public var summaryValue: String = ""
    public var updateTags: Bool = false
    public var tagsAdd: ArrayList<String> = ArrayList<String>()
    public var tagsRemove: ArrayList<String> = ArrayList<String>()
    public var runMetadataPlugin: Bool = false
    public var metadataPluginNamespace: String = ""
    public var metadataPluginParam: String = ""
}

private func batchEditNextTitle(base: String, prefix: String, suffix: String): String {
    let next = (prefix + base + suffix).trimAscii()
    if (next.size > 0) {
        next
    } else {
        base
    }
}

private func batchEditNextSummary(current: String, mode: String, value: String): String {
    if (mode == "clear") {
        return ""
    }
    if (mode == "replace") {
        return value.trimAscii()
    }
    if (current.trimAscii().size > 0) {
        (current + "\n" + value).trimAscii()
    } else {
        value.trimAscii()
    }
}

private func batchEditMergeTags(current: ArrayList<String>, add: ArrayList<String>, remove: ArrayList<String>): ArrayList<String> {
    let removed = HashSet<String>()
    for (tag in remove) {
        let trimmed = tag.trimAscii()
        if (trimmed.size > 0) {
            removed.add(trimmed)
        }
    }
    let next = ArrayList<String>()
    for (raw in current) {
        let tag = raw.trimAscii()
        if (tag.size > 0 && !removed.contains(tag)) {
            next.add(tag)
        }
    }
    for (raw in add) {
        let tag = raw.trimAscii()
        if (tag.size > 0 && !next.contains(tag)) {
            next.add(tag)
        }
    }
    next
}

private func metadataRootBody(title: String, description: String, tags: String, releaseAt: String): String {
    let dateField = if (releaseAt.trimAscii().size > 0) {
        ",\"release_at\":${jsonQuote(releaseAt.trimAscii())}"
    } else {
        ""
    }
    "{\"title\":${jsonQuote(title)},\"type\":0,\"description\":${jsonQuote(description)}," +
        "\"tags\":${metadataTagsJson(tags)}${dateField}}"
}

// 元数据根保存的完整请求体：附带 cover/backdrop/clearlogo 草稿（0 序列化为空串，
// 服务端按空串清除对应资产槽位；正数按 assetId 直接绑定）。
private func metadataAssetSlotValue(assetId: Int64): String {
    if (assetId > 0) {
        "${assetId}"
    } else {
        "\"\""
    }
}

private func metadataRootBodyFull(title: String, description: String, tags: String, releaseAt: String,
    coverId: Int64, backdropId: Int64, clearlogoId: Int64): String {
    let base = metadataRootBody(title, description, tags, releaseAt)
    let assets = ",\"assets\":[{\"key\":\"cover\",\"value\":${metadataAssetSlotValue(coverId)}}," +
        "{\"key\":\"backdrop\",\"value\":${metadataAssetSlotValue(backdropId)}}," +
        "{\"key\":\"clearlogo\",\"value\":${metadataAssetSlotValue(clearlogoId)}}]"
    // 在根对象末尾（最后一个 } 之前）插入 assets 字段。
    let trimmed = base.trimAscii()
    let end = trimmed.size - 1
    trimmed[0..end] + assets + "}"
}

private func parsePositiveInt(raw: String, fallback: Int64): Int64 {
    try {
        let value = Int64.parse(raw.trimAscii())
        if (value > 0) {
            value
        } else {
            fallback
        }
    } catch (_: Exception) {
        fallback
    }
}

// 图片下载写入器：CacheWriter 接口实现，按展示 key 分派到 LanluApi 流式下载接口。
// 用接口而非函数闭包：仓颉 1.1.3 运行时缺陷——被函数参数传递的闭包在 spawn 线程
// 中调用时若写捕获字段会触发 GC WriteStaticRef 屏障 SIGSEGV；接口方法调用不触发
//（见 image_cache.cj CacheWriter 注释与探针验证）。
private class ImageWriter <: CacheWriter {
    let owner: AppModel
    let a: LanluApi
    let key: String
    let url: String
    init(owner: AppModel, a: LanluApi, key: String, url: String) {
        this.owner = owner
        this.a = a
        this.key = key
        this.url = url
    }
    public func writeTo(output: OutputStream): Int64 {
        let n = if (key.startsWith("asset:")) {
            a.downloadAssetTo(Int64.parse(key.removePrefix("asset:")), output)
        } else if (key.startsWith("page:") || key.startsWith("thumb:")) {
            // page:/thumb: 展示 key 形如 page:<arcid>:<pagePath>，但在线源复合 arcid
            // 本身含冒号（source:<ns>:<id>），不能从 key 反推拆分；requestImage 已带
            // 完整站内 URL，直接按 URL 走带 Bearer 的客户端下载。
            a.downloadRemoteTo(url, output)
        } else if (key.startsWith("athumb:")) {
            // athumb:<assetId>：资产缩略图展示 key，与 asset: 同一下载通道（原始字节），
            // 仅解码档不同（300 vs 400）。
            a.downloadAssetTo(Int64.parse(key.removePrefix("athumb:")), output)
        } else if (key.startsWith("remote:")) {
            // remote:<hash>：在线源外部封面，URL 由 UI 线程登记在 owner 的映射表。
            a.downloadRemoteTo(owner.remoteImageUrlFor(key), output)
        } else if (key.startsWith("avatar:")) {
            // avatar:<profileId>:<username>：登录页按用户名预取头像（免登录接口）。
            let rest = key.removePrefix("avatar:")
            let sep = rest.indexOf(":") ?? 0
            a.downloadAvatarByName(rest[(sep + 1)..rest.size], output)
        } else {
            throw Exception("未知图片 key: ${key}")
        }
        // 只在缓存未命中时执行，返回字节即本次新落盘量（#10 周期 sweep 的写入触发计数）。
        owner.noteCacheWrite(n)
        return n
    }
}

// NativeDecodedImage 的释放适配器：把 vips 原生像素的释放权交给 cui 的 staged 条目
//（接口而非闭包：规避仓颉 1.1.3 闭包作为参数跨线程写字段触发 GC 屏障 SIGSEGV）。
private class NativeImageReleaser <: PixelReleaser {
    let img: NativeDecodedImage
    init(img: NativeDecodedImage) {
        this.img = img
    }
    public func release(): Unit {
        img.close()
    }
}

// 详情页多级编辑草稿。根层编辑档案，子层逐页编辑；草稿只在 UI 线程修改。
/// D1：书架派生数据的快照（一次遍历的产物，跨帧复用）。
public class ShelfDerived {
    /// 当前 Tab + 搜索词 + 过滤条件筛选后的可见项
    public let visible: ArrayList<SearchItem>
    /// 历史总数（不受搜索/过滤影响，供侧栏计数）
    public let historyCount: Int64
    /// 最近在读（历史首项；无历史时为 None）
    public let recent: ?SearchItem

    public init(visible: ArrayList<SearchItem>, historyCount: Int64, recent: ?SearchItem) {
        this.visible = visible
        this.historyCount = historyCount
        this.recent = recent
    }
}

public class AssistantStep {
    public var kind: String = "" // "thinking" | "tool"
    public var round: Int64 = 0
    public var tool: String = ""
    public var arguments: String = ""
    public var status: String = "running" // running | done | error
    public var resultPreview: String = ""
}

public class AssistantMessage {
    public var id: String = ""
    public var role: String = "" // "user" | "assistant"
    public var content: String = ""
    public var steps = ArrayList<AssistantStep>()
    public var attachments = ArrayList<AssistantAttachment>()
    public var toolCalls = ArrayList<String>()
    public var error: String = ""
    public var pending: Bool = false
    public var processExpanded: Bool = false
}

// step-up 成功后要执行的高风险动作参数（数据对象，避免把闭包存进可空字段后丢失）。
public class StepUpPendingAction {
    public let kind: String
    public let arg1: String
    public let arg2: String
    public let id: Int64
    public init(kind: String, arg1!: String = "", arg2!: String = "", id!: Int64 = 0) {
        this.kind = kind
        this.arg1 = arg1
        this.arg2 = arg2
        this.id = id
    }
}

// 图片队列条目：用引用类型承载 key/url，不要改回 ArrayList<(String, String)>。
// Cangjie 1.2.0（OHOS 构建链 sts-1.2.0）在 -O2 下会错编译值类型元组的
// ArrayList.remove(at:)：删除位置正确但返回值错位，size=1 时返回空元组；
// 高优先级阅读页出队后 key/url 变空，页面永久停在「下载中」。桌面宿主
// 工具链 nightly 1.3.0 不复现该问题，故从元素类型上彻底规避。
private class QueuedImageTask {
    let key: String
    let url: String

    init(key: String, url: String) {
        this.key = key
        this.url = url
    }
}

public class AppModel {
    public let page = State<Page>(Page.Login)
    // 页面过渡（交叉淡化）：navigate() 不立即切页，先置 pending 标志让
    // PageTransition 在下一帧捕获旧页面（GPU 快照），捕获完成后
    // commitPendingPage() 才真正切页。直接赋 page.value（快照播种/测试）跳过动画。
    public var pageTransitionPending = false
    private var pendingPage: ?Page = None
    public let toaster = Toaster()
    public var settings: AppSettings
    private let localizer = Localizer()
    public let language: State<String>
    public var api: ?LanluApi = None
    // 离线缓存（响应快照 + 进度队列）：按 active 服务器地址懒加载；打开失败为 None（不阻断）。
    private var offlineCache: ?OfflineCache = None
    // 启动预热（仅正常启动由 main.cj 注入）：RocksDB open 与字体预热/设置加载并行，
    // 首次用缓存时 join——拿到的实例与同步打开完全相同，失败重试语义也不变。
    private var offlineCachePrewarm: ?Future<?OfflineCache> = None
    // 离线回退通知：worker 线程 mark（仅方法调用，规避 cjc 1.1.3 GC 屏障缺陷），UI pump 轮询 take。
    private let offlineNotice = OfflineNotice()
    private var offlineToastShown = false
    public let worker = ApiWorker()

    // 书库
    public let searchText = State<String>("")
    public let autocompleteSuggestions = State<ArrayList<TagSuggestion>>(ArrayList<TagSuggestion>())
    public let autocompleteQuery = State<String>("")
    public let autocompleteLoading = State<Bool>(false)
    public let autocompleteVisible = State<Bool>(false)
    private var autocompleteRequestId: Int64 = 0
    private var autocompleteTaskName: String = ""
    public let items = State<SearchItemView>(SearchItemView.empty())
    public let loading = State<Bool>(false)
    public let recordsTotal = State<Int64>(0)
    public let currentPage = State<Int64>(1)
    public var query = SearchQuery()
    public let categories = State<ArrayList<CategoryItem>>(ArrayList<CategoryItem>())
    public let categoryIndex = State<Int64>(0)
    // 工具条排序/方向默认：创建时间、降序（新档在前；frontend 首页默认亦按创建时间倒序）。
    // SEARCH_SORT_FIELDS[1]=created_at，orderIndex=1=desc。
    public let sortIndex = State<Int64>(1)
    public let orderIndex = State<Int64>(1)
    public let favOnly = State<Bool>(false)
    public let newOnly = State<Bool>(false)
    public let untaggedOnly = State<Bool>(false)
    public let dateFrom = State<String>("")
    public let dateTo = State<String>("")
    // 高级筛选弹窗由标题栏打开、书库页承载，因此可见性与草稿状态归模型统一持有。
    // 草稿仅在「应用」时写回查询状态；取消不会污染当前结果。
    public let advancedFilterOpen = State<Bool>(false)
    public let advancedSortIndex = State<Int64>(0)
    public let advancedOrderIndex = State<Int64>(0)
    public let advancedFavOnly = State<Bool>(false)
    public let advancedNewOnly = State<Bool>(false)
    public let advancedUntaggedOnly = State<Bool>(false)
    public let advancedTankGroupIndex = State<Int64>(0)
    public let advancedDateFrom = State<String>("")
    public let advancedDateTo = State<String>("")

    // ---- 多选（书库网格与合集成员列表共用一套状态）----
    // 条目 key 规则：档案用 arcid，tank 条目用其 tankoubon_id（与 SearchItem.itemType
    // == "tankoubon" 的区分逻辑配合，UI 层先判 isTank 再取对应 id）。
    public let selectionMode = State<Bool>(false)
    public let selectedIds = State<HashSet<String>>(HashSet<String>())

    // 右侧上传抽屉：分类使用 categories 的数组下标；系统文件对话框是异步请求，
    // 每次 onTick 由 pump 轮询，传输任务则走现有固定工作线程池。
    public let uploadDrawerOpen = State<Bool>(false)
    public let uploadCategoryIndex = State<Int64>(0)
    public let uploadFiles = State<ArrayList<UploadFileItem>>(ArrayList<UploadFileItem>())
    public let uploadFileDialog = State<?FileDialogRequest>(None<FileDialogRequest>)
    private var uploadSequence: Int64 = 0
    private var hasCompletedUploads = false

    // 在线下载：与上传共用分类选择（uploadCategoryIndex），任务同样走固定工作线程池。
    public let uploadTabIndex = State<Int64>(0)
    public let downloadUrlsText = State<String>("")
    public let downloadTasks = State<ArrayList<DownloadTaskItem>>(ArrayList<DownloadTaskItem>())
    private var downloadSequence: Int64 = 0
    private var hasCompletedDownloads = false

    // 浏览模式行数据（随机推荐 + 分类行）与内容区宽度（SizeProbe 写入，驱动自适应列数）
    public let browseRows = State<ArrayList<BrowseRow>>(ArrayList<BrowseRow>())
    public let contentWidth = State<Float32>(0.0)
    // 浏览行横向滚动位置外置存储（浏览页纵向虚拟化配套）：LazyColumn 只物化视口附近行，
    // 滚出视口的行其 LazyRow 局部状态被 StateStore 清除（lazy_column.cj 文档），横向 scroll
    // offset 随之归零。按 rowKey 惰性持有 State 并经 cardRow 的 scroll 参数外置传入，横滚
    // 位置与虚拟化前（行常驻）一致。仅 UI 线程读写（构建与事件处理），无需加锁。
    private let browseRowScrolls = HashMap<String, State<Float32>>()

    // 取（惰性创建）某浏览行的横向滚动位置 State。
    public func browseRowScroll(rowKey: String): State<Float32> {
        match (browseRowScrolls.get(rowKey)) {
            case Some(st) => st
            case None =>
                let st = State<Float32>(0.0)
                browseRowScrolls[rowKey] = st
                st
        }
    }
    // 工具条「合集聚合」开关（0=开 1=关）：T10 合集数据管线接入时消费，
    // 本任务仅保存选择状态（原型 home-tools 的第二个下拉）。
    public let tankGroupIndex = State<Int64>(0)

    // 书架（收藏 / 阅读历史）：两路数据独立加载，切换 Tab 时保留已到货内容。
    // 搜索词与首页全局搜索分离；标题栏会按当前页面绑定对应 State。
    public let shelfTab = State<Int64>(0) // 0=收藏 1=阅读历史
    public let shelfFilter = State<Int64>(0) // 0=全部 1=未读完 2=仅合集 3=新入库
    public let shelfSearchText = State<String>("")
    public let shelfFavoriteSortIndex = State<Int64>(0)
    public let shelfHistorySortIndex = State<Int64>(0)
    public let shelfFavorites = State<SearchItemView>(SearchItemView.empty())
    public let shelfHistory = State<SearchItemView>(SearchItemView.empty())
    public let shelfFavoritesLoading = State<Bool>(false)
    public let shelfHistoryLoading = State<Bool>(false)
    public let shelfFavoritesFailed = State<Bool>(false)
    public let shelfHistoryFailed = State<Bool>(false)
    public let shelfContentWidth = State<Float32>(0.0)
    private var shelfFavoritesLoaded = false
    private var shelfHistoryLoaded = false
    // D1：书架派生数据缓存（当前 Tab 过滤后的可见列表 / 历史计数 / 最近在读）。
    // 视图每帧重建都会遍历 SearchItemView，而超出 64 槽环形窗口的取值全是
    // RocksDB 点查——一次重建曾有 2~3 次全量扫描（UI 线程数千次点查）。
    // 这里按「数据版本 + 视图条件」缓存：条件不变时零存储读取。
    private var shelfDerivedCache: ?ShelfDerived = None
    private var shelfDerivedCacheKey: String = ""
    // 从书架打开详情/合集/阅读器时，详情顶栏返回书架而不是首页。
    private var detailReturnToShelf = false

    // 详情/阅读
    public let meta = State<?ArchiveMeta>(None)
    public let pages = State<ArchivePageView>(ArchivePageView.empty())
    public let readerIndex = State<Int64>(1)
    public var readerArcid: String = "" // 当前阅读档案

    // 阅读器状态机（T12 拆出，纯逻辑可单测）。旧 reader_view 仍读本类的
    // pages/readerIndex（1 基）并经 gotoPage 等委托方法驱动；T13 重写后直接消费 reader。
    public let reader: ReaderModel
    // 媒体 lane 播放引擎（libVLC 音视频统一方案，纯逻辑可单测；与 reader 一样是普通类，
    // 状态变更经 readerVersion 广播视图重建）。
    public let playback = PlaybackModel()
    // html 页离屏渲染引擎（Blitz：webview 包，纯逻辑类同 playback；
    // 状态变更经 readerVersion 广播视图重建）。
    public let htmlPage = HtmlPageModel()
    // 快照场景注入：种子 html 页正文（离线，不走网络）；非空时 html 页 open 直接灌入。
    public var htmlSeed: ?String = None
    private var mediaProxy: ?MediaProxy = None

    // 详情页（档案）：页面预览页表、三视图切换（0=缩略图 1=列表 2=树）、所属合集、相关推荐。
    // detailWidth 由详情主列 SizeProbe 写入，驱动预览缩略图网格列数。
    public let detailPages = State<ArchivePageView>(ArchivePageView.empty())
    public let pageViewIndex = State<Int64>(0)
    public let parentTanks = State<TankoubonView>(TankoubonView.empty())
    public let relatedItems = State<SearchItemView>(SearchItemView.empty())
    // 详情主数据与辅助区各自有显式状态，失败不再永久显示 loading，空结果也可区分。
    public let detailLoadState = State<String>("idle")
    public let detailLoadError = State<String>("")
    private var detailMetaFromSnapshot = false
    public let detailPagesState = State<String>("idle")
    public let detailPagesError = State<String>("")
    public let detailTagTranslations = State<TagTranslationView>(TagTranslationView.empty())
    private var recommendedArchiveOriginScene = ""
    private var recommendedArchiveOriginSeedType = ""
    private var recommendedArchiveOriginSeedId = ""
    private var recommendedArchiveOriginId = ""
    public let detailWidth = State<Float32>(0.0)
    // 窗口逻辑宽（vp）：main.cj onTick 自 window.width 同步（变化才写），驱动详情标题字号等响应式布局。
    public let windowWidth = State<Int64>(0)

    // 详情页（合集）：元数据、成员档案（search?tankoubon_id）、网格/列表切换、即时筛选、相关合集。
    public let tank = State<?TankoubonInfo>(None)
    public let tankMembers = State<SearchItemView>(SearchItemView.empty())
    public let tankMemberViewIndex = State<Int64>(0)
    public let tankFilter = State<String>("")
    public let tankRelated = State<TankoubonView>(TankoubonView.empty())
    public let tankLoadState = State<String>("idle")
    public let tankLoadError = State<String>("")
    public let tankMembersState = State<String>("idle")
    public let tankMembersError = State<String>("")

    // Archive 本地下载：系统保存/目录对话框异步完成后，由 pump 在 UI 线程合并状态，
    // 实际网络与文件 IO 交给 worker，避免阻塞渲染线程。
    public let archiveDownloadDialog = State<?FileDialogRequest>(None<FileDialogRequest>)
    // 批量编辑应用标记：弹窗按钮禁用与加载文案，worker 完成后复位。
    public let batchEditApplying = State<Bool>(false)
    private var pendingDownloadArcids = ArrayList<String>()
    private var pendingDownloadBatch = false

    // 多级元数据编辑器（0=合集、1=档案、2=页）。根编辑实体及下钻数据都留在
    // AppModel，避免声明式视图逐帧重建时丢失草稿；网络结果仍只在 UI 线程落 State。
    public let metadataEditorOpen = State<Bool>(false)
    public let metadataEditorLevel = State<Int64>(0)
    public let metadataEditorSaving = State<Bool>(false)
    public let metadataEditorDirty = State<Bool>(false)
    public let metadataPluginPreview = State<Bool>(false)
    public let metadataPluginRunning = State<Bool>(false)
    public let metadataTitle = State<String>("")
    public let metadataDescription = State<String>("")
    public let metadataTags = State<String>("")
    public let metadataReleaseAt = State<String>("")
    public let metadataOrderIndex = State<String>("")
    public let metadataVolumeNo = State<String>("")
    public let metadataHiddenInFiles = State<Bool>(false)
    public let metadataEditorArchiveMeta = State<?ArchiveMeta>(None)
    public let metadataEditorPages = State<ArchivePageView>(ArchivePageView.empty())
    public var metadataEditorTankId: String = ""
    public var metadataEditorTankTitle: String = ""
    public var metadataEditorArchiveId: String = ""
    public var metadataEditorArchiveTitle: String = ""
    public var metadataEditorPageIndex: Int64 = 0
    // 元数据资产草稿（cover/backdrop/clearlogo）与页草稿（缩略图/附件）。
    public let metadataCoverAssetId = State<Int64>(0)
    public let metadataBackdropAssetId = State<Int64>(0)
    public let metadataClearlogoAssetId = State<Int64>(0)
    public let metadataThumbAssetId = State<Int64>(0)
    public let metadataAttachments = State<ArrayList<PageAttachment>>(ArrayList<PageAttachment>())
    public let metadataBackdropPickerOpen = State<Bool>(false)
    public let metadataAssetUploading = State<Bool>(false)

    // 卡片右键菜单删除二次确认（kind: archive|tank）。
    public let cardDeleteOpen = State<Bool>(false)
    public let cardDeleteKind = State<String>("")
    public let cardDeleteId = State<String>("")
    public let cardDeleteTitle = State<String>("")

    // 设置页
    public let serverInfo = State<?ServerInfo>(None)
    public let cacheInfo = State<String>("")
    // 当前登录用户是否管理员：控制设置页「服务器」分组入口显隐（LoginData.isAdmin）。
    public let isAdmin = State<Bool>(false)
    // 诊断：就绪像素纹理被预算淘汰后重新请求的次数（连续翻页抖动监控，见 pixelCacheDiagnostics）。
    public var pixelEvictRedecodeCount: Int64 = 0
    public let diagnosticsOffline = State<String>("")
    public let diagnosticsLoading = State<Bool>(false)

    // ---- 设置区扩展：各板块数据（进场加载，随 State 重建自动刷新视图） ----
    public let userStats = State<?UserStats>(None)
    public let userTrend = State<ArrayList<TrendPoint>>(ArrayList<TrendPoint>())
    public let recentRead = State<SearchItemView>(SearchItemView.empty())
    public let recentFav = State<SearchItemView>(SearchItemView.empty())
    public let tagCloud = State<ArrayList<CloudTag>>(ArrayList<CloudTag>())
    public let adminUsers = State<ArrayList<AdminUserItem>>(ArrayList<AdminUserItem>())
    public let sysSettings = State<ArrayList<SysSetting>>(ArrayList<SysSetting>())
    public let adminCategories = State<ArrayList<AdminCategoryItem>>(ArrayList<AdminCategoryItem>())
    public let tagPage = State<?TagListPage>(None)
    public let tagNs = State<ArrayList<String>>(ArrayList<String>())
    public let smartFilters = State<ArrayList<SmartFilterItem>>(ArrayList<SmartFilterItem>())
    public let taskPage = State<?TaskListPage>(None)
    public let cronStatus = State<?CronStatus>(None)
    public let cronTasks = State<ArrayList<CronTask>>(ArrayList<CronTask>())
    public let plugins = State<ArrayList<PluginItem>>(ArrayList<PluginItem>())
    // 插件商店目录与插件参数配置（配置弹窗加载）。
    public let pluginCatalog = State<ArrayList<PluginCatalogSource>>(ArrayList<PluginCatalogSource>())
    public let pluginCatalogLoading = State<Bool>(false)
    public let pluginCatalogError = State<String>("")
    public let pluginConfigNs = State<String>("")
    public let pluginConfigParams = State<ArrayList<PluginParam>>(ArrayList<PluginParam>())
    public let pluginConfigLoading = State<Bool>(false)
    public let pluginConfigError = State<String>("")
    // 配置弹窗表单草稿：参数名 → 字符串值（bool/int/array 均以文本承载）。
    public let pluginConfigValues = State<HashMap<String, String>>(HashMap<String, String>())
    // 标签页数据版本：上传图标/背景或保存标签后推进，驱动 tagsPage 按当前筛选重拉。
    public let tagsVersion = State<Int64>(0)
    // 通用资源上传（标签图标/背景、插件 wasm、元数据资产）文件选择与忙碌标记。
    public let assetUploadDialog = State<?FileDialogRequest>(None<FileDialogRequest>)
    public let assetUploading = State<Bool>(false)
    public let tagExportDialog = State<?FileDialogRequest>(None<FileDialogRequest>)
    public let tagImportDialog = State<?FileDialogRequest>(None<FileDialogRequest>)
    private var assetUploadKind: String = ""
    private var assetUploadTarget: String = ""
    public let sessions = State<ArrayList<SessionItem>>(ArrayList<SessionItem>())
    public let apiTokens = State<ArrayList<TokenItem>>(ArrayList<TokenItem>())
    public let passkeys = State<ArrayList<PasskeyItem>>(ArrayList<PasskeyItem>())
    public let totpStatus = State<?TotpStatus>(None)
    public let tokenPermissions = State<ArrayList<TokenPermissionDef>>(ArrayList<TokenPermissionDef>())
    public let totpEnrollment = State<?TotpEnrollment>(None)
    public let totpRecoveryCodes = State<ArrayList<String>>(ArrayList<String>())
    // 二次认证（step-up）弹窗状态：高风险操作先完成身份确认再继续。
    public let stepUpOpen = State<Bool>(false)
    public let stepUpPurpose = State<String>("")
    public let stepUpMethods = State<ArrayList<String>>(ArrayList<String>())
    public let stepUpLoading = State<Bool>(false)
    public let stepUpSubmitting = State<Bool>(false)
    public let stepUpError = State<String>("")
    private let stepUpPendingKind = State<String>("")
    private let stepUpPendingArg1 = State<String>("")
    private let stepUpPendingArg2 = State<String>("")
    private let stepUpPendingId = State<Int64>(0)
    // 公共智能筛选与首页视图模式（对齐 Web AppSidebarNav / HomeViewMenu）。
    public let publicSmartFilters = State<ArrayList<SmartFilterItem>>(ArrayList<SmartFilterItem>())
    public let homeViewMode: State<String>
    // 当前登录账号资料（对齐 Web AuthProfileCard / UserMenu 头像）：来自 login/me 响应。
    public let accountUserId = State<Int64>(0)
    public let avatarAssetId = State<Int64>(0)
    // 登录页头像预取（Web 输入用户名防抖 400ms 后取 /api/auth/avatar/:username）。
    public let loginAvatarName = State<String>("")
    private var loginAvatarPendingProfile = ""
    private var loginAvatarPendingName = ""
    private var loginAvatarDueMs: Int64 = -1

    // ---- 在线源（对齐 Web /source：插件浏览/搜索/过滤/分页/多选批量加入分类 + 来源库）----
    public let sourcePlugins = State<ArrayList<SourcePlugin>>(ArrayList<SourcePlugin>())
    public let sourcePluginsLoading = State<Bool>(false)
    public let sourcePluginsLoaded = State<Bool>(false)
    public let sourcePluginIndex = State<Int64>(0)
    public let sourceItems = State<ArrayList<SourceItem>>(ArrayList<SourceItem>())
    public let sourceLoading = State<Bool>(false)
    public let sourceLoaded = State<Bool>(false)
    public let sourceError = State<String>("")
    public let sourceSearchText = State<String>("")
    public let sourcePage = State<Int64>(1)
    public let sourceHasNext = State<Bool>(false)
    public let sourceFilters = State<ArrayList<SourceFilter>>(ArrayList<SourceFilter>())
    public let sourceFilterValues = State<HashMap<String, String>>(HashMap<String, String>())
    public let sourceSelectionMode = State<Bool>(false)
    public let sourceSelected = State<HashSet<String>>(HashSet<String>())
    public let sourceDialogOpen = State<Bool>(false)
    public let sourceDialogItems = State<ArrayList<SourceItem>>(ArrayList<SourceItem>())
    public let sourceDialogCategoryId = State<Int64>(0)
    public let sourceSubmitting = State<Bool>(false)
    public let sourceLibraryItems = State<ArrayList<SourceLibraryItem>>(ArrayList<SourceLibraryItem>())
    private var sourceRequestId: Int64 = 0
    private var sourceLibraryRequestSeq: Int64 = 0
    private var sourceLibraryRefreshPending = false
    private var detailReturnToSource = false
    private let sourceItemSnapshots = HashMap<String, SourceItem>()
    private let sourceSnapshotOrder = ArrayList<String>()
    private let sourceMetaSnapshots = HashMap<String, ArchiveMeta>()
    private let sourceMetaOrder = ArrayList<String>()

    // ---- AI 助手（对齐 Web AssistantContext/AssistantPanel）----
    public let assistantStatus = State<AssistantStatus>(AssistantStatus())
    public let assistantOpen = State<Bool>(false)
    public let assistantMessages = State<ArrayList<AssistantMessage>>(ArrayList<AssistantMessage>())
    public let assistantSending = State<Bool>(false)
    public let assistantError = State<String>("")
    public let assistantInput = State<String>("")
    private var assistantSequence: Int64 = 0
    private let assistantStreamMutex = Mutex()
    private var assistantStreamGen: Int64 = 0
    private var assistantStreamCancel = false
    private var assistantStreamingId = ""

    // 图片：key → 状态（""=未开始/"loading"=在途/"error"=失败/"ready"=像素已就绪）
    public let imageStates = HashMap<String, State<String>>()
    private let imageMutex = Mutex()
    // 远程封面映射：remote:<fnv1a64Hex(url)> → url（工作线程 ImageWriter 按 key 取地址）。
    private let remoteImageMutex = Mutex()
    private let remoteImageUrls = HashMap<String, String>()
    private let persistSettings: (AppSettings) -> Unit

    public init(s: AppSettings, persistSettings!: (AppSettings) -> Unit = {
            _ => ()
        }, offlineCachePrewarm!: ?Future<?OfflineCache> = None) {
        settings = s
        this.offlineCachePrewarm = offlineCachePrewarm
        language = State<String>(resolveLanguage(s.languagePreference))
        homeViewMode = State<String>(normalizeHomeViewMode(s.homeViewMode))
        this.persistSettings = persistSettings
        reader = ReaderModel(s)
        readerShowInfo = State<Bool>(s.readerShowInfo)
        autoPlayIntervalSlider.value = Float32(clampAutoPlayInterval(s.readerAutoPlayInterval))
        // 像素纹理缓存 LRU 逐出回调：把被逐出 key 的加载状态复位为 ""，仍在屏的
        // widget 下帧重建时经 requestImage 重新请求/显示占位，避免对着已逐出纹理绘制空白。
        // 回调在 UI 线程触发（stage/绘制路径），直接写 State 无并发问题。
        onPixelImageEvicted = {
            k => synchronized(imageMutex) {
                match (imageStates.get(k)) {
                    case Some(st) =>
                        if (st.value == "ready") {
                            st.value = ""
                            // 诊断：就绪纹理被预算淘汰 → 状态复位 → 重新可见时需重解码。
                            pixelEvictRedecodeCount++
                            // 条漫可见区请求缓存（reader_stage.cj）须随复位失效。
                            imageResetEpoch++
                        }
                    case None => ()
                }
            }
        }
        // ReaderModel 出口接线：设置落盘、进度上报（走 worker，失败静默同旧 reportProgress）、
        // 预取（复用图片管线，并发上限由 requestImage 保证）。
        reader.onPersist = {=> this.persistSettings(settings)}
        reader.onProgress = {
            arc, page1 => match (api) {
                case Some(a) => let _ = worker.submit(
                    "progress",
                    {
                        =>
                            a.setProgress(arc, page1);
                            return page1
                    }
                )
                case None => ()
            }
        }
        // 跨 segment 预取：页属哪个档案按 arcidOfReal 取（拼接后邻居页可能属下一档案）。
        // 只预取图片页：audio/video/html 页不经图片管线展示（reader_stage/webtoon/侧栏
        // 均按同款条件过滤），预取只会拿到 4xx/5xx 或不可解码字节，且 error 态会被
        // requestImage 重复入队形成重试风暴（音频档案每翻一页全部曲目重试）。
        // 阅读页预取取高优先级：换算前就排队的缩略图/封面不能把即将翻到的页拖在后面。
        reader.onPrefetch = {
            _, indices => for (i in indices) {
                match (reader.pageAt(i)) {
                    case Some(p) =>
                        if (p.pageType == "image" || p.pageType == "") {
                            let a2 = reader.arcidOfReal(i)
                            let pid = p.id
                            requestImage("page:${a2}:${pid}", "/api/archives/${percentEncode(a2)}/page?path=${percentEncode(pid)}",
                                highPriority: true)
                        }
                    case None => ()
                }
            }
        }
        // 无缝续读出口：进入末尾虚拟页时解析候选（合集下一章 → 相关推荐），
        // seamless 开时继续取页表自动拼接；关时只解析候选供结束页卡片展示。
        reader.onAppendNext = {arcid => startAppendNext(arcid)}
        // 媒体下载出口：提交 worker 拉取页字节并落缓存目录（与图片缓存同根，
        // 按 arcid 分目录、percentEncode(pageId) 作文件名——"." 是 unreserved，
        // 扩展名得以保留）。任务名带 mediaKey 天然按媒体去重；完成经 pump 的
        // drain 分发回填 playback.onDownloaded/onFailed。
        playback.onDownload = {
            arc, pid => match (api) {
                case Some(a) =>
                    let key = playback.mediaKey // load() 先置 mediaKey 再调本回调
                    var lyricsAssetId: Int64 = 0
                    for (pageInfo in pages.value) {
                        if (pageInfo.id == pid || pageInfo.sourcePath == pid) {
                            lyricsAssetId = pageInfo.lyricsAssetId
                            break
                        }
                    }
                    let lyricAsset = lyricsAssetId
                    let dir = "${defaultCacheRoot(activeBaseUrl())}/media/${arc}"
                    let path = "${dir}/${percentEncode(pid)}"
                    let _ = worker.submit(
                        "playback:${key}",
                        {
                            =>
                                let bytes = a.pageBytes(arc, pid)
                                let dirPath = Path(dir)
                                if (!exists(dirPath)) {
                                    Directory.create(dirPath, recursive: true)
                                }
                                File.writeTo(Path(path), bytes)
                                let lyrics = if (lyricAsset > 0) {
                                    try {
                                        let lyricBytes = a.assetBytes(lyricAsset)
                                        if (lyricBytes.size <= 1048576) {
                                            String.fromUtf8(lyricBytes)
                                        } else {
                                            ""
                                        }
                                    } catch (_: Exception) {
                                        ""
                                    }
                                } else {
                                    ""
                                }
                                (key, path, lyrics)
                        }
                    )
                case None => ()
            }
        }
        // 流式音频只需单独获取体积很小的歌词资产；媒体本体不再整文件进内存。
        playback.onLyricsDownload = {
            key, assetId => match (api) {
                case Some(a) => let _ = worker.submit(
                    "lyrics:${key}",
                    {
                        =>
                            let bytes = a.assetBytes(assetId)
                            let lyrics = if (bytes.size <= 1048576) {
                                String.fromUtf8(bytes)
                            } else {
                                ""
                            }
                            (key, lyrics)
                    }
                )
                case None => ()
            }
        }
        // 外挂字幕文本：任务名带 assetId 天然多条去重；完成经 pump drain 回填
        // playback.onSubtitleDownloaded（文本体积限同歌词 1MiB）。
        playback.onSubtitleDownload = {
            key, assetId => match (api) {
                case Some(a) => let _ = worker.submit(
                    "subtitle:${key}:${assetId}",
                    {
                        =>
                            let bytes = a.assetBytes(assetId)
                            let text = if (bytes.size <= 1048576) {
                                String.fromUtf8(bytes)
                            } else {
                                ""
                            }
                            (key, assetId, text)
                    }
                )
                case None => ()
            }
        }
        playback.onSubtitleProbe = {
            key, generation, url, bearer =>
                SubtitlePerf.spanStart("subtitle_probe_e2e")
                let taskName = "subprobe:${generation}:${key}"
                match (registerSubtitleToken(taskName)) {
                    case Some(token) =>
                        let accepted = worker.submitSubtitle(taskName, {
                            => try {
                                SubtitlePerf.spanStart("subtitle_probe_ffi")
                                let streams = probeSubtitleStreams(url, bearer: bearer, cancel: token)
                                SubtitlePerf.spanEnd("subtitle_probe_ffi")
                                (key, generation, streams)
                            } finally {
                                releaseSubtitleToken(taskName, token)
                            }
                        })
                        if (!accepted) {
                            releaseSubtitleToken(taskName, token)
                        }
                    case None => ()
                }
        }
        playback.onSubtitleScan = {
            key, generation, url, bearer, stableKey =>
                SubtitlePerf.spanStart("subtitle_scan_e2e")
                let cache = subtitleCache()
                let taskName = "subscan:${generation}:${key}"
                match (registerSubtitleToken(taskName)) {
                    case Some(token) =>
                        let accepted = worker.submitSubtitle(taskName, {
                            => try {
                                (key, generation, cache.loadOrExtract(stableKey, url, bearer: bearer, cancel: token))
                            } finally {
                                releaseSubtitleToken(taskName, token)
                            }
                        })
                        if (!accepted) {
                            releaseSubtitleToken(taskName, token)
                        }
                    case None => ()
                }
        }
        playback.onSubtitleCancel = {
            key, generation => cancelSubtitleTokens(generation, key)
        }
        // html 离屏渲染出口：正文/子资源都由 worker 拉字节（Blitz 不碰网络），
        // 任务名带 pageKey 去重；完成经 pump 的 drain 分发回填 htmlPage。
        htmlPage.fetchHtml = {
            key, arc, path => match (htmlSeed) {
                case Some(seed) =>
                    // 快照/测试种子页：离线直灌，不走网络（api 可为 None）。
                    htmlPage.htmlLoaded(key, utf8BytesOf(seed))
                case None => match (api) {
                    case Some(a) => let _ = worker.submit("html:${key}", {=> (key, a.pageBytes(arc, path))})
                    case None => htmlPage.htmlFailed(key, "未连接服务器")
                }
            }
        }
        htmlPage.fetchResource = {
            key, arc, url, path => match (api) {
                case Some(a) => let _ = worker.submit("htmlres:${key}:${url}", {=> (key, url, a.pageBytes(arc, path))})
                case None =>
                    // 离线（快照种子）：即时判败，避免在途计数永不自减。
                    htmlPage.resourceFailed(key, url)
            }
        }
        // html 阅读主题随当前深浅色初始化（后续切换在 applyPendingTheme 同步）。
        applyHtmlThemeCss()
        // html 页滚到底视为读完：并入 ReaderModel 进度上报（防抖语义与翻页一致）。
        htmlPage.onHtmlRead = {
            => reader.markCurrentPageRead()
        }
        // 初始选中 active 服务器（回退首个）；api 不再在此构建——
        // 登录/恢复会话时按选中服务器的 baseUrl 现场创建。
        if (s.activeServerId.size > 0 && s.profileById(s.activeServerId).isSome()) {
            selectedServerId.value = s.activeServerId
        } else if (s.servers.size > 0) {
            selectedServerId.value = s.servers.at(0).id
        }
        probeServers()
    }

    public func showError(msg: String): Unit {
        toaster.show(msg, kind: ToastKind.Error, durationMs: 4200)
    }

    // 操作占位提示（T11：下载/加入合集/编辑/更多等按钮仅渲染，真实功能后续任务接入）。
    public func todoToast(feature: String): Unit {
        toaster.show("${feature}功能暂未实现", kind: ToastKind.Info)
    }

    // ---- 多级元数据编辑 ----

    public func openArchiveMetadataEditor(arcid: String): Unit {
        metadataEditorTankId = ""
        metadataEditorTankTitle = ""
        metadataEditorArchiveId = arcid
        metadataEditorPages.value = detailPages.value
        metadataEditorArchiveMeta.value = meta.value
        metadataEditorLevel.value = 1
        loadArchiveEditorDraft()
        metadataEditorOpen.value = true
        loadMetadataEditorPlugins()
    }

    public func openTankMetadataEditor(tankid: String): Unit {
        metadataEditorTankId = tankid
        metadataEditorArchiveId = ""
        metadataEditorArchiveMeta.value = None
        metadataEditorPages.value = ArchivePageView.empty()
        metadataEditorLevel.value = 0
        metadataThumbAssetId.value = 0
        metadataAttachments.value = ArrayList<PageAttachment>()
        metadataBackdropPickerOpen.value = false
        loadTankEditorDraft()
        metadataEditorOpen.value = true
        loadMetadataEditorPlugins()
    }

    // 卡片右键菜单「编辑」：不经过详情页，先按 id 拉取元数据/页表草稿再填充编辑器
    // （对齐 Web BaseMediaCardEditController 的行为）。
    public func openArchiveMetadataEditorFromCard(arcid: String, title: String): Unit {
        metadataEditorTankId = ""
        metadataEditorTankTitle = ""
        metadataEditorArchiveId = arcid
        metadataEditorArchiveTitle = title
        metadataEditorArchiveMeta.value = None<ArchiveMeta>
        metadataEditorPages.value = ArchivePageView.empty(arcid: arcid)
        metadataEditorLevel.value = 1
        metadataTitle.value = title
        metadataDescription.value = ""
        metadataTags.value = ""
        metadataReleaseAt.value = ""
        metadataOrderIndex.value = ""
        metadataVolumeNo.value = ""
        metadataHiddenInFiles.value = false
        metadataCoverAssetId.value = 0
        metadataBackdropAssetId.value = 0
        metadataClearlogoAssetId.value = 0
        metadataThumbAssetId.value = 0
        metadataAttachments.value = ArrayList<PageAttachment>()
        metadataBackdropPickerOpen.value = false
        metadataEditorDirty.value = false
        metadataPluginPreview.value = false
        metadataEditorOpen.value = true
        loadMetadataEditorPlugins()
        let a = api ?? return
        let lang = language.value
        let _ = worker.submitTagged("editmeta:${arcid}", lang, {=> a.metadata(arcid, lang: lang)})
        let _ = worker.submit("editfiles:${arcid}", {=> a.files(arcid)})
    }

    public func openTankMetadataEditorFromCard(tankid: String, title: String): Unit {
        metadataEditorTankId = tankid
        metadataEditorTankTitle = title
        metadataEditorArchiveId = ""
        metadataEditorArchiveMeta.value = None<ArchiveMeta>
        metadataEditorPages.value = ArchivePageView.empty()
        metadataEditorLevel.value = 0
        metadataTitle.value = title
        metadataDescription.value = ""
        metadataTags.value = ""
        metadataReleaseAt.value = ""
        metadataOrderIndex.value = ""
        metadataVolumeNo.value = ""
        metadataHiddenInFiles.value = false
        metadataCoverAssetId.value = 0
        metadataBackdropAssetId.value = 0
        metadataClearlogoAssetId.value = 0
        metadataThumbAssetId.value = 0
        metadataAttachments.value = ArrayList<PageAttachment>()
        metadataBackdropPickerOpen.value = false
        metadataEditorDirty.value = false
        metadataPluginPreview.value = false
        metadataEditorOpen.value = true
        loadMetadataEditorPlugins()
        let a = api ?? return
        let lang = language.value
        let _ = worker.submitTagged("tankedit:${tankid}", lang, {=> a.getTankoubon(tankid, lang: lang)})
    }

    public func editTankMember(item: SearchItem, volumeNo: Int64): Unit {
        metadataEditorArchiveId = item.arcid
        metadataEditorArchiveTitle = item.title
        // 从 SearchItem 投影出编辑草稿 meta（避免两份字段漂移）。
        metadataEditorArchiveMeta.value = Some(metaFromSearchItem(item))
        metadataEditorPages.value = ArchivePageView.empty(arcid: item.arcid)
        metadataEditorLevel.value = 1
        metadataTitle.value = item.title
        metadataDescription.value = item.description
        metadataTags.value = item.tagsCsv
        metadataReleaseAt.value = ""
        metadataVolumeNo.value = "${volumeNo}"
        metadataOrderIndex.value = ""
        let draftMeta = metaFromSearchItem(item)
        metadataCoverAssetId.value = draftMeta.coverAssetId
        metadataBackdropAssetId.value = draftMeta.backdropAssetId
        metadataClearlogoAssetId.value = draftMeta.clearlogoAssetId
        metadataThumbAssetId.value = 0
        metadataAttachments.value = ArrayList<PageAttachment>()
        metadataEditorDirty.value = false
        metadataPluginPreview.value = false
        let a = api ?? return
        let id = item.arcid
        let lang = language.value
        let _ = worker.submitTagged("editmeta:${id}", lang, {=> a.metadata(id, lang: lang)})
        let _ = worker.submit("editfiles:${id}", {=> a.files(id)})
    }

    public func editMetadataPage(index: Int64): Unit {
        let list = metadataEditorPages.value
        if (index < 0 || index >= list.size) {
            return
        }
        metadataEditorPageIndex = index
        metadataEditorLevel.value = 2
        let p = list[index]
        metadataTitle.value = if (p.title.size > 0 && !isPageFileFallbackTitle(p.title, p.sourcePath)) {
            p.title
        } else {
            "P.${index + 1}"
        }
        metadataDescription.value = p.description
        metadataReleaseAt.value = p.releaseAt
        metadataOrderIndex.value = "${if (p.orderIndex > 0) { p.orderIndex } else { index + 1 }}"
        metadataHiddenInFiles.value = p.hiddenInFiles
        metadataThumbAssetId.value = p.thumbAssetId
        let copied = ArrayList<PageAttachment>()
        for (att in p.attachments) {
            copied.add(att)
        }
        metadataAttachments.value = copied
        metadataEditorDirty.value = false
        metadataPluginPreview.value = false
    }

    private func isPageFileFallbackTitle(title: String, sourcePath: String): Bool {
        let normalizedTitle = title.trimAscii()
        let normalizedPath = sourcePath.trimAscii()
        if (normalizedTitle.size == 0 || normalizedTitle == normalizedPath) {
            return true
        }
        let parts = normalizedPath.split("/")
        parts.size > 0 && normalizedTitle == parts[parts.size - 1]
    }

    public func metadataEditorBackTo(level: Int64): Unit {
        if (level <= 0 && metadataEditorTankId.size > 0) {
            metadataEditorLevel.value = 0
            loadTankEditorDraft()
        } else {
            metadataEditorLevel.value = 1
            loadArchiveEditorDraft()
        }
    }

    public func closeMetadataEditor(): Unit {
        if (metadataEditorSaving.value) {
            return
        }
        metadataEditorOpen.value = false
        metadataPluginPreview.value = false
    }

    private func loadMetadataEditorPlugins(): Unit {
        if (plugins.value.size > 0 || !isAdmin.value) {
            return
        }
        let a = api ?? return
        let _ = worker.submit("set.plugins", {=> a.plugins()})
    }

    public func runMetadataEditorPlugin(namespace: String, param: String): Unit {
        if (metadataPluginRunning.value) {
            return
        }
        let targetType = if (metadataEditorLevel.value == 0) {
            "tankoubon"
        } else {
            "archive"
        }
        let targetId = if (targetType == "tankoubon") {
            metadataEditorTankId
        } else {
            metadataEditorArchiveId
        }
        if (namespace.size == 0 || targetId.size == 0) {
            showError("请选择可用的元数据插件")
            return
        }
        let a = match (api) {
            case Some(x) => x
            case None => return
        }
        metadataPluginRunning.value = true
        let _ = worker.submit("metadata-plugin:${targetType}:${targetId}", {
            => a.runMetadataPlugin(targetType, targetId, namespace, param)
        })
    }

    public func saveMetadataEditor(): Unit {
        if (metadataEditorSaving.value) {
            return
        }
        let a = api ?? return
        let title = metadataTitle.value.trimAscii()
        if (title.size == 0) {
            toaster.show("标题不能为空", kind: ToastKind.Warning)
            return
        }
        let level = metadataEditorLevel.value
        let body: String
        let target: String
        let kind: String
        var pageIndex: Int64 = -1
        if (level == 0) {
            target = metadataEditorTankId
            kind = "tank"
            body = metadataRootBodyFull(title, metadataDescription.value, metadataTags.value,
                metadataReleaseAt.value, metadataCoverAssetId.value, metadataBackdropAssetId.value,
                metadataClearlogoAssetId.value)
        } else if (level == 1) {
            target = metadataEditorArchiveId
            kind = "archive"
            body = metadataRootBodyFull(title, metadataDescription.value, metadataTags.value,
                metadataReleaseAt.value, metadataCoverAssetId.value, metadataBackdropAssetId.value,
                metadataClearlogoAssetId.value)
        } else {
            target = metadataEditorArchiveId
            kind = "page"
            pageIndex = metadataEditorPageIndex
            let list = metadataEditorPages.value
            if (pageIndex < 0 || pageIndex >= list.size) {
                return
            }
            let p = list[pageIndex]
            let order = parsePositiveInt(metadataOrderIndex.value, pageIndex + 1)
            let thumbField = if (metadataThumbAssetId.value > 0) {
                ",\"thumb\":\"${metadataThumbAssetId.value}\""
            } else {
                ""
            }
            body = "{\"pages\":[{\"page_number\":${pageIndex + 1}," +
                "\"entry_path\":${jsonQuote(p.sourcePath)},\"title\":${jsonQuote(title)}," +
                "\"description\":${jsonQuote(metadataDescription.value)}," +
                "\"release_at\":${jsonQuote(metadataReleaseAt.value.trimAscii())},\"order_index\":${order}," +
                "\"hidden_in_files\":${metadataHiddenInFiles.value}${thumbField}," +
                "\"attachments\":${metadataAttachmentsJson(metadataAttachments.value)}}]}"
        }
        if (target.size == 0) {
            return
        }
        metadataEditorSaving.value = true
        let taskName = if (kind == "page") {
            "editsave:${kind}:${target}:${pageIndex}"
        } else {
            "editsave:${kind}:${target}"
        }
        let _ = worker.submit(
            taskName,
            {
                =>
                    if (kind == "tank") {
                        a.updateTankoubonMetadata(target, body)
                    } else {
                        a.updateArchiveMetadata(target, body)
                    }
                    return target
            }
        )
    }

    private func loadTankEditorDraft(): Unit {
        match (tank.value) {
            case Some(t) =>
                metadataEditorTankTitle = t.name
                metadataTitle.value = t.name
                metadataDescription.value = t.description
                metadataTags.value = joinTags(t.tags)
                metadataReleaseAt.value = ""
                metadataCoverAssetId.value = t.coverAssetId
                metadataBackdropAssetId.value = t.backdropAssetId
                metadataClearlogoAssetId.value = t.clearlogoAssetId
            case None =>
                metadataCoverAssetId.value = 0
                metadataBackdropAssetId.value = 0
                metadataClearlogoAssetId.value = 0
        }
        metadataVolumeNo.value = ""
        metadataOrderIndex.value = ""
        metadataEditorDirty.value = false
        metadataPluginPreview.value = false
    }

    private func loadArchiveEditorDraft(): Unit {
        match (metadataEditorArchiveMeta.value) {
            case Some(m) =>
                metadataEditorArchiveTitle = m.title
                metadataTitle.value = m.title
                metadataDescription.value = m.description
                metadataTags.value = joinTags(m.tags)
                metadataReleaseAt.value = if (m.release_at > 0) {
                    formatTimestamp(m.release_at)
                } else {
                    ""
                }
                metadataCoverAssetId.value = m.coverAssetId
                metadataBackdropAssetId.value = m.backdropAssetId
                metadataClearlogoAssetId.value = m.clearlogoAssetId
            case None =>
                metadataTitle.value = metadataEditorArchiveTitle
                metadataDescription.value = ""
                metadataTags.value = ""
                metadataReleaseAt.value = ""
                metadataCoverAssetId.value = 0
                metadataBackdropAssetId.value = 0
                metadataClearlogoAssetId.value = 0
        }
        metadataOrderIndex.value = ""
        metadataEditorDirty.value = false
        metadataPluginPreview.value = false
    }

    // ---- 多服务器登录 ----
    public let selectedServerId = State<String>("")
    public let totpChallengeId = State<String>("") // 空串=无 TOTP 挑战
    public let testConnResult = State<String>("") // ""=无 "testing"=在途 "ok"=成功 其余=错误文案
    public let serverModalOpen = State<Bool>(false)
    public let deleteConfirmId = State<String>("") // 删除二次确认：首击置 id，再击执行
    public let serversVersion = State<Int64>(0) // settings.servers 变更计数，驱动列表重绘
    public var editingServerId: String = "" // 编辑弹窗目标；空串=新增
    public let loginError = State<String>("") // 登录/TOTP 内联错误条（空串=无），替代 toast

    // 在线状态探测：id → 状态（""=未知/在途 "online" "offline"），登录页卡片状态点用。
    // 无认证调 /api/info；任务名 probe:<id> 由 worker 在途去重，失败静默只落状态。
    public let probeStates = HashMap<String, State<String>>()
    private let probeMutex = Mutex()

    public func probeState(id: String): State<String> {
        synchronized(probeMutex) {
            match (probeStates.get(id)) {
                case Some(st) => return st
                case None =>
                    let st = State<String>("")
                    probeStates[id] = st
                    return st
            }
        }
    }

    // 探测全部服务器在线状态（登录页进场/列表变更后调用）。
    // 探测用 LanluApi 是即用即弃的短生命周期实例（各含一个连接池），用完必须 close，
    // 否则每次探测泄漏一个连接池（#31）。connect 超时用设置项
    // probeConnectTimeoutSec（任务E持久化，默认 5s 保守值，#21）：qwest 原生支持
    // TCP connect 超时，失效地址不再拖满 worker 池。
    public func probeServers(): Unit {
        for (p in settings.servers) {
            let id = p.id
            let _ = worker.submit(
                "probe:${id}",
                {
                    =>
                        let probeApi = LanluApi(p.baseUrl,
                            connectTimeout: Some(Duration.second * settings.probeConnectTimeoutSec))
                        try {
                            let _ = probeApi.info()
                            return id
                        } finally {
                            probeApi.close()
                        }
                }
            )
        }
    }

    // ---- 会话 ----

    public func selectedProfile(): ?ServerProfile {
        settings.profileById(selectedServerId.value)
    }

    // 切换选中服务器：复位 TOTP/删除确认态；有已存会话则静默恢复（成功直接进书库，
    // 失败由 handleError 的 "me" 分支清 token 落回表单）。
    public func selectServer(id: String): Unit {
        if (selectedServerId.value == id) {
            return
        }
        selectedServerId.value = id
        totpChallengeId.value = ""
        deleteConfirmId.value = ""
        loginError.value = ""
        loginAvatarName.value = ""
        loginAvatarPendingProfile = ""
        loginAvatarPendingName = ""
        loginAvatarDueMs = -1
        match (settings.profileById(id)) {
            case Some(p) =>
                if (p.token.size > 0) {
                    resumeProfile(p)
                }
            case None => ()
        }
    }

    private func resumeProfile(p: ServerProfile): Unit {
        let a = LanluApi(p.baseUrl, connectTimeout: Some(Duration.second * settings.probeConnectTimeoutSec),
            offlineCache: offlineCacheFor(), serverHash: fnv1a64Hex(p.baseUrl),
            accountScope: offlineAccountScope(p.id, p.username, p.token), onOfflineFallback: {=> offlineNotice.mark()})
        a.setToken(p.token)
        api = a
        let _ = worker.submit(
            "me",
            {
                =>
                    // LANLU_PERF 打点：me RPC 实际执行耗时（区分"RPC 慢"与 API 池排队）。
                    let rpcT0 = MonoTime.now()
                    let d = a.me()
                    if (SubtitlePerf.enabled()) {
                        SubtitlePerf.sampleUs("me_rpc_us", (MonoTime.now() - rpcT0).toMicroseconds())
                    }
                    d
            }
        )
    }

    public func tryResumeSession(): Unit {
        match (settings.activeProfile()) {
            case Some(p) =>
                if (p.token.size > 0) {
                    resumeProfile(p)
                }
            case None => ()
        }
    }

    // 登录选中服务器。TotpRequired 不视为失败：任务内捕获后把 challengeId 放在元组第 4 位
    // 回传（worker 的 error 通道只有 String，带不了 challengeId），dispatch 据此切 TOTP 表单。
    private var pendingLoginUsername = ""

    // 登录页用户名输入 → 400ms 防抖后预取头像（对齐 Web login page）。视图每次构建调用，
    // 变更计时器由 pump/nextPumpTimerMs 驱动，不依赖额外定时线程。
    public func noteLoginAvatarInput(profileId: String, username: String): Unit {
        let name = username.trimAscii()
        if (name.size == 0) {
            loginAvatarPendingProfile = ""
            loginAvatarPendingName = ""
            loginAvatarDueMs = -1
            if (loginAvatarName.value.size > 0) {
                loginAvatarName.value = ""
            }
            return
        }
        if (name == loginAvatarName.value || (profileId == loginAvatarPendingProfile && name == loginAvatarPendingName)) {
            return
        }
        loginAvatarPendingProfile = profileId
        loginAvatarPendingName = name
        loginAvatarDueMs = reader.clock() + 400
    }

    private func pollLoginAvatarDebounce(): Unit {
        if (loginAvatarDueMs < 0) {
            return
        }
        if (reader.clock() < loginAvatarDueMs) {
            return
        }
        let pid = loginAvatarPendingProfile
        let name = loginAvatarPendingName
        loginAvatarPendingProfile = ""
        loginAvatarPendingName = ""
        loginAvatarDueMs = -1
        let onLogin = match (page.value) {
            case Page.Login => true
            case _ => false
        }
        if (!onLogin || pid.size == 0 || name.size == 0) {
            return
        }
        loginAvatarName.value = name
        requestImage("avatar:${pid}:${name}", "/api/auth/avatar/${percentEncode(name)}")
    }

    public func loginSelected(user: String, pass: String): Unit {
        let p = match (selectedProfile()) {
            case Some(x) => x
            case None => return
        }
        let a = LanluApi(p.baseUrl, connectTimeout: Some(Duration.second * settings.probeConnectTimeoutSec),
            offlineCache: offlineCacheFor(), serverHash: fnv1a64Hex(p.baseUrl),
            accountScope: offlineAccountScope(p.id, user, ""), onOfflineFallback: {=> offlineNotice.mark()})
        pendingLoginUsername = user
        loading.value = true
        loginError.value = ""
        let sid = p.id
        let ok = worker.submit(
            "login",
            {
                =>
                // a 的所有权只随成功结果（含 TOTP 挑战）转交给 dispatch；
                // 任务抛错时 a 无人接管，必须就地 close，否则每次失败登录泄漏一个连接池（#31）。
                try {
                    let _ = a.info() // 先探测：非 lanlu 服务/地址错误会在这里抛错
                    try {
                        let d = a.login(user, pass)
                        a.setAccountScope(offlineAccountScope(sid, d.username, ""))
                        return (a, d, sid, "")
                    } catch (e: TotpRequired) {
                        return (a, LoginData(), sid, e.challengeId)
                    }
                } catch (e: Exception) {
                    a.close()
                    throw e
                }
            }
        )
        // 同名任务在途（快速重复登录）时 submit 去重返回 false：闭包不会执行，a 就地 close（#31）。
        if (!ok) {
            a.close()
        }
    }

    public func verifyTotp(code: String, recoveryCode: String): Unit {
        let p = match (selectedProfile()) {
            case Some(x) => x
            case None => return
        }
        let cid = totpChallengeId.value
        if (cid.size == 0) {
            return
        }
        let a = LanluApi(p.baseUrl, connectTimeout: Some(Duration.second * settings.probeConnectTimeoutSec),
            offlineCache: offlineCacheFor(), serverHash: fnv1a64Hex(p.baseUrl),
            accountScope: offlineAccountScope(p.id, pendingLoginUsername, p.token),
            onOfflineFallback: {=> offlineNotice.mark()})
        loading.value = true
        loginError.value = ""
        let sid = p.id
        let ok = worker.submit(
            "login-totp",
            {
                =>
                // 同 login：a 只随成功结果转交 dispatch，抛错路径就地 close（#31）。
                try {
                    let d = a.verifyTotpLogin(cid, code, recoveryCode)
                    a.setAccountScope(offlineAccountScope(sid, d.username, ""))
                    return (a, d, sid, "")
                } catch (e: Exception) {
                    a.close()
                    throw e
                }
            }
        )
        // 同名任务在途时 submit 去重返回 false：闭包不会执行，a 就地 close（#31）。
        if (!ok) {
            a.close()
        }
    }

    public func dismissTotp(): Unit {
        totpChallengeId.value = ""
        loginError.value = ""
        pendingLoginUsername = ""
    }

    public func openServerModal(editId: String): Unit {
        editingServerId = editId
        testConnResult.value = ""
        serverModalOpen.value = true
    }

    public func saveServer(name: String, url: String): Unit {
        let norm = normalizeServerUrl(url)
        if (norm.size == 0) {
            testConnResult.value = "请输入服务器地址"
            return
        }
        let p = settings.upsertServer(editingServerId, name, norm)
        persistSettings(settings)
        serversVersion.value = serversVersion.value + 1
        serverModalOpen.value = false
        selectedServerId.value = p.id
        probeServers()
    }

    // 删除二次确认：首击进入确认态（按钮变「确认删除」），再击执行；切服/选卡会复位确认态。
    public func requestDeleteServer(id: String): Unit {
        if (deleteConfirmId.value != id) {
            deleteConfirmId.value = id
            return
        }
        settings.deleteServer(id)
        persistSettings(settings)
        deleteConfirmId.value = ""
        serversVersion.value = serversVersion.value + 1
        if (selectedServerId.value == id) {
            selectedServerId.value = if (settings.servers.size > 0) {
                settings.servers.at(0).id
            } else {
                ""
            }
        }
    }

    public func testConnection(url: String): Unit {
        let norm = normalizeServerUrl(url)
        if (norm.size == 0) {
            testConnResult.value = "请输入服务器地址"
            return
        }
        testConnResult.value = "testing"
        // 即用即弃的测试实例（含连接池），try/finally 保证成败都 close（#31）。
        let _ = worker.submit(
            "testconn",
            {
                =>
                    let testApi = LanluApi(norm, connectTimeout: Some(Duration.second * settings.probeConnectTimeoutSec))
                    try {
                        return testApi.info()
                    } finally {
                        testApi.close()
                    }
            }
        )
    }

    // 同步 login/me 返回的账号资料并请求头像图片（key 与封面同走 asset 管线）。
    private func applyAccountIdentity(d: LoginData): Unit {
        isAdmin.value = d.isAdmin
        if (d.userId > 0) {
            accountUserId.value = d.userId
        }
        avatarAssetId.value = d.avatarAssetId
        if (d.avatarAssetId > 0) {
            requestImage("asset:${d.avatarAssetId}", "/api/assets/${d.avatarAssetId}")
        }
    }

    // 登出：清 active profile 的 token（服务器条目保留）并复位图片/纹理缓存——
    // 换账号重新登录可能落到另一台服务器，旧服务器的 staged/纹理残留会导致串图
    //（与换服登录同款清理，顺序：先路径纹理、后像素纹理（纹理→staged），见 clearCache）。
    public func logout(): Unit {
        // 撤销服务端当前会话（对齐 Web AuthService.logout）。用独立客户端在后台执行，
        // 不阻塞 UI 退出，也不受随后旧 API 连接池关闭影响；失败/离线不阻断本地登出。
        let oldToken = match (settings.activeProfile()) {
            case Some(p) => p.token
            case None => settings.token
        }
        let oldBase = match (settings.activeProfile()) {
            case Some(p) => p.baseUrl
            case None => settings.serverUrl
        }
        if (oldToken.size > 0 && oldBase.size > 0) {
            let revokeApi = LanluApi(oldBase, connectTimeout: Some(Duration.second * 2))
            revokeApi.setToken(oldToken)
            let _ = spawn {
                try {
                    revokeApi.logout()
                } catch (_: Exception) {
                    ()
                } finally {
                    revokeApi.close()
                }
            }
        }
        match (settings.activeProfile()) {
            case Some(p) => p.token = ""
            case None => ()
        }
        persistSettings(settings)
        clearImageCache() // cui 路径纹理缓存（按文件路径解码的 GPU 纹理）
        clearPixelImages() // cui 像素纹理缓存（含已建纹理与 staged 像素）
        synchronized(imageMutex) {
            imageStates.clear()
        }
        isAdmin.value = false
        accountUserId.value = 0
        avatarAssetId.value = 0
        loginAvatarName.value = ""
        loginAvatarPendingProfile = ""
        loginAvatarPendingName = ""
        loginAvatarDueMs = -1
        assistantResetSession()
        // 会话终止后旧 API 实例（含连接池与 Bearer token）必须丢弃，
        // 否则全局 401 登出后模型仍持有一个已失效的客户端。
        match (api) {
            case Some(a) =>
                api = None
                a.close()
            case None => ()
        }
        navigate(Page.Login)
    }

    // ---- 书库查询（即时应用语义：状态变更即写 query 并查询，无「应用」按钮）----

    // 查询入口：把索引/开关状态同步进 query（query.filter 例外——它只由搜索按钮写入，
    // 本函数不同步 searchText，否则侧栏/排序的即时应用会把未提交的输入框文本一并提交）。
    public func submitSearch(page: Int64): Unit {
        query.page = page
        let a = api ?? return
        let sortField = SEARCH_SORT_FIELDS[sortIndex.value]
        query.sortby = sortField
        query.order = if (orderIndex.value == 0) {
            "asc"
        } else {
            "desc"
        }
        query.categoryId = selectedCategoryId()
        query.dateFrom = dateFrom.value
        query.dateTo = dateTo.value
        query.favoriteonly = favOnly.value
        query.newonly = newOnly.value
        query.untaggedonly = untaggedOnly.value
        query.groupbyTanks = tankGroupOn()
        query.lang = language.value
        loading.value = true
        let q = query
        let _ = worker.submitBulk("search", query.lang, {=> a.search(q)})
    }

    // ---- 书架（library-redesign.html）----

    // 页面过渡入口：不立即切页，先置 pending 标志，让 PageTransition 在下一帧
    // 捕获旧页面（GPU 快照）后调 commitPendingPage() 真正切页，产生 200ms 交叉
    // 淡化。同页（含参数相同）不播过渡；快照播种/测试直接赋 page.value 跳过动画。
    public func navigate(target: Page): Unit {
        if (pageEquals(page.value, target)) {
            return
        }
        pendingPage = Some(target)
        pageTransitionPending = true
    }

    // PageTransition 捕获旧帧后调用：提交挂起的页面切换。
    public func commitPendingPage(): Unit {
        match (pendingPage) {
            case Some(p) =>
                page.value = p
                pendingPage = None
            case None => ()
        }
    }

    public func openHome(): Unit {
        exitSelection()
        clearAutocomplete()
        detailReturnToShelf = false
        detailReturnToSource = false
        navigate(Page.Library)
    }

    public func openSources(): Unit {
        exitSelection()
        clearAutocomplete()
        sourceExitSelection()
        detailReturnToShelf = false
        detailReturnToSource = false
        navigate(Page.Source)
        ensureSourcePageLoaded()
    }

    public func openShelf(): Unit {
        exitSelection()
        clearAutocomplete()
        detailReturnToSource = false
        navigate(Page.Shelf)
        if (shelfTab.value == 0) {
            if (!shelfFavoritesLoaded) {
                loadShelfFavorites()
            }
        } else if (!shelfHistoryLoaded) {
            loadShelfHistory()
        }
    }

    public func isShelfContext(): Bool {
        match (page.value) {
            case Page.Shelf => true
            case Page.Source => false
            case Page.Detail(_) | Page.Tank(_) | Page.Reader(_, _) => detailReturnToShelf
            case _ => false
        }
    }

    private func setDetailOrigin(fromShelf: Bool, fromSource: Bool): Unit {
        detailReturnToShelf = fromShelf
        detailReturnToSource = fromSource
    }

    // 顶栏导航选中项：0 首页 / 1 书架 / 2 在线源。
    public func navIndex(): Int64 {
        match (page.value) {
            case Page.Shelf => 1
            case Page.Source => 2
            case Page.Detail(_) | Page.Tank(_) | Page.Reader(_, _) =>
                if (detailReturnToShelf) {
                    1
                } else if (detailReturnToSource) {
                    2
                } else {
                    0
                }
            case _ => 0
        }
    }

    public func leaveDetailOrSettings(): Unit {
        exitSelection()
        match (page.value) {
            case Page.Detail(_) | Page.Tank(_) =>
                if (detailReturnToShelf) {
                    openShelf()
                } else if (detailReturnToSource) {
                    openSources()
                } else {
                    openHome()
                }
            case _ => openHome()
        }
    }

    public func selectShelfTab(index: Int64): Unit {
        let next = if (index == 1) {
            1
        } else {
            0
        }
        if (shelfTab.value == next) {
            return
        }
        shelfTab.value = next
        if (next == 0) {
            if (!shelfFavoritesLoaded) {
                loadShelfFavorites()
            }
        } else if (!shelfHistoryLoaded) {
            loadShelfHistory()
        }
    }

    public func toggleShelfFilter(index: Int64): Unit {
        shelfFilter.value = if (shelfFilter.value == index) {
            0
        } else {
            index
        }
    }

    public func setShelfSort(index: Int64): Unit {
        if (shelfTab.value == 0) {
            if (shelfFavoriteSortIndex.value == index) {
                return
            }
            shelfFavoriteSortIndex.value = index
            loadShelfFavorites()
        } else {
            if (shelfHistorySortIndex.value == index) {
                return
            }
            shelfHistorySortIndex.value = index
            loadShelfHistory()
        }
    }

    /// 让书架派生缓存失效（收藏/历史列表被替换，或就地刷新后调用）。
    public func invalidateShelfDerived(): Unit {
        shelfDerivedCache = None
        shelfDerivedCacheKey = ""
    }

    /// 取书架派生数据：命中缓存时不再遍历 SearchItemView（也就没有 RocksDB 点查）。
    /// key 由调用方按「Tab/搜索词/过滤/排序/列表尺寸」拼出，条件变化自然失效。
    public func shelfDerived(key: String, compute: () -> ShelfDerived): ShelfDerived {
        if (shelfDerivedCacheKey == key) {
            match (shelfDerivedCache) {
                case Some(v) => return v
                case None => ()
            }
        }
        let fresh = compute()
        shelfDerivedCache = Some(fresh)
        shelfDerivedCacheKey = key
        return fresh
    }

    public func refreshShelf(): Unit {
        if (shelfTab.value == 0) {
            loadShelfFavorites()
        } else {
            loadShelfHistory()
        }
    }

    private func loadShelfFavorites(): Unit {
        let a = api ?? return
        let q = SearchQuery()
        q.favoriteonly = true
        q.groupbyTanks = true
        q.pageSize = 1000
        q.lang = language.value
        match (shelfFavoriteSortIndex.value) {
            case 1 =>
                q.sortby = "title"
                q.order = "asc"
            case 2 =>
                q.sortby = "pagecount"
                q.order = "desc"
            case _ =>
                q.sortby = "created_at"
                q.order = "desc"
        }
        shelfFavoritesLoading.value = true
        shelfFavoritesFailed.value = false
        let _ = worker.submitBulk("shelf:favorites", q.lang, {=> a.search(q)})
    }

    private func loadShelfHistory(): Unit {
        let a = api ?? return
        let q = SearchQuery()
        q.pageSize = 1000
        q.lang = language.value
        match (shelfHistorySortIndex.value) {
            case 1 =>
                q.sortby = "title"
                q.order = "asc"
            case 2 =>
                q.sortby = "pagecount"
                q.order = "desc"
            case _ =>
                q.sortby = "lastread"
                q.order = "desc"
        }
        shelfHistoryLoading.value = true
        shelfHistoryFailed.value = false
        let _ = worker.submitBulk("shelf:history", q.lang, {=> a.search(q)})
    }

    // 浏览模式 ⟺ 无搜索词、无侧栏过滤（收藏/未读/无标签均关）、未选分类、未「查看更多」出站。
    // 模式是派生态而非独立状态：任何动作改完状态后经 applyFilters 收束。
    // browseExited 是唯一例外：横排行的「查看更多」（继续阅读/新到）不带任何过滤条件，
    // 派生规则表达不了"进站看网格"，故显式记录；侧栏点选/提交搜索词时复位（见下）。
    private var browseExited = false

    // 改名请求在途时暂存目标用户名：act.cred 成功后用它同步本地会话并落盘。
    private var pendingCredUsername = ""
    // 改密成功后服务端会撤销全部会话，act.cred 到货时按 Web 行为登出回登录页。
    private var pendingCredLogout = false

    // 浏览行分批加载（启动风暴缓解）：先行行立即提交，分类行按批补发，
    // 每批最多 ROW_BATCH_SIZE 个在途，前一批落盘（成功/失败都算）后补下一批，
    // 避免启动瞬间 ~10 个 search 同时打服务器。
    private let ROW_BATCH_SIZE: Int64 = 3
    private var pendingRows = ArrayList<BrowseRow>()
    private var runningRowTasks: Int64 = 0

    public func isBrowseMode(): Bool {
        !browseExited && query.filter.size == 0 && !favOnly.value && !newOnly.value && !untaggedOnly.value &&
            dateFrom.value.size == 0 && dateTo.value.size == 0 && categoryIndex.value == 0
    }

    // 首页落地态只有「分类行」模式展示横排行；其余视图模式（masonry/list/tweet/channel）
    // 按 Web resolveHomeViewSurface 走档案结果流（同 searchContent 渲染与分页）。
    public func showsCategoryRows(): Bool {
        isBrowseMode() && homeViewMode.value == "category-rows"
    }

    // 标题栏筛选钮入口：每次打开都以当前已应用条件重建草稿，确保取消后再次打开不残留。
    public func openAdvancedFilter(): Unit {
        advancedSortIndex.value = sortIndex.value
        advancedOrderIndex.value = orderIndex.value
        advancedFavOnly.value = favOnly.value
        advancedNewOnly.value = newOnly.value
        advancedUntaggedOnly.value = untaggedOnly.value
        advancedTankGroupIndex.value = tankGroupIndex.value
        advancedDateFrom.value = dateFrom.value
        advancedDateTo.value = dateTo.value
        advancedFilterOpen.value = true
    }

    // 应用高级筛选后明确进入结果网格；即使只改变排序，也应与 frontend 的筛选动作一致地发起查询。
    public func applyAdvancedFilter(): Unit {
        sortIndex.value = advancedSortIndex.value
        orderIndex.value = advancedOrderIndex.value
        favOnly.value = advancedFavOnly.value
        newOnly.value = advancedNewOnly.value
        untaggedOnly.value = advancedUntaggedOnly.value
        tankGroupIndex.value = advancedTankGroupIndex.value
        dateFrom.value = advancedDateFrom.value.trimAscii()
        dateTo.value = advancedDateTo.value.trimAscii()
        query.dateFrom = dateFrom.value
        query.dateTo = dateTo.value
        browseExited = true
        advancedFilterOpen.value = false
        submitSearch(1)
    }

    // 重置只清高级筛选条件，保留搜索词与当前分类；无搜索/分类时回到书库浏览视图。
    // 排序/方向回默认（创建时间、降序）。
    public func resetAdvancedFilter(): Unit {
        let tankGroupingChanged = tankGroupIndex.value != 0
        sortIndex.value = 1
        orderIndex.value = 1
        favOnly.value = false
        newOnly.value = false
        untaggedOnly.value = false
        tankGroupIndex.value = 0
        dateFrom.value = ""
        dateTo.value = ""
        query.dateFrom = ""
        query.dateTo = ""
        advancedFilterOpen.value = false
        browseExited = false
        if (showsCategoryRows()) {
            if (tankGroupingChanged) {
                for (r in browseRows.value) {
                    r.requested = false
                }
                loadBrowseRows()
            }
        } else {
            submitSearch(1)
        }
    }

    // 合集聚合开关：index 0 = 开（与 ui 的 TANK_GROUP_LABELS 同步）。
    public func tankGroupOn(): Bool {
        tankGroupIndex.value == 0
    }

    // 合集聚合开关变更：结果集规格变了——搜索/过滤模式立即重查；浏览模式各行按新规格
    // 重取（requested 复位后 loadBrowseRows 会对未请求行重新提交任务）。
    public func applyTankGroupChange(): Unit {
        if (showsCategoryRows()) {
            for (r in browseRows.value) {
                r.requested = false
            }
            loadBrowseRows()
        } else {
            submitSearch(1)
        }
    }

    // 即时应用收束：浏览模式下排序/方向对分类行同样生效——复位所有行并按新规格重取
    // （resume 行仍按最近阅读倒序、random 行仍随机，见 submitRowTask）；搜索/过滤模式
    // 立即回第 1 页查询。
    public func applyFilters(): Unit {
        if (showsCategoryRows()) {
            for (r in browseRows.value) {
                r.requested = false
            }
            loadBrowseRows()
            return
        }
        submitSearch(1)
    }

    // 侧栏「浏览」分组点击（互斥单选）：0=全部 1=仅收藏 2=仅未读 3=仅无标签。
    // 「全部」同时取消分类选择——它是回到浏览模式的总复位（搜索词需另行清空）。
    public func selectBrowseFilter(kind: Int64): Unit {
        browseExited = false
        favOnly.value = (kind == 1)
        newOnly.value = (kind == 2)
        untaggedOnly.value = (kind == 3)
        if (kind == 0) {
            categoryIndex.value = 0
            dateFrom.value = ""
            dateTo.value = ""
        }
        applyFilters()
    }

    // 工具条「搜索」：写入关键词并收束查询；清空词后搜索即回浏览模式（复位出站标记）。
    public func submitFilter(): Unit {
        clearAutocomplete()
        match (page.value) {
            // 书架搜索由 shelfSearchText 即时、本地过滤；Enter 只负责收起补全。
            case Page.Shelf => return
            case _ => ()
        }
        browseExited = false
        query.filter = searchText.value
        applyFilters()
    }

    // 顶栏只在 220ms UI 防抖到期后调本函数。任务带递增 id，先发后至的旧响应
    // 不会覆盖新输入的建议。
    public func requestAutocomplete(rawQuery: String): Unit {
        let queryText = rawQuery.trimAscii()
        let a = api ?? return clearAutocomplete()
        if (queryText.size == 0) {
            clearAutocomplete()
            return
        }
        autocompleteRequestId += 1
        let requestId = autocompleteRequestId
        let taskName = "autocomplete:${requestId}"
        autocompleteTaskName = taskName
        autocompleteQuery.value = queryText
        autocompleteSuggestions.value = ArrayList<TagSuggestion>()
        autocompleteLoading.value = true
        autocompleteVisible.value = true
        let lang = language.value
        let _ = worker.submitTagged(taskName, lang,
            {=> (requestId, queryText, a.tagAutocomplete(queryText, 10, lang: lang))})
    }

    public func dismissAutocomplete(): Unit {
        autocompleteVisible.value = false
    }

    public func clearAutocomplete(): Unit {
        autocompleteRequestId += 1
        autocompleteTaskName = ""
        autocompleteQuery.value = ""
        autocompleteSuggestions.value = ArrayList<TagSuggestion>()
        autocompleteLoading.value = false
        autocompleteVisible.value = false
    }

    // 横排行「查看更多」（继续阅读）：把行的排序规格搬进主查询并切到
    // 搜索/过滤模式网格。行不带过滤条件，只能靠 browseExited 显式出站。
    public func viewAllRow(key: String): Unit {
        if (key == "resume") {
            sortIndex.value = 3 // SEARCH_SORT_FIELDS 的 lastread（与 ui SORT_LABELS 同步）
            orderIndex.value = 1
        } else {
            return
        }
        browseExited = true
        submitSearch(1)
    }

    // 侧栏分类点击：0=全部分类；取消选择走「全部」（点击幂等，不做再次点击取消）。
    public func selectCategory(index: Int64): Unit {
        if (categoryIndex.value == index) {
            return
        }
        categoryIndex.value = index
        applyFilters()
    }

    // 浏览模式分类行「查看更多 ›」：选中该分类并切搜索/过滤模式。
    public func openCategory(catid: String): Unit {
        let cats = categories.value
        var i = 0
        while (i < cats.size) {
            if (cats[i].catid == catid) {
                selectCategory(i + 1)
                return
            }
            i++
        }
    }

    // 当前选中分类 id；0 或越界（换服后分类变短）按“全部分类”返回空串。
    public func selectedCategoryId(): String {
        let idx = categoryIndex.value
        if (idx <= 0 || idx > categories.value.size) {
            return ""
        }
        categories.value[idx - 1].catid
    }

    // 分类列表：登录/恢复会话成功后加载，供侧栏分类分组与浏览模式分类行使用。
    public func loadCategories(): Unit {
        let a = api ?? return
        let _ = worker.submit("categories", {=> a.categories()})
    }


    // ==================== 在线源与来源库 ====================

    public func selectedSourcePlugin(): String {
        let ps = sourcePlugins.value
        let idx = sourcePluginIndex.value
        if (idx < 0 || idx >= ps.size) {
            return ""
        }
        ps[idx].namespace
    }

    public func ensureSourcePageLoaded(): Unit {
        if (api.isNone()) {
            return
        }
        if (!sourcePluginsLoaded.value && !sourcePluginsLoading.value) {
            loadSourcePlugins()
            return
        }
        if (sourcePluginsLoaded.value && !sourceLoaded.value && !sourceLoading.value) {
            if (selectedSourcePlugin().size > 0 && sourceFilters.value.size == 0) {
                loadSourceFilters(selectedSourcePlugin())
            }
            if (selectedSourcePlugin().size > 0) {
                browseSource(1)
            }
        }
    }

    public func loadSourcePlugins(): Unit {
        let a = api ?? return
        if (sourcePluginsLoading.value) {
            return
        }
        sourcePluginsLoading.value = true
        let _ = worker.submit("source:plugins", {=> a.sourcePlugins()})
    }

    private func sourceEnterPlugin(ns: String): Unit {
        sourceSearchText.value = ""
        sourcePage.value = 1
        sourceHasNext.value = false
        sourceItems.value = ArrayList<SourceItem>()
        sourceError.value = ""
        sourceLoaded.value = false
        sourceSelectionMode.value = false
        sourceSelected.value = HashSet<String>()
        sourceFilterValues.value = HashMap<String, String>()
        sourceFilters.value = ArrayList<SourceFilter>()
        loadSourceFilters(ns)
        browseSource(1)
    }

    public func sourceSelectPlugin(index: Int64): Unit {
        let ps = sourcePlugins.value
        if (index < 0 || index >= ps.size || index == sourcePluginIndex.value) {
            return
        }
        sourcePluginIndex.value = index
        sourceEnterPlugin(ps[index].namespace)
    }

    private func loadSourceFilters(ns: String): Unit {
        let a = api ?? return
        let _ = worker.submit("source:filters:${ns}", {=> a.sourceFilters(ns)})
    }

    private func sourceFilterValue(key: String): String {
        match (sourceFilterValues.value.get(key)) {
            case Some(v) => v
            case None => ""
        }
    }

    private func sourceBrowseParamsJson(includeQuery: Bool, page: Int64): String {
        let sb = StringBuilder()
        sb.append("{\"page\":${page}")
        if (includeQuery) {
            sb.append(",\"query\":${jsonQuote(sourceSearchText.value.trimAscii())}")
        }
        sb.append(",\"sort\":\"date\"")
        for ((k, v) in sourceFilterValues.value) {
            if (v.size > 0) {
                sb.append(",${jsonQuote(k)}:${jsonQuote(v)}")
            }
        }
        sb.append("}")
        sb.toString()
    }

    public func browseSource(page: Int64): Unit {
        let a = api ?? return
        let ns = selectedSourcePlugin()
        if (ns.size == 0) {
            return
        }
        let query = sourceSearchText.value.trimAscii()
        let params = sourceBrowseParamsJson(query.size > 0, page)
        sourceRequestId += 1
        let reqId = sourceRequestId
        sourcePage.value = page
        sourceLoading.value = true
        sourceLoaded.value = true
        sourceError.value = ""
        let _ = worker.submitBulk(
            "source:browse:${reqId}",
            language.value,
            {
                =>
                    let res = if (query.size > 0) {
                        a.sourceSearch(ns, params)
                    } else {
                        a.sourceHome(ns, params)
                    }
                    (reqId, page, res)
            }
        )
    }

    public func sourceSubmitSearch(): Unit {
        browseSource(1)
    }

    public func sourceRefresh(): Unit {
        browseSource(sourcePage.value)
    }

    public func sourcePrevPage(): Unit {
        if (sourcePage.value > 1) {
            browseSource(sourcePage.value - 1)
        }
    }

    public func sourceNextPage(): Unit {
        if (sourceHasNext.value) {
            browseSource(sourcePage.value + 1)
        }
    }

    public func setSourceFilterValue(key: String, value: String): Unit {
        let next = HashMap<String, String>()
        for ((k, v) in sourceFilterValues.value) {
            next[k] = v
        }
        if (value.size == 0) {
            if (next.contains(key)) {
                next.remove(key)
            }
        } else {
            next[key] = value
        }
        sourceFilterValues.value = next
        browseSource(1)
    }

    public func toggleSourceMultiFilter(key: String, optionValue: String): Unit {
        let current = sourceFilterValue(key)
        let values = ArrayList<String>()
        if (current.size > 0) {
            for (part in current.split(",")) {
                let t = part.trimAscii()
                if (t.size > 0) {
                    values.add(t)
                }
            }
        }
        let nextValues = ArrayList<String>()
        var existed = false
        for (v in values) {
            if (v == optionValue) {
                existed = true
            } else {
                nextValues.add(v)
            }
        }
        if (!existed) {
            nextValues.add(optionValue)
        }
        setSourceFilterValue(key, joinStringList(nextValues))
    }

    public func toggleSourceFlagFilter(key: String): Unit {
        let current = sourceFilterValue(key)
        setSourceFilterValue(key, if (current == "1") {
            ""
        } else {
            "1"
        })
    }

    public func setSourceRangeFilter(key: String, minValue: String, maxValue: String): Unit {
        let minText = minValue.trimAscii()
        let maxText = maxValue.trimAscii()
        if (minText.size == 0 && maxText.size == 0) {
            setSourceFilterValue(key, "")
        } else {
            setSourceFilterValue(key, "${minText},${maxText}")
        }
    }

    public func clearSourceFilters(): Unit {
        if (sourceFilterValues.value.size == 0) {
            return
        }
        sourceFilterValues.value = HashMap<String, String>()
        browseSource(1)
    }

    public func sourceItemKey(item: SourceItem): String {
        "${item.sourceNamespace}:${item.remoteId}"
    }

    public func sourceEnterSelection(): Unit {
        if (sourceItems.value.size == 0) {
            return
        }
        sourceSelectionMode.value = true
        sourceSelected.value = HashSet<String>()
    }

    public func sourceExitSelection(): Unit {
        sourceSelectionMode.value = false
        sourceSelected.value = HashSet<String>()
    }

    public func sourceToggleSelected(key: String): Unit {
        if (sourceSelected.value.contains(key)) {
            sourceSelected.value.remove(key)
        } else {
            sourceSelected.value.add(key)
        }
        sourceSelected.value = sourceSelected.value
    }

    public func sourceSelectAll(): Unit {
        let next = HashSet<String>()
        for (item in sourceItems.value) {
            next.add(sourceItemKey(item))
        }
        sourceSelected.value = next
    }

    public func sourceSelectedCount(): Int64 {
        sourceSelected.value.size
    }

    public func sourceIsSelected(key: String): Bool {
        sourceSelected.value.contains(key)
    }

    public func sourceOpenAddDialog(item: SourceItem): Unit {
        let list = ArrayList<SourceItem>()
        list.add(item)
        sourceOpenAddItems(list)
    }

    public func sourceOpenBatchAdd(): Unit {
        let selected = sourceSelected.value
        let targets = ArrayList<SourceItem>()
        for (item in sourceItems.value) {
            if (selected.contains(sourceItemKey(item))) {
                targets.add(item)
            }
        }
        if (targets.size == 0) {
            return
        }
        sourceOpenAddItems(targets)
    }

    // 详情页（在线源档案）「添加到分类」：从 ArchiveMeta 构造来源条目并复用分类选择弹窗。
    public func sourceOpenAddForMeta(meta: ArchiveMeta): Unit {
        let ns = sourceNamespace(meta.arcid)
        let remote = sourceRemoteId(meta.arcid)
        if (ns.size == 0 || remote.size == 0) {
            showError("无效的在线源条目")
            return
        }
        let item = SourceItem()
        item.sourceNamespace = ns
        item.remoteId = remote
        item.kind = "archive"
        item.title = meta.title
        item.description = meta.description
        item.tagsCsv = joinStringList(meta.tags)
        item.cover = if (meta.coverUrl.trimAscii().size > 0) {
            meta.coverUrl.trimAscii()
        } else if (meta.coverAssetId > 0) {
            "/api/assets/${meta.coverAssetId}"
        } else {
            ""
        }
        item.pageCount = meta.pagecount
        let list = ArrayList<SourceItem>()
        list.add(item)
        sourceOpenAddItems(list)
    }

    // 合集详情（在线源合集）「添加到分类」：以 tankoubon 记录加入来源库。
    public func sourceOpenAddForTank(t: TankoubonInfo): Unit {
        let ns = sourceNamespace(t.id)
        let remote = sourceRemoteId(t.id)
        if (ns.size == 0 || remote.size == 0) {
            showError("无效的在线源条目")
            return
        }
        let item = SourceItem()
        item.sourceNamespace = ns
        item.remoteId = remote
        item.kind = "tankoubon"
        item.title = t.name
        item.description = t.description
        item.tagsCsv = joinStringList(t.tags)
        item.cover = if (t.coverUrl.trimAscii().size > 0) {
            t.coverUrl.trimAscii()
        } else if (t.coverAssetId > 0) {
            "/api/assets/${t.coverAssetId}"
        } else {
            ""
        }
        item.pageCount = t.totalPages
        let list = ArrayList<SourceItem>()
        list.add(item)
        sourceOpenAddItems(list)
    }

    private func sourceOpenAddItems(targets: ArrayList<SourceItem>): Unit {
        if (sourceSubmitting.value || targets.size == 0) {
            return
        }
        sourceDialogItems.value = targets
        sourceDialogCategoryId.value = 0
        sourceDialogOpen.value = true
        if (categories.value.size == 0) {
            loadCategories()
        }
        if (categories.value.size == 1) {
            sourceDialogCategoryId.value = categories.value[0].id
        }
        if (targets.size == 1) {
            let sourceId = targets[0].sourceId()
            match (api) {
                case Some(a) => let _ = worker.submit("source:libget:${sourceId}", {=> a.sourceLibraryList()})
                case None => ()
            }
        }
    }

    private func sourceLibraryTagsJson(tagsCsv: String): String {
        let tags = sourceTagsList(tagsCsv)
        let sb = StringBuilder()
        sb.append("[")
        for (i in 0..tags.size) {
            if (i > 0) {
                sb.append(",")
            }
            sb.append(jsonQuote(tags[i]))
        }
        sb.append("]")
        sb.toString()
    }

    private func sourceLibraryUpsertBody(item: SourceItem, categoryId: Int64): String {
        "{\"source_namespace\":${jsonQuote(item.sourceNamespace)},\"remote_id\":${jsonQuote(item.remoteId)}," +
            "\"kind\":${jsonQuote(item.kind)},\"category_id\":${categoryId}," +
            "\"title\":${jsonQuote(item.displayTitle())},\"description\":${jsonQuote(item.displaySummary())}," +
            "\"tags\":${sourceLibraryTagsJson(item.tagsCsv)},\"cover\":${jsonQuote(item.cover.trimAscii())}," +
            "\"page_count\":${item.pageCount}}"
    }

    public func sourceConfirmAdd(categoryId: Int64): Unit {
        if (sourceSubmitting.value || categoryId <= 0) {
            return
        }
        let targets = sourceDialogItems.value
        if (targets.size == 0) {
            return
        }
        let a = api ?? return
        let bodies = ArrayList<String>()
        for (item in targets) {
            bodies.add(sourceLibraryUpsertBody(item, categoryId))
        }
        let singleTitle = if (targets.size == 1) {
            targets[0].displayTitle()
        } else {
            ""
        }
        sourceSubmitting.value = true
        let _ = worker.submit(
            "source:library:add",
            {
                =>
                    var ok: Int64 = 0
                    var lastError = ""
                    for (body in bodies) {
                        try {
                            let _ = a.sourceLibraryUpsert(body)
                            ok++
                        } catch (e: Exception) {
                            if (lastError.size == 0) {
                                lastError = e.message
                            }
                        }
                    }
                    (ok, bodies.size, lastError, singleTitle)
            }
        )
    }

    public func closeSourceDialog(): Unit {
        if (!sourceSubmitting.value) {
            sourceDialogOpen.value = false
            sourceDialogItems.value = ArrayList<SourceItem>()
        }
    }

    public func loadSourceLibrary(): Unit {
        let a = api ?? return
        sourceLibraryRequestSeq += 1
        let seq = sourceLibraryRequestSeq
        let _ = worker.submit("source:library:${seq}", {=> a.sourceLibraryList()})
    }

    private func sourceCategoryIdByCatid(catid: String): Int64 {
        for (c in categories.value) {
            if (c.catid == catid) {
                return c.id
            }
        }
        0
    }

    private func sourceArchivesForCategory(categoryId: Int64): ArrayList<SearchItem> {
        let out = ArrayList<SearchItem>()
        if (categoryId <= 0) {
            return out
        }
        for (item in sourceLibraryItems.value) {
            if (item.kind == "archive" && item.categoryId == categoryId) {
                out.add(item.toSearchItem())
            }
        }
        out
    }

    private func sourceMergeAllowedBase(): Bool {
        !favOnly.value && !newOnly.value && !untaggedOnly.value && dateFrom.value.size == 0 &&
            dateTo.value.size == 0
    }

    private func sourceMergeAllowedForSearch(): Bool {
        sourceMergeAllowedBase() && query.filter.trimAscii().size == 0 && selectedCategoryId().size > 0
    }

    // 合并来源库条目到普通列表视图：来源条目总是置顶（对齐 Web），同时剔除基列表里
    // 旧的 source: 条目（来源库变更后重新合并时不残留已移动/删除项）。
    private func mergeSourceItems(base: SearchItemView, adds: ArrayList<SearchItem>, limit!: Int64 = 0): SearchItemView {
        if (adds.size == 0) {
            var hasSource = false
            for (it in base) {
                if (it.arcid.startsWith("source:")) {
                    hasSource = true
                    break
                }
            }
            if (!hasSource) {
                return base
            }
        }
        let seen = HashSet<String>()
        var out = ArrayList<SearchItem>()
        for (a in adds) {
            if (!seen.contains(a.arcid)) {
                seen.add(a.arcid)
                out.add(a)
            }
        }
        for (it in base) {
            if (!it.arcid.startsWith("source:") && !seen.contains(it.arcid)) {
                seen.add(it.arcid)
                out.add(it)
            }
        }
        if (limit > 0 && out.size > limit) {
            let cut = ArrayList<SearchItem>()
            var i: Int64 = 0
            while (i < limit) {
                cut.add(out[i])
                i++
            }
            out = cut
        }
        SearchItemView.memory("source-merged", language.value, out)
    }

    private func sourceMergedRowItems(row: BrowseRow, base: SearchItemView): SearchItemView {
        if (!sourceMergeAllowedBase()) {
            return mergeSourceItems(base, ArrayList<SearchItem>())
        }
        let categoryId = sourceCategoryIdByCatid(row.catid)
        if (categoryId <= 0) {
            return mergeSourceItems(base, ArrayList<SearchItem>())
        }
        return mergeSourceItems(base, sourceArchivesForCategory(categoryId), limit: BROWSE_ROW_SIZE)
    }

    private func mergeSourceLibraryIntoViews(): Unit {
        var rowsChanged = false
        for (row in browseRows.value) {
            if (row.loading) {
                continue
            }
            if (row.key == "resume" || row.key == "random" || !sourceMergeAllowedBase()) {
                continue
            }
            let categoryId = sourceCategoryIdByCatid(row.catid)
            if (categoryId <= 0) {
                continue
            }
            row.items = mergeSourceItems(row.items, sourceArchivesForCategory(categoryId), limit: BROWSE_ROW_SIZE)
            rowsChanged = true
        }
        if (rowsChanged) {
            browseRows.value = browseRows.value
        }
        if (!isBrowseMode() && currentPage.value == 1 && sourceMergeAllowedForSearch()) {
            let categoryId = sourceCategoryIdByCatid(selectedCategoryId())
            if (categoryId > 0) {
                items.value = mergeSourceItems(items.value, sourceArchivesForCategory(categoryId))
            }
        }
    }

    public func sourceLibraryRemove(sourceId: String): Unit {
        let a = api ?? return
        if (sourceId.trimAscii().size == 0) {
            return
        }
        let _ = worker.submit(
            "source:library:remove",
            {
                => a.sourceLibraryRemove(sourceId)
            }
        )
    }

    // ---- 上传抽屉 ----

    public func openUploadDrawer(): Unit {
        uploadDrawerOpen.value = true
        if (categories.value.size == 0) {
            loadCategories()
        }
    }

    // Drawer 自身先把 presented 置 false 再调用 onDismiss；有活动传输时立即写回 true，
    // 因而遮罩点击/Esc/关闭钮都遵守 frontend 的“传输中不可关闭”约束。
    public func closeUploadDrawer(): Unit {
        if (hasActiveUploads() || hasActiveDownloads()) {
            uploadDrawerOpen.value = true
            toaster.show("传输进行中，无法关闭", kind: ToastKind.Warning)
            return
        }
        uploadDrawerOpen.value = false
        uploadFileDialog.value = None<FileDialogRequest>
        uploadFiles.value = ArrayList<UploadFileItem>()
        uploadCategoryIndex.value = 0
        uploadTabIndex.value = 0
        downloadUrlsText.value = ""
        downloadTasks.value = ArrayList<DownloadTaskItem>()
        if (hasCompletedUploads || hasCompletedDownloads) {
            hasCompletedUploads = false
            hasCompletedDownloads = false
            loadCategories()
            refreshLibrary()
        }
    }

    public func beginUploadFileSelection(request: FileDialogRequest): Unit {
        match (uploadFileDialog.value) {
            case Some(current) =>
                if (!current.isDone()) {
                    toaster.show("文件选择器已打开", kind: ToastKind.Info)
                    return
                }
            case None => ()
        }
        uploadFileDialog.value = Some(request)
    }

    private func pollUploadFileDialog(): Unit {
        match (uploadFileDialog.value) {
            case Some(request) => match (request.result()) {
                case FileDialogResult.FileDialogPending => ()
                case FileDialogResult.FileDialogCanceled => uploadFileDialog.value = None<FileDialogRequest>
                case FileDialogResult.FileDialogFailed(message) =>
                    uploadFileDialog.value = None<FileDialogRequest>
                    showError(if (message.size > 0) {
                        "打开文件选择器失败：${message}"
                    } else {
                        "打开文件选择器失败"
                    })
                case FileDialogResult.FileDialogSelected(paths, _) =>
                    uploadFileDialog.value = None<FileDialogRequest>
                    addUploadPaths(paths)
            }
            case None => ()
        }
    }

    // ---- 通用资源上传（元数据资产/缩略图/附件、标签图标/背景、插件 wasm）----

    public func beginAssetUpload(kind: String, target: String, request: FileDialogRequest): Unit {
        assetUploadKind = kind
        assetUploadTarget = target
        assetUploadDialog.value = Some(request)
    }

    private func pollAssetUploadDialog(): Unit {
        match (assetUploadDialog.value) {
            case Some(request) => match (request.result()) {
                case FileDialogResult.FileDialogPending => ()
                case FileDialogResult.FileDialogCanceled => assetUploadDialog.value = None<FileDialogRequest>
                case FileDialogResult.FileDialogFailed(message) =>
                    assetUploadDialog.value = None<FileDialogRequest>
                    showError(if (message.size > 0) {
                        "打开文件选择器失败：${message}"
                    } else {
                        "打开文件选择器失败"
                    })
                case FileDialogResult.FileDialogSelected(paths, _) =>
                    assetUploadDialog.value = None<FileDialogRequest>
                    if (paths.size > 0) {
                        let kind = assetUploadKind
                        let target = assetUploadTarget
                        startAssetUpload(kind, target, paths[0])
                    }
            }
            case None => ()
        }
    }

    public func beginTagExportSelection(request: FileDialogRequest): Unit {
        tagExportDialog.value = Some(request)
    }

    public func beginTagImportSelection(request: FileDialogRequest): Unit {
        tagImportDialog.value = Some(request)
    }

    private func pollTagExportDialog(): Unit {
        match (tagExportDialog.value) {
            case Some(request) => match (request.result()) {
                case FileDialogResult.FileDialogPending => ()
                case FileDialogResult.FileDialogCanceled => tagExportDialog.value = None<FileDialogRequest>
                case FileDialogResult.FileDialogFailed(message) =>
                    tagExportDialog.value = None<FileDialogRequest>
                    showError(if (message.size > 0) {
                        "打开保存位置失败：${message}"
                    } else {
                        "打开保存位置失败"
                    })
                case FileDialogResult.FileDialogSelected(paths, _) =>
                    tagExportDialog.value = None<FileDialogRequest>
                    if (paths.size > 0) {
                        let a = api ?? return
                        let targetPath = paths[0]
                        let _ = worker.submit("tags.export", {
                            =>
                                let raw = a.exportTagsRaw()
                                try (file = File(Path(targetPath), OpenMode.Write)) {
                                    let _ = file.write(raw.toArray())
                                }
                                "标签已导出"
                        })
                    }
            }
            case None => ()
        }
    }

    private func pollTagImportDialog(): Unit {
        match (tagImportDialog.value) {
            case Some(request) => match (request.result()) {
                case FileDialogResult.FileDialogPending => ()
                case FileDialogResult.FileDialogCanceled => tagImportDialog.value = None<FileDialogRequest>
                case FileDialogResult.FileDialogFailed(message) =>
                    tagImportDialog.value = None<FileDialogRequest>
                    showError(if (message.size > 0) {
                        "打开导入文件失败：${message}"
                    } else {
                        "打开导入文件失败"
                    })
                case FileDialogResult.FileDialogSelected(paths, _) =>
                    tagImportDialog.value = None<FileDialogRequest>
                    if (paths.size > 0) {
                        let a = api ?? return
                        let sourcePath = paths[0]
                        let _ = worker.submit("tags.import", {=> a.importTagsFile(sourcePath)})
                    }
            }
            case None => ()
        }
    }

    private func assetUploadContentType(path: String): String {
        let lower = path.toAsciiLower()
        if (lower.endsWith(".png")) {
            return "image/png"
        }
        if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) {
            return "image/jpeg"
        }
        if (lower.endsWith(".webp")) {
            return "image/webp"
        }
        if (lower.endsWith(".avif")) {
            return "image/avif"
        }
        if (lower.endsWith(".gif")) {
            return "image/gif"
        }
        if (lower.endsWith(".wasm")) {
            return "application/wasm"
        }
        "application/octet-stream"
    }

    private func startAssetUpload(kind: String, target: String, path: String): Unit {
        let a = api ?? return
        if (assetUploading.value) {
            toaster.show("已有资源上传任务进行中，请稍候", kind: ToastKind.Info)
            return
        }
        let targetType = if (kind.startsWith("metadata_")) {
            "metadata_asset"
        } else {
            kind
        }
        let contentType = assetUploadContentType(path)
        assetUploading.value = true
        metadataAssetUploading.value = kind.startsWith("metadata_")
        let _ = worker.submit("asset.upload:${kind}:${target}", {
            => (path, a.uploadTarget(path, targetType, target, true, contentType, {_, _, _ => ()}))
        })
    }

    private func addMetadataAttachmentAsset(assetId: Int64, fileName: String): Unit {
        let lower = fileName.toAsciiLower()
        var slot = "attachment"
        var kind = ""
        match (lower.lastIndexOf(".")) {
            case Some(i) => kind = lower[(i + 1)..lower.size]
            case None => ()
        }
        if (kind == "lrc") {
            slot = "lyrics"
        } else if (kind == "srt" || kind == "ass" || kind == "ssa" || kind == "vtt" || kind == "sub") {
            slot = "subtitle"
        }
        let list = ArrayList<PageAttachment>()
        for (a in metadataAttachments.value) {
            list.add(a)
        }
        let att = PageAttachment()
        att.slot = slot
        att.name = fileName
        att.assetId = assetId
        att.kind = kind
        att.orderIndex = list.size
        list.add(att)
        metadataAttachments.value = list
    }

    public func metadataClearAsset(slot: String): Unit {
        if (slot == "cover") {
            metadataCoverAssetId.value = 0
        } else if (slot == "backdrop") {
            metadataBackdropAssetId.value = 0
        } else if (slot == "clearlogo") {
            metadataClearlogoAssetId.value = 0
        }
        metadataEditorDirty.value = true
    }

    public func metadataChooseBackdropFromPage(index: Int64): Unit {
        let list = metadataEditorPages.value
        if (index < 0 || index >= list.size) {
            return
        }
        let p = list[index]
        if (p.thumbAssetId <= 0) {
            toaster.show("该页面暂无可用缩略图", kind: ToastKind.Warning)
            return
        }
        metadataBackdropAssetId.value = p.thumbAssetId
        metadataEditorDirty.value = true
        metadataBackdropPickerOpen.value = false
    }

    public func metadataClearThumb(): Unit {
        metadataThumbAssetId.value = 0
        let list = metadataEditorPages.value
        if (metadataEditorPageIndex >= 0 && metadataEditorPageIndex < list.size) {
            match (list.itemAt(metadataEditorPageIndex)) {
                case Some(p) =>
                    p.thumbAssetId = 0
                    list.invalidateRank(metadataEditorPageIndex)
                    metadataEditorPages.value = list
                case None => ()
            }
        }
        metadataEditorDirty.value = true
    }

    public func metadataRemoveAttachment(index: Int64): Unit {
        let list = ArrayList<PageAttachment>()
        var i = 0
        for (att in metadataAttachments.value) {
            if (i != index) {
                list.add(att)
            }
            i += 1
        }
        metadataAttachments.value = list
        metadataEditorDirty.value = true
    }

    // ---- 插件商店目录 / 更新 / 参数配置 ----

    public func loadPluginCatalog(): Unit {
        let a = api ?? return
        pluginCatalogLoading.value = true
        pluginCatalogError.value = ""
        let _ = worker.submit("plugin.catalog", {=> a.pluginCatalog()})
    }

    public func actPluginInstallUrl(url: String): Unit {
        let trimmed = url.trimAscii()
        if (trimmed.size == 0) {
            toaster.show("请输入插件地址", kind: ToastKind.Warning)
            return
        }
        let a = api ?? return
        let _ = worker.submit("act.plugin.install", {=> a.installPlugin(trimmed)})
    }

    public func actPluginCheckUpdate(ns: String): Unit {
        let a = api ?? return
        let _ = worker.submit("plugin.check:${ns}", {=> a.checkPluginUpdate(ns)})
    }

    public func actPluginUpdate(ns: String): Unit {
        let a = api ?? return
        let _ = worker.submit("act.plugin.update", {=> a.updatePlugin(ns)})
    }

    public func loadPluginConfig(ns: String): Unit {
        let a = api ?? return
        // 注意：仓颉 1.1.3 中把函数形参直接赋给 State<String>.value 会被优化掉（revision 不变），
        // 先落局部副本再写 State，确保配置弹窗能读到当前命名空间。
        let nsCopy: String = ns
        pluginConfigNs.value = nsCopy
        pluginConfigParams.value = ArrayList<PluginParam>()
        pluginConfigValues.value = HashMap<String, String>()
        pluginConfigLoading.value = true
        pluginConfigError.value = ""
        let _ = worker.submit("plugin.config:${ns}", {=> a.pluginParams(ns)})
    }

    public func pluginConfigValue(name: String, fallback: String): String {
        match (pluginConfigValues.value.get(name)) {
            case Some(v) => v
            case None => fallback
        }
    }

    public func setPluginConfigValue(name: String, value: String): Unit {
        let m = HashMap<String, String>()
        for ((k, v) in pluginConfigValues.value) {
            m.add(k, v)
        }
        m.add(name, value)
        pluginConfigValues.value = m
    }

    // 按 Web PluginConfigDialog 规则把 schema + 表单值序列化为 parameters 数组。
    public func buildPluginConfigBody(): String {
        let parts = ArrayList<String>()
        for (p in pluginConfigParams.value) {
            let fallback = if (p.value.size > 0) {
                p.value
            } else {
                p.defaultValue
            }
            let raw = pluginConfigValue(p.name, fallback)
            let typeName = p.`type`.toAsciiLower()
            let valueJson = if (typeName == "bool") {
                let norm = raw.trimAscii().toAsciiLower()
                if (norm == "true" || norm == "1" || norm == "yes" || norm == "on") {
                    "true"
                } else {
                    "false"
                }
            } else if (typeName == "int") {
                let norm = raw.trimAscii()
                try {
                    let n = Int64.parse(norm)
                    "${n}"
                } catch (_: Exception) {
                    "0"
                }
            } else if (typeName == "array") {
                let items = ArrayList<String>()
                let trimmed = raw.trimAscii()
                let source = if (trimmed.startsWith("[") && trimmed.endsWith("]") && trimmed.size >= 2) {
                    trimmed[1..trimmed.size - 1]
                } else {
                    trimmed
                }
                for (part in source.split(",")) {
                    let item = part.trimAscii().trimStart('"').trimEnd('"')
                    if (item.size > 0) {
                        items.add(jsonQuote(item))
                    }
                }
                "[${String.join(items.toArray(), delimiter: ",")}]"
            } else {
                jsonQuote(raw)
            }
            parts.add("{\"name\":${jsonQuote(p.name)},\"type\":${jsonQuote(p.`type`)},\"desc\":${jsonQuote(p.desc)},\"default_value\":${jsonQuote(p.defaultValue)},\"value\":${valueJson}}")
        }
        "{\"parameters\":[${String.join(parts.toArray(), delimiter: ",")}]}"
    }

    public func actPluginInstallUrls(urls: ArrayList<String>): Unit {
        if (urls.size == 0) {
            return
        }
        let a = api ?? return
        let copied = ArrayList<String>()
        for (u in urls) {
            copied.add(u)
        }
        let _ = worker.submit(
            "act.plugin.install.batch",
            {
                =>
                    var msg = "插件安装成功"
                    for (u in copied) {
                        msg = a.installPlugin(u)
                    }
                    msg
            }
        )
    }

    public func actPluginCheckAll(): Unit {
        let a = api ?? return
        let targets = ArrayList<String>()
        for (p in plugins.value) {
            if (p.installed && p.updateUrl.trimAscii().size > 0) {
                targets.add(p.namespace)
            }
        }
        if (targets.size == 0) {
            toaster.show("没有配置更新地址的已安装插件", kind: ToastKind.Info)
            return
        }
        let _ = worker.submit(
            "plugin.checkall",
            {
                =>
                    var updates = 0
                    var latest = 0
                    var failed = 0
                    for (ns in targets) {
                        try {
                            let msg = a.checkPluginUpdate(ns)
                            if (msg.startsWith("发现新版本")) {
                                updates += 1
                            } else {
                                latest += 1
                            }
                        } catch (_: Exception) {
                            failed += 1
                        }
                    }
                    "检查完成：发现更新 ${updates} 个，已是最新 ${latest} 个，失败 ${failed} 个"
            }
        )
    }

    public func addUploadPath(path: String): Unit {
        addUploadPaths([path])
    }

    public func addUploadPaths(paths: Array<String>): Unit {
        let category = match (selectedUploadCategory()) {
            case Some(value) => value
            case None =>
                toaster.show("请先选择要上传到的分类", kind: ToastKind.Warning)
                return
        }
        for (rawPath in paths) {
            let path = rawPath.trimAscii()
            if (path.size == 0) {
                continue
            }
            if (!isSupportedArchiveUpload(path)) {
                toaster.show("不支持的档案格式：${Path(path).fileName}", kind: ToastKind.Warning)
                continue
            }
            var duplicate = false
            for (existing in uploadFiles.value) {
                if (existing.path == path && isUploadActive(existing.status)) {
                    duplicate = true
                    break
                }
            }
            if (duplicate) {
                toaster.show("该文件已在上传队列中", kind: ToastKind.Info)
                continue
            }
            try {
                let info = FileInfo(Path(path))
                let size = Int64(info.size)
                if (size <= 0) {
                    toaster.show("文件不能为空：${Path(path).fileName}", kind: ToastKind.Warning)
                    continue
                }
                uploadSequence += 1
                let item = UploadFileItem()
                item.id = "${uploadSequence}"
                item.path = path
                item.name = Path(path).fileName
                item.size = size
                item.categoryId = category.id
                uploadFiles.value.add(item)
                uploadFiles.value = uploadFiles.value
                startArchiveUpload(item, false)
            } catch (e: Exception) {
                showError("无法读取文件：${e.message}")
            }
        }
    }

    private func selectedUploadCategory(): ?CategoryItem {
        let index = uploadCategoryIndex.value
        if (index < 0 || index >= categories.value.size) {
            return None<CategoryItem>
        }
        let category = categories.value[index]
        if (category.id <= 0) {
            return None<CategoryItem>
        }
        Some(category)
    }

    private func startArchiveUpload(item: UploadFileItem, overwrite: Bool): Unit {
        let a = api ?? return item.status = "queued"
        item.status = "queued"
        item.progress = 0
        item.message = "排队中"
        uploadFiles.value = uploadFiles.value
        let id = item.id
        let path = item.path
        let categoryId = item.categoryId
        let mailbox = worker
        let submitted = worker.submit(
            "upload:${id}",
            {
                =>
                    let result = a.uploadArchive(path, categoryId, overwrite, {
                        stage, progress, message => mailbox.post("upload.progress", Some((id, stage, progress, message)))
                    })
                    return (id, result)
            }
        )
        if (!submitted) {
            item.status = "error"
            item.message = "上传任务已在运行"
            uploadFiles.value = uploadFiles.value
        }
    }

    public func retryUpload(id: String, overwrite!: Bool = false): Unit {
        match (findUpload(id)) {
            case Some(item) =>
                if (!isUploadActive(item.status)) {
                    startArchiveUpload(item, overwrite)
                }
            case None => ()
        }
    }

    public func removeUpload(id: String): Unit {
        let next = ArrayList<UploadFileItem>()
        for (item in uploadFiles.value) {
            if (item.id != id || isUploadActive(item.status)) {
                next.add(item)
            }
        }
        uploadFiles.value = next
    }

    public func clearCompletedUploads(): Unit {
        let next = ArrayList<UploadFileItem>()
        for (item in uploadFiles.value) {
            if (item.status != "success") {
                next.add(item)
            }
        }
        uploadFiles.value = next
    }

    public func clearUploads(): Unit {
        if (hasActiveUploads()) {
            toaster.show("传输进行中，无法清空", kind: ToastKind.Warning)
            return
        }
        uploadFiles.value = ArrayList<UploadFileItem>()
    }

    public func hasActiveUploads(): Bool {
        for (item in uploadFiles.value) {
            if (isUploadActive(item.status)) {
                return true
            }
        }
        false
    }

    private func isUploadActive(status: String): Bool {
        status == "queued" || status == "uploading" || status == "processing"
    }

    private func findUpload(id: String): ?UploadFileItem {
        for (item in uploadFiles.value) {
            if (item.id == id) {
                return Some(item)
            }
        }
        None<UploadFileItem>
    }

    // ---- 在线下载 ----

    // 每行一个 URL：空行跳过，非法链接提示后跳过，与活动任务重复的链接跳过。
    public func addDownloadTasks(): Unit {
        let category = match (selectedUploadCategory()) {
            case Some(value) => value
            case None =>
                showError("请先选择要下载到的分类")
                return
        }
        var added: Int64 = 0
        for (rawLine in downloadUrlsText.value.split("\n")) {
            let url = rawLine.trimAscii()
            if (url.size == 0) {
                continue
            }
            if (!url.startsWith("http://") && !url.startsWith("https://")) {
                toaster.show("下载链接无效：${url}", kind: ToastKind.Warning)
                continue
            }
            var duplicate = false
            for (existing in downloadTasks.value) {
                if (existing.url == url && isDownloadActive(existing.status)) {
                    duplicate = true
                    break
                }
            }
            if (duplicate) {
                toaster.show("该链接已在下载队列中", kind: ToastKind.Info)
                continue
            }
            downloadSequence += 1
            let item = DownloadTaskItem()
            item.id = "${downloadSequence}"
            item.url = url
            item.categoryId = category.id
            downloadTasks.value.add(item)
            downloadTasks.value = downloadTasks.value
            added += 1
            startUrlDownload(item)
        }
        if (added > 0) {
            downloadUrlsText.value = ""
        }
    }

    private func startUrlDownload(item: DownloadTaskItem): Unit {
        let a = api ?? return item.status = "queued"
        item.progress = 0
        item.message = "排队中"
        downloadTasks.value = downloadTasks.value
        let id = item.id
        let url = item.url
        let categoryId = item.categoryId
        let mailbox = worker
        let submitted = worker.submit(
            "download:${id}",
            {
                =>
                    let result = a.downloadFromUrl(url, categoryId, {
                        stage, progress, message => mailbox.post("download.progress", Some((id, stage, progress, message)))
                    })
                    return (id, result)
            }
        )
        if (!submitted) {
            item.status = "error"
            item.message = "下载任务已在运行"
            downloadTasks.value = downloadTasks.value
        }
    }

    public func removeDownloadTask(id: String): Unit {
        let next = ArrayList<DownloadTaskItem>()
        for (item in downloadTasks.value) {
            if (item.id != id || isDownloadActive(item.status)) {
                next.add(item)
            }
        }
        downloadTasks.value = next
    }

    public func clearCompletedDownloads(): Unit {
        let next = ArrayList<DownloadTaskItem>()
        for (item in downloadTasks.value) {
            if (item.status != "success") {
                next.add(item)
            }
        }
        downloadTasks.value = next
    }

    public func clearDownloads(): Unit {
        if (hasActiveDownloads()) {
            toaster.show("传输进行中，无法清空", kind: ToastKind.Warning)
            return
        }
        downloadTasks.value = ArrayList<DownloadTaskItem>()
    }

    public func hasActiveDownloads(): Bool {
        for (item in downloadTasks.value) {
            if (isDownloadActive(item.status)) {
                return true
            }
        }
        false
    }

    private func isDownloadActive(status: String): Bool {
        status == "queued" || status == "downloading" || status == "processing"
    }

    private func findDownload(id: String): ?DownloadTaskItem {
        for (item in downloadTasks.value) {
            if (item.id == id) {
                return Some(item)
            }
        }
        None<DownloadTaskItem>
    }

    // 总页数（至少 1 页）；pageSize 异常时按 40 防御。
    public func maxPage(): Int64 {
        let size = if (query.pageSize > 0) {
            query.pageSize
        } else {
            40
        }
        let total = recordsTotal.value
        if (total <= 0) {
            return 1
        }
        (total + size - 1) / size
    }

    // ---- 浏览模式行数据 ----

    // 建立/刷新行集合：继续阅读 + 随机推荐 + 分类前 BROWSE_CATEGORY_ROW_LIMIT 个
    // （新到档案行已按用户要求移除，随机推荐之下直接接分类行）。
    // 已存在的行原样保留（随机行不因分类列表到达而重洗）；仅对未请求过的行提交任务，
    // 任务名按行唯一（row:resume / row:random / row:<catid>），worker 对在途同名任务去重。
    // 登录/会话恢复后的书库初始化：分类行始终预载，首页保存为非分类行视图时补拉档案流首屏。
    public func loadLibraryInitial(): Unit {
        loadBrowseRows()
        if (isBrowseMode() && homeViewMode.value != "category-rows") {
            submitSearch(1)
        }
    }

    public func loadBrowseRows(): Unit {
        if (api.isNone()) {
            return
        }
        let old = browseRows.value
        let rows = ArrayList<BrowseRow>()
        // G3：行数上界已知（resume + random + min(分类数, 行上限)），预 reserve。
        let rowCap = if (categories.value.size < BROWSE_CATEGORY_ROW_LIMIT) {
            categories.value.size
        } else {
            BROWSE_CATEGORY_ROW_LIMIT
        }
        rows.reserve(rowCap + 2)
        rows.add(findOrCreateRow(old, "resume", t("library.resume"), ""))
        rows.add(findOrCreateRow(old, "random", t("library.random"), ""))
        let cats = categories.value
        var n: Int64 = 0
        while (n < cats.size && n < BROWSE_CATEGORY_ROW_LIMIT) {
            let c = cats[n]
            rows.add(findOrCreateRow(old, c.catid, c.name, c.catid))
            n++
        }
        browseRows.value = rows
        // 分批提交：先行行（继续阅读/随机推荐）立即加载，分类行进待补队列按批补发。
        pendingRows = ArrayList<BrowseRow>()
        for (r in rows) {
            if (r.requested) {
                continue
            }
            if (r.key == "resume" || r.key == "random") {
                submitRowTask(r)
            } else {
                pendingRows.add(r)
            }
        }
        submitNextRowBatch()
    }

    // 补发下一批分类行：在途行任务不超 ROW_BATCH_SIZE 时从待补队列取（重入行防御跳过）。
    private func submitNextRowBatch(): Unit {
        while (runningRowTasks < ROW_BATCH_SIZE && pendingRows.size > 0) {
            let r = pendingRows.remove(at: 0)
            if (r.requested) {
                continue
            }
            runningRowTasks++
            submitRowTask(r)
        }
    }

    // 行任务落盘（dispatch 成功分支与 handleError 失败分支都调）：计数复位并补发下一批。
    private func onRowTaskFinished(): Unit {
        runningRowTasks--
        if (runningRowTasks < 0) {
            runningRowTasks = 0
        }
        submitNextRowBatch()
    }

    private func findOrCreateRow(old: ArrayList<BrowseRow>, key: String, title: String, catid: String): BrowseRow {
        for (r in old) {
            if (r.key == key) {
                return r
            }
        }
        let r = BrowseRow()
        r.key = key
        r.title = title
        r.catid = catid
        r
    }

    private func submitRowTask(r: BrowseRow): Unit {
        let a = api ?? return r.requested = true
        r.loading = true
        r.failed = false
        let lang = language.value
        if (r.key == "random") {
            let groupbyTanks = tankGroupOn()
            // SWR 预热：queryKey 与 randomSearch 内部构造（同字段同默认）一致。
            let seedQ = SearchQuery()
            seedQ.sortby = "RANDOM()"
            seedQ.pageSize = BROWSE_ROW_SIZE
            seedQ.lang = lang
            seedQ.groupbyTanks = groupbyTanks
            seedRowFromCache(r, seedQ)
            let _ = worker.submitBulk(
                "row:random",
                lang,
                {
                    =>
                        // LANLU_PERF 打点：行搜索 RPC 实际执行耗时（区分 RPC 慢与 API 池排队）。
                        let rpcT0 = MonoTime.now()
                        let sp = a.randomSearch(BROWSE_ROW_SIZE, lang: lang, groupbyTanks: groupbyTanks)
                        if (SubtitlePerf.enabled()) {
                            SubtitlePerf.sampleUs("row_rpc_us", (MonoTime.now() - rpcT0).toMicroseconds())
                        }
                        sp
                }
            )
        } else {
            // 继续阅读 = 最近阅读倒序（固定）；分类行跟随工具条排序/方向。
            // 浏览模式的所有行（包括上面的随机行）都跟随「合集聚合」开关。
            let q = SearchQuery()
            q.pageSize = BROWSE_ROW_SIZE
            q.groupbyTanks = tankGroupOn()
            q.lang = lang
            if (r.key == "resume") {
                q.sortby = "lastread"
                q.order = "desc"
            } else {
                q.categoryId = r.catid
                q.sortby = SEARCH_SORT_FIELDS[sortIndex.value]
                q.order = if (orderIndex.value == 0) {
                    "asc"
                } else {
                    "desc"
                }
            }
            seedRowFromCache(r, q)
            let _ = worker.submitBulk(
                "row:${r.key}",
                lang,
                {
                    =>
                        // LANLU_PERF 打点：行搜索 RPC 实际执行耗时（区分 RPC 慢与 API 池排队）。
                        let rpcT0 = MonoTime.now()
                        let sp = a.search(q)
                        if (SubtitlePerf.enabled()) {
                            SubtitlePerf.sampleUs("row_rpc_us", (MonoTime.now() - rpcT0).toMicroseconds())
                        }
                        sp
                }
            )
        }
    }

    // SWR 预热：RPC 在途期间先把本地缓存的上次同查询快照摆上（openSearchItems 返回
    // 懒视图，UI 线程仅一次 RocksDB 反向点查，不做全量解码），row: dispatch 到货后
    // 整体替换为新快照。仅冷启动空行触发；重试/换一批时行内已有内容，直接跳过。
    // 缓存缺失/离线库不可用/查询从未缓存过时与旧行为一致（空行转圈等到货）。
    private func seedRowFromCache(r: BrowseRow, q: SearchQuery): Unit {
        if (r.items.size > 0) {
            return
        }
        let c = match (offlineCacheFor()) {
            case Some(x) => x
            case None => return
        }
        let p = match (settings.activeProfile()) {
            case Some(x) => x
            case None => return
        }
        match (c.openSearchItems(fnv1a64Hex(p.baseUrl), offlineAccountScope(p.id, p.username, p.token),
            "search:${buildSearchQuery(q)}", q.lang)) {
            case Some(view) =>
                r.items = view
                // 行内容写在共享对象的普通字段上，整体重赋值推进代次触发重绘（同 row: dispatch）。
                browseRows.value = browseRows.value
                // LANLU_PERF 打点：SWR 种子摆上（验证其先于 row: RPC 到货生效）。
                if (SubtitlePerf.enabled()) {
                    println("[perf] row_seeded key=${r.key} items=${view.size}")
                }
            case None => ()
        }
    }

    // 随机行「换一批」：重新随机（服务端 RANDOM() 每次新采样）。
    public func refreshRandomRow(): Unit {
        for (r in browseRows.value) {
            if (r.key == "random") {
                submitRowTask(r)
                browseRows.value = browseRows.value
                return
            }
        }
    }

    // 行加载失败后的点击重试。
    public func retryRow(key: String): Unit {
        for (r in browseRows.value) {
            if (r.key == key) {
                submitRowTask(r)
                browseRows.value = browseRows.value
                return
            }
        }
    }

    // 工具条「刷新」：按当前模式刷新——浏览模式重载全部行，搜索/过滤模式重查当前页。
    public func refreshLibrary(): Unit {
        if (showsCategoryRows()) {
            for (r in browseRows.value) {
                submitRowTask(r)
            }
            browseRows.value = browseRows.value
        } else {
            submitSearch(currentPage.value)
        }
    }

    // ---- 图片 ----

    // key → 原始编码字节的磁盘缓存（按服务器地址分目录），首次使用时创建。
    private var imageCache: ?ImageCache = None
    private var subtitleDiskCache: ?SubtitleCache = None
    private let subtitleTokenMutex = Mutex()
    private let subtitleTokens = HashMap<String, SubtitleCancelToken>()

    // 缓存目录按当前 active 服务器地址派生；无 active 时退化为选中服务器/空串。
    private func activeBaseUrl(): String {
        match (settings.activeProfile()) {
            case Some(p) => return p.baseUrl
            case None => ()
        }
        match (selectedProfile()) {
            case Some(p) => p.baseUrl
            case None => ""
        }
    }

    private func cache(): ImageCache {
        match (imageCache) {
            case Some(c) => return c
            case None =>
                let c = ImageCache(defaultCacheRoot(activeBaseUrl()))
                imageCache = c
                // 启动时后台按 2GB 阈值做一次 LRU 清理（spec §5.3）；周期补扫见 maybeSweepCache。
                lastSweepAt = MonoTime.now()
                let _ = worker.submit(
                    "sweep",
                    {
                        =>
                            c.sweep(SWEEP_MAX_BYTES);
                            return true
                    }
                )
                return c
        }
    }

    private func subtitleCache(): SubtitleCache {
        match (subtitleDiskCache) {
            case Some(c) => return c
            case None =>
                let c = SubtitleCache(defaultCacheRoot(activeBaseUrl()))
                subtitleDiskCache = Some(c)
                return c
        }
    }

    // ---- 字幕缓存诊断/清理（性能基准用）----

    public func clearSubtitleCache(): Unit {
        subtitleCache().clear()
    }

    public func subtitleCacheBytes(): Int64 {
        subtitleCache().totalBytes()
    }

    public func subtitleCacheFileCount(): Int64 {
        subtitleCache().fileCount()
    }

    private func registerSubtitleToken(taskName: String): ?SubtitleCancelToken {
        synchronized(subtitleTokenMutex) {
            if (subtitleTokens.contains(taskName)) {
                return None
            }
            let token = SubtitleCancelToken()
            subtitleTokens[taskName] = token
            Some(token)
        }
    }

    private func releaseSubtitleToken(taskName: String, token: SubtitleCancelToken): Unit {
        synchronized(subtitleTokenMutex) {
            subtitleTokens.remove(taskName)
        }
        token.close()
    }

    private func cancelSubtitleTokens(generation: UInt64, key: String): Unit {
        let suffix = ":${generation}:${key}"
        synchronized(subtitleTokenMutex) {
            for ((name, token) in subtitleTokens) {
                if (name.endsWith(suffix)) {
                    token.cancel()
                }
            }
        }
    }

    // 离线缓存单例：懒打开（打开失败 None，离线能力缺失不阻断启动），多服务器靠前缀隔离。
    private func offlineCacheFor(): ?OfflineCache {
        match (offlineCache) {
            case Some(c) => return c
            case None => ()
        }
        let c = match (offlineCachePrewarm) {
            case Some(f) =>
                // 启动预热线程的 join：结果与同步 open 相同；消费后置 None，失败（None）
                // 时下次调用走同步重试，与无预热路径的重试语义一致。
                offlineCachePrewarm = None
                f.get()
            case None => OfflineCache.open(defaultOfflineCacheRoot())
        }
        offlineCache = c
        c
    }

    // 离线回退提示：pump 每帧轮询，worker 置位后 UI 线程 toast（每次会话一次）。
    private func pollOfflineNotice(): Unit {
        if (offlineNotice.take()) {
            if (!offlineToastShown) {
                offlineToastShown = true
                toaster.show("离线模式：显示缓存数据", kind: ToastKind.Info)
            }
        }
    }

    // 当前登录服务端恢复（探测 online/登录成功）后补报离线阅读进度；单条失败保留队列下次再试。
    // 提交任务前固定 profile 与 API，避免切服后异步任务把进度写到另一台服务器。
    private func flushOfflineProgress(profile: ServerProfile): Unit {
        if (settings.activeServerId != profile.id) {
            return
        }
        let targetApi = api ?? return
        let c = match (offlineCache) {
            case Some(x) => x
            case None => return
        }
        let hash = fnv1a64Hex(profile.baseUrl)
        let accountScope = offlineAccountScope(profile.id, profile.username, profile.token)
        let entries = c.listProgress(hash, accountScope, limit: 64)
        if (entries.size == 0) {
            return
        }
        let _ = worker.submit(
            "offline-flush",
            {
                =>
                    var anyOk = false
                    var batch = entries
                    while (batch.size > 0) {
                        let ok = ArrayList<String>()
                        for (e in batch) {
                            try {
                                targetApi.setProgress(e[0], e[1])
                                ok.add(e[0])
                            } catch (err: Exception) {
                                // 部分失败不串数据：只标记该条重试状态，其余照常 ack。
                                let _ = c.markProgressFailed(hash, accountScope, e[0], err.message)
                            }
                        }
                        if (ok.size > 0 && c.ackProgressBatch(hash, accountScope, ok)) {
                            anyOk = true
                        }
                        if (batch.size < 64) {
                            break
                        }
                        batch = c.listProgress(hash, accountScope, limit: 64)
                    }
                    return anyOk
            }
        )
    }

    // 磁盘缓存周期 sweep（#10）：启动一次之外，每小时兜底或累计新写入超阈值（512MB）时补扫。
    // 与在途读取的竞争沿用 ImageCache 既有惯例兜底：sweep 跳过 .bin 在途半成品、按 mtime
    // 最旧优先删（刚定稿、即将被解码的文件最后被考虑），解码侧打开失败经 decodeCachedOrEvict
    // 剔除坏条目并置 error 态自愈（重试重新拉取）；.bin→rename 原子定稿惯例不变。
    private var lastSweepAt: ?MonoTime = None
    private var sweepBytesSinceSweep: Int64 = 0
    private let sweepMutex = Mutex()

    // 工作线程回调（图片任务下载写入器内）：累计新落盘的缓存字节。下载写入器只在缓存
    // 未命中时执行，其返回字节数即本次新写入量；计数只读写在锁内，UI 线程判定见
    // maybeSweepCache。public 供 ImageWriter（CacheWriter 实现）调用。
    public func noteCacheWrite(bytes: Int64): Unit {
        synchronized(sweepMutex) {
            sweepBytesSinceSweep += bytes
        }
    }

    // 周期 sweep 判定（pump 每迭代调用，UI 线程）：到点或写入超阈值才提交；worker 同名
    // 去重——已在途的 sweep 不会叠加（提交被拒时保留计数与时刻，下轮迭代再试）。
    private func maybeSweepCache(): Unit {
        let c = match (imageCache) {
            case Some(x) => x
            case None => return
        }
        let due = match (lastSweepAt) {
            case Some(at) => (MonoTime.now() - at).toMilliseconds() >= SWEEP_INTERVAL_MS
            case None => true
        }
        var written: Int64 = 0
        synchronized(sweepMutex) {
            written = sweepBytesSinceSweep
        }
        if (!due && written < SWEEP_WRITE_TRIGGER_BYTES) {
            return
        }
        let submitted = worker.submit(
            "sweep",
            {
                =>
                    c.sweep(SWEEP_MAX_BYTES)
                    return true
            }
        )
        if (submitted) {
            lastSweepAt = MonoTime.now()
            synchronized(sweepMutex) {
                sweepBytesSinceSweep = 0
            }
        }
    }

    public func imageState(key: String): State<String> {
        synchronized(imageMutex) {
            match (imageStates.get(key)) {
                case Some(st) => return st
                case None =>
                    let st = State<String>("")
                    imageStates[key] = st
                    return st
            }
        }
    }

    // 图片仍被需要（工作线程协作式取消判定，P2.7）：状态为 loading 才算在途需要；
    // 已被 cancelImage 复位（""）或完成（"ready"）的不再需要（ready 的结果已有纹理）。
    private func isImageWanted(key: String): Bool {
        synchronized(imageMutex) {
            match (imageStates.get(key)) {
                case Some(st) => st.value == "loading"
                case None => false
            }
        }
    }

    // 图片并发硬上限 8（2026-08 LANLU_PERF 实测由 4 上调：书库滚动时图片 e2e 的 ~85%
    // 耗在等槽位，而下载/解码本身 p50 仅 ~20ms；8 与下载池 6/解码池 4 配套，8 核内不
    // 造成过度订阅）：超出进队列，完成一个补一个。
    // 队列拆成高优先级 FIFO 与普通优先级 FIFO（P2.8）：高优先级插队不再重建整个
    // ArrayList，只往高优先级队列尾部追加；同优先级保持 FIFO。requestImage 与 pump
    // 都在 UI 线程运行，计数无需加锁。
    private var activeImages: Int64 = 0
    private var imageQueueHi = ArrayList<QueuedImageTask>() // 高优先级
    private var imageQueueLo = ArrayList<QueuedImageTask>() // 普通优先级

    // ── LANLU_PERF=1 打点（性能评估，默认关闭零开销）──
    // imgPerfT0：key 首次 requestImage 的时刻（UI 线程独占，无需锁），dispatch 到货时
    // 算出用户感知 e2e；imgPerfStage：worker 线程写入的 (下载us, 解码us) 分阶段耗时，
    // dispatch 读取后移除（跨线程，加锁）。readerTurn*：翻页时刻与当前 spread 未到位
    // 图片集合，全部到达时 emit reader_turn_ms（0ms = 预取全命中）。
    private let imgPerfT0 = HashMap<String, MonoTime>()
    private let imgPerfStageMutex = Mutex()
    private let imgPerfStage = HashMap<String, (Int64, Int64)>()
    private var readerTurnT0: ?MonoTime = None
    private let readerTurnPending = HashSet<String>()
    private var lastPerfFlush = MonoTime.now()
    private var firstRowsEmitted = false

    // LANLU_PERF 打点：worker 线程记录 key 的分阶段耗时（stage: 0=下载 1=解码）。
    private func perfStageMark(key: String, stage: Int64, us: Int64): Unit {
        synchronized(imgPerfStageMutex) {
            match (imgPerfStage.get(key)) {
                case Some(prev) =>
                    if (stage == 0) {
                        imgPerfStage[key] = (us, prev[1])
                    } else {
                        imgPerfStage[key] = (prev[0], us)
                    }
                case None =>
                    if (stage == 0) {
                        imgPerfStage[key] = (us, 0)
                    } else {
                        imgPerfStage[key] = (0, us)
                    }
            }
        }
    }

    // LANLU_PERF 打点：翻页后记录当前 spread 尚未 ready 的图片 key；全部到达由
    // dispatch("img:") emit reader_turn_ms，本就全部命中则这里直接 emit 0ms。
    private func perfReaderTurnMark(): Unit {
        if (!SubtitlePerf.enabled()) {
            return
        }
        readerTurnPending.clear()
        for (i in reader.spreadPages()) {
            match (reader.pageAt(i)) {
                case Some(p) =>
                    if (p.pageType == "image" || p.pageType == "") {
                        let key = "page:${reader.arcidOfReal(i)}:${p.id}"
                        if (imageState(key).value != "ready") {
                            readerTurnPending.add(key)
                        }
                    }
                case None => ()
            }
        }
        if (readerTurnPending.isEmpty()) {
            readerTurnT0 = None
            SubtitlePerf.emit("reader_turn_ms", 0, "ms")
        } else {
            readerTurnT0 = Some(MonoTime.now())
        }
    }

    // LANLU_PERF=1：每 5s 滚动输出样本分位数（flushSamples 输出后清空，即上一窗口的
    // 分布），并拉取 cui 纹理上传计数（UI 线程惰性上传，帧成本热点）。
    private func perfFlushTick(): Unit {
        if (!SubtitlePerf.enabled()) {
            return
        }
        let now = MonoTime.now()
        if ((now - lastPerfFlush).toMilliseconds() < 5000) {
            return
        }
        lastPerfFlush = now
        SubtitlePerf.flushSamples("img_queuewait_us")
        SubtitlePerf.flushSamples("img_download_us")
        SubtitlePerf.flushSamples("img_decode_us")
        SubtitlePerf.flushSamples("img_e2e_us")
        SubtitlePerf.flushSamples("pump_dispatch_us")
        SubtitlePerf.flushSamples("pump_img_us")
        SubtitlePerf.flushSamples("pump_files_us")
        SubtitlePerf.flushSamples("pump_row_us")
        SubtitlePerf.flushSamples("pump_categories_us")
        SubtitlePerf.flushSamples("pump_me_us")
        SubtitlePerf.flushSamples("pump_meta_us")
        SubtitlePerf.flushSamples("pump_other_us")
        SubtitlePerf.flushSamples("me_rpc_us")
        SubtitlePerf.flushSamples("row_rpc_us")
        let (n, totalUs, maxUs) = pixelUploadPerfStats()
        if (n > 0) {
            println("[perf] tex_upload count=${n} avg=${totalUs / n / 1000}ms max=${maxUs / 1000}ms")
            pixelUploadPerfReset()
        }
    }

    // 已在途/已排队/已完成的 key 直接跳过（状态机去重，队列不会进重）；否则置 loading
    // 并提交 img:<key> 任务。key 约定：asset:<assetId>（封面/资产）、athumb:<assetId>
    // （资产缩略图，300px 档）、page:<arcid>:<pagePath>（阅读页）与
    // thumb:<arcid>:<pagePath>（300px 缩略图档）。
    // highPriority：当前可见的关键图（阅读当前页）置 true，滚屏封面/预取用默认 false。
    public func requestImage(key: String, url: String, highPriority!: Bool = false): Unit {
        if (key.size == 0) {
            return
        }
        if (key.startsWith("remote:")) {
            rememberRemoteImage(key, url)
        }
        let st = imageState(key)
        if (st.value == "loading" || st.value == "ready") {
            imgDiag("[img] request-skip key=${key} state=${st.value} hi=${highPriority}")
            return
        }
        imgDiag("[img] request key=${key} hi=${highPriority} active=${activeImages} qhi=${imageQueueHi.size} qlo=${imageQueueLo.size}")
        st.value = "loading"
        // LANLU_PERF 打点：记录首次请求时刻（e2e 起点；重试不覆盖，保留用户最早等待点）。
        if (SubtitlePerf.enabled() && !imgPerfT0.contains(key)) {
            imgPerfT0[key] = MonoTime.now()
        }
        if (activeImages >= 8) {
            // 按优先级进各自 FIFO：高优先级始终先于低优先级补位（P2.8，无整队列复制）。
            if (highPriority) {
                imageQueueHi.add(QueuedImageTask(key, url))
            } else {
                imageQueueLo.add(QueuedImageTask(key, url))
            }
            return
        }
        startImageTask(key, url)
    }

    // 取消未开始的排队请求（滚出屏幕的封面等）：从两个优先级队列移除并复位状态，
    // 之后重新可见时 requestImage 可再次入队。已开始/在途任务不干预——
    // 其完成结果落磁盘/staged 缓存无害（P2.7 的协作式取消点会跳过解码）。
    // 仅 UI 线程调用（同 requestImage/pump 纪律）。
    // 图片状态复位代际：任何把已请求 key 复位为 "" 的路径（cancelImage 队列取消、
    // 像素纹理 LRU 逐出回调）都 +1。条漫可见区请求去重缓存（reader_stage.cj）以此为
    // 输入之一——不复位的复位路径会让缓存漏掉重新请求。retryImage 同步复位并重入队，
    // 无中间窗口，不参与。
    public var imageResetEpoch: Int64 = 0

    public func cancelImage(key: String): Unit {
        // LANLU_PERF 打点：滚出屏幕取消排队时清掉 e2e 起点，重新可见后再请求从 0 计。
        if (SubtitlePerf.enabled()) {
            imgPerfT0.remove(key)
        }
        var i: Int64 = 0
        while (i < imageQueueHi.size) {
            if (imageQueueHi[i].key == key) {
                let _ = imageQueueHi.remove(at: i)
                imageState(key).value = ""
                imageResetEpoch++
                return
            }
            i++
        }
        i = 0
        while (i < imageQueueLo.size) {
            if (imageQueueLo[i].key == key) {
                let _ = imageQueueLo.remove(at: i)
                imageState(key).value = ""
                imageResetEpoch++
                return
            }
            i++
        }
    }

    // 打开阅读器前清掉详情页缩略图等排队中的 thumb:/athumb: 请求：长档案详情会一次
    // 排入大量 thumb:，若不清理会占满补位队列拖慢阅读页。已开始/在途任务保留完成
    //（结果落盘/解码缓存无害）；回到详情页时组件重建会经 requestImage 重新排队。
    private func cancelQueuedPageThumbnails(): Unit {
        var i = imageQueueHi.size - 1
        while (i >= 0) {
            let k = imageQueueHi[i].key
            if (k.startsWith("thumb:") || k.startsWith("athumb:")) {
                let _ = imageQueueHi.remove(at: i)
                imageState(k).value = ""
                imageResetEpoch++
            }
            i--
        }
        i = imageQueueLo.size - 1
        while (i >= 0) {
            let k = imageQueueLo[i].key
            if (k.startsWith("thumb:") || k.startsWith("athumb:")) {
                let _ = imageQueueLo.remove(at: i)
                imageState(k).value = ""
                imageResetEpoch++
            }
            i--
        }
    }

    // url 为 requestImage 已解析好的下载地址（站内相对路径带 Bearer；remote: 为绝对 URL
    // 走 externalClient），随队列条目原样保存，不再从含冒号的 key 反推拆分。
    private func startImageTask(key: String, url: String): Unit {
        // avatar:<profileId>:<username> 是登录页免登录头像预览：按 profileId 建临时匿名 API，
        // 下载完成后必须 finally close，避免每次输入用户名泄漏连接池。
        var resolved: ?(LanluApi, Bool) = None
        if (key.startsWith("avatar:")) {
            let rest = key.removePrefix("avatar:")
            match (rest.indexOf(":")) {
                case Some(sep) =>
                    match (settings.profileById(rest[0..sep])) {
                        case Some(prof) =>
                            resolved = Some((LanluApi(prof.baseUrl, connectTimeout: Some(Duration.second * 2)), true))
                        case None => ()
                    }
                case None => ()
            }
        } else {
            match (api) {
                case Some(x) => resolved = Some((x, false))
                case None => ()
            }
        }
        let (a, ownsApi) = match (resolved) {
            case Some(v) => v
            case None =>
                imageState(key).value = "error"
                return
        }
        // 防御：page:/thumb: 畸形 key（pagePath 缺分隔符）直接置 error 返回，
        // 避免切出空 arcid 发出必然 404 的请求（key 由内部生成，正常不会触发）。
        if ((key.startsWith("page:") && key.removePrefix("page:").indexOf(":").isNone()) || (key.startsWith("thumb:") &&
            key.removePrefix("thumb:").indexOf(":").isNone()) || (key.startsWith("avatar:") &&
            key.removePrefix("avatar:").indexOf(":").isNone())) {
            if (ownsApi) {
                a.close()
            }
            imageState(key).value = "error"
            return
        }
        activeImages++
        imgDiag("[img] start key=${key} active=${activeImages}")
        // LANLU_PERF 打点：requestImage → 实际开跑的排队等待（并发上限 8 的排队成本）。
        if (SubtitlePerf.enabled()) {
            match (imgPerfT0.get(key)) {
                case Some(t0) => SubtitlePerf.sampleUs("img_queuewait_us", (MonoTime.now() - t0).toMicroseconds())
                case None => ()
            }
        }
        let c = cache()
        // 图片任务走三级流水线（P1.6）：下载阶段在独立下载池（6 线程），完成后在下载
        // 线程内把解码阶段提交到独立解码池（4 线程、有界队列 32 背压）；两阶段都不再
        // 占用交互 API 池（#22）。activeImages 并发硬上限 8 与优先级插队语义不变
        //（见 requestImage/pump）。
        // 下载阶段使用独立命名空间 "imgdl:" 避免与解码阶段 "img:" 的 inflight 冲突
        //（workLoop 在 job 返回后才释放 inflight，job 内部 submitDecode 时下载条目仍在）；
        // 解码阶段使用 "img:" 使 UI dispatch 正常处理结果。single-flight 已在 ImageCache
        // 层保证磁盘只下载一次。
        let submitted = worker.submitDownload(
            "imgdl:${key}",
            {
                =>
                    try {
                    // 下载写入器：流式把原始字节写入缓存临时文件（固定缓冲，不随
                    // 图片大小增长）；返回本次落盘字节数（#10 周期 sweep 的写入触发计数）。
                    let writer = ImageWriter(this, a, key, url)
                    // 缓存原始字节（工作线程上流式落盘，按原始资源 key 去重/共用：thumb
                    // 与 page 共享同一份原始页面文件）
                    let rawKey = rawKeyFor(key)
                    let dlT0 = MonoTime.now()
                    imgDiag("[img] dl-begin key=${key} raw=${rawKey}")
                    let path = c.ensureCached(rawKey, writer)
                    imgDiag("[img] dl-cached key=${key} path=${path}")
                    // LANLU_PERF 打点：下载+落盘（命中磁盘缓存时≈0）。
                    if (SubtitlePerf.enabled()) {
                        let dlUs = (MonoTime.now() - dlT0).toMicroseconds()
                        SubtitlePerf.sampleUs("img_download_us", dlUs)
                        perfStageMark(key, 0, dlUs)
                    }
                    // 下载完成 → 提交解码阶段（解码池；队列满则阻塞下载线程产生背压）。
                    // 解码阶段使用 "img:" 命名空间（与下载阶段 "imgdl:" 分开），inflight
                    // 不冲突；UI dispatch 按 "img:" 正常处理解码结果。
                    imgDiag("[img] dl-submit-decode key=${key}")
                    let ok = worker.submitDecode(
                        "img:${key}",
                        {
                            =>
                                imgDiag("[img] dec-begin key=${key}")
                                // 协作式取消点：下载完成但图片已不可见（状态被复位/取消）时
                                // 保留磁盘缓存并跳过解码（省 CPU；重新可见时再解码）。
                                if (!isImageWanted(key)) {
                                    imgDiag("[img] dec-skip key=${key} state=${imageState(key).value}")
                                    return (key, Option<NativeDecodedImage>.None)
                                }
                                // vips 按展示 key 档位缩小解码原生 RGBA；纹理创建留给 UI 线程
                                // 首帧惰性完成。解码失败时 decodeCachedOrEvict 会先剔除坏缓存
                                //（原始 key 条目）再抛出，重试可重新拉取。解码期间标记引用，
                                // sweep 不得删除正在被 vips 打开的文件（P2.9）。
                                c.markReferenced(rawKey)
                                let decT0 = MonoTime.now()
                                let d = try {
                                    decodeCachedOrEvict(c, rawKey, path, maxDimension: decodeMaxDimension(key))
                                } finally {
                                    c.clearReferenced(rawKey)
                                }
                                // LANLU_PERF 打点：vips 解码（含 shrink-on-load/resize/圆角前）。
                                if (SubtitlePerf.enabled()) {
                                    let decUs = (MonoTime.now() - decT0).toMicroseconds()
                                    SubtitlePerf.sampleUs("img_decode_us", decUs)
                                    perfStageMark(key, 1, decUs)
                                }
                                // 封面圆角在工作线程内完成（原生内存直改 alpha，避免 UI dispatch
                                // 遍历整张封面像素）；阅读页（page:/thumb:）不处理。
                                if (key.startsWith("asset:") || key.startsWith("remote:")) {
                                    roundCoverAlphaNative(d)
                                }
                                imgDiag("[img] dec-done key=${key} ${d.width}x${d.height}")
                                return (key, Some(d))
                        }
                    )
                    if (!ok) {
                        throw Exception("解码任务提交失败: ${key}")
                    }
                    return true
                    } finally {
                        if (ownsApi) {
                            a.close()
                        }
                    }
            }
        )
        // 同名任务在途时 submit 去重返回 false：回滚并发计数，否则旧任务只减一次导致额度泄漏。
        // 状态保持 loading，由在途任务完成时经 dispatch/finishImageTask 正常设置，
        // 因此 retryImage 打到在途 key 也无害（无需额外短路）。
        imgDiag("[img] submit-dl key=${key} ok=${submitted} active=${activeImages}")
        if (!submitted) {
            activeImages--
            if (ownsApi) {
                a.close()
            }
        }
    }

    // 图片任务结束（成功或失败都调）：计数复位并补发队首（高优先级队列先于普通队列）。
    private func finishImageTask(): Unit {
        activeImages--
        if (activeImages < 0) {
            activeImages = 0
        }
        imgDiag("[img] finish active=${activeImages} qhi=${imageQueueHi.size} qlo=${imageQueueLo.size}")
        if (imageQueueHi.size > 0) {
            let next = imageQueueHi.remove(at: 0)
            startImageTask(next.key, next.url)
        } else if (imageQueueLo.size > 0) {
            let next = imageQueueLo.remove(at: 0)
            startImageTask(next.key, next.url)
        }
    }

    public func retryImage(key: String, url: String): Unit {
        imageState(key).value = ""
        requestImage(key, url)
    }

    // 远程封面 key 派生（UI 线程调用；hash 保证 key 只含 ASCII 安全字符，可作磁盘缓存名）。
    public func remoteImageKey(url: String): String {
        "remote:${fnv1a64Hex(url.trimAscii())}"
    }

    private func rememberRemoteImage(key: String, url: String): Unit {
        synchronized(remoteImageMutex) {
            remoteImageUrls[key] = url.trimAscii()
        }
    }

    public func remoteImageUrlFor(key: String): String {
        synchronized(remoteImageMutex) {
            match (remoteImageUrls.get(key)) {
                case Some(url) => url
                case None => ""
            }
        }
    }

    // ---- 在线源快照（对齐 Web source-snapshot-cache：列表条目/已取元数据在会话内缓存，
    // 进入 source 详情先展示快照，后台刷新失败时保留快照而不落错误态）----

    private func cloneArchiveMeta(m: ArchiveMeta): ArchiveMeta {
        let c = ArchiveMeta()
        c.arcid = m.arcid
        c.title = m.title
        c.description = m.description
        c.archivetype = m.archivetype
        c.filename = m.filename
        c.relativePath = m.relativePath
        c.thumbnailHash = m.thumbnailHash
        for (t in m.tags) {
            c.tags.add(t)
        }
        for (cap in m.capabilities) {
            c.capabilities.add(cap)
        }
        c.coverAssetId = m.coverAssetId
        c.coverUrl = m.coverUrl
        c.backdropAssetId = m.backdropAssetId
        c.clearlogoAssetId = m.clearlogoAssetId
        c.pagecount = m.pagecount
        c.progress = m.progress
        c.size = m.size
        c.isnew = m.isnew
        c.isfavorite = m.isfavorite
        c.release_at = m.release_at
        c.created_at = m.created_at
        c.updated_at = m.updated_at
        c.lastreadtime = m.lastreadtime
        c
    }

    private func rememberSourceSnapshot(item: SourceItem): Unit {
        if (item.sourceNamespace.size == 0 || item.remoteId.size == 0) {
            return
        }
        let id = item.sourceId()
        if (!sourceItemSnapshots.contains(id)) {
            sourceSnapshotOrder.add(id)
        }
        sourceItemSnapshots[id] = item
        if (sourceSnapshotOrder.size > 120) {
            let drop = sourceSnapshotOrder.size - 120
            var i: Int64 = 0
            while (i < drop) {
                let oldest = sourceSnapshotOrder[0]
                sourceSnapshotOrder.remove(at: 0)
                sourceItemSnapshots.remove(oldest)
                i += 1
            }
        }
    }

    private func rememberSourceMetaSnapshot(arcid: String, m: ArchiveMeta): Unit {
        if (sourceNamespace(arcid).size == 0 || m.arcid.size == 0) {
            return
        }
        if (!sourceMetaSnapshots.contains(arcid)) {
            sourceMetaOrder.add(arcid)
        }
        sourceMetaSnapshots[arcid] = cloneArchiveMeta(m)
        if (sourceMetaOrder.size > 80) {
            let drop = sourceMetaOrder.size - 80
            var i: Int64 = 0
            while (i < drop) {
                let oldest = sourceMetaOrder[0]
                sourceMetaOrder.remove(at: 0)
                sourceMetaSnapshots.remove(oldest)
                i += 1
            }
        }
    }

    private func rememberSourceLibrarySnapshots(items: ArrayList<SourceLibraryItem>): Unit {
        for (it in items) {
            if (it.sourceNamespace.size == 0 || it.remoteId.size == 0) {
                continue
            }
            let id = "source:${it.sourceNamespace}:${it.remoteId}"
            if (sourceItemSnapshots.contains(id)) {
                continue
            }
            let item = SourceItem()
            item.sourceNamespace = it.sourceNamespace
            item.remoteId = it.remoteId
            item.kind = it.kind
            item.title = it.title
            item.description = it.description
            item.tagsCsv = it.tagsCsv
            item.cover = it.cover
            item.pageCount = it.pageCount
            rememberSourceSnapshot(item)
        }
    }

    private func metadataFromSourceItem(item: SourceItem): ArchiveMeta {
        let m = ArchiveMeta()
        m.arcid = item.sourceId()
        m.title = item.displayTitle()
        m.description = item.displaySummary()
        let rawTags = item.tagsCsv.trimAscii()
        if (rawTags.size > 0) {
            for (t in rawTags.split(",")) {
                let trimmed = t.trimAscii()
                if (trimmed.size > 0) {
                    m.tags.add(trimmed)
                }
            }
        }
        m.coverUrl = item.cover.trimAscii()
        m.pagecount = item.pageCount
        m.archivetype = "image"
        m.progress = 0
        m.isnew = true
        m.isfavorite = false
        m
    }

    private func sourceDetailSnapshot(arcid: String): ?ArchiveMeta {
        if (sourceNamespace(arcid).size == 0) {
            return None
        }
        match (sourceMetaSnapshots.get(arcid)) {
            case Some(m) => return Some(cloneArchiveMeta(m))
            case None => ()
        }
        match (sourceItemSnapshots.get(arcid)) {
            case Some(item) => return Some(metadataFromSourceItem(item))
            case None => ()
        }
        None
    }

    // ---- 详情/阅读（Task 9/10 的视图调用）----

    public func openDetail(arcid: String): Unit {
        recommendedArchiveOriginScene = ""
        recommendedArchiveOriginSeedType = ""
        recommendedArchiveOriginSeedId = ""
        recommendedArchiveOriginId = ""
        match (page.value) {
            case Page.Shelf => setDetailOrigin(true, false)
            case Page.Source => setDetailOrigin(false, true)
            // 详情层级内继续跳转或阅读器返回时保留最初来源。
            case Page.Detail(_) | Page.Tank(_) | Page.Reader(_, _) => ()
            case _ => setDetailOrigin(false, false)
        }
        // 离开阅读器（典型路径就是 Esc/← 详情）前把进度尾巴发掉（去重丢尾教训）；
        // 无 pending 时为空操作。
        reader.flushProgress()
        playback.stop() // 离开阅读器停播（音频不带到详情页）
        lastLane = Book
        meta.value = None
        detailPages.value = ArchivePageView.empty(arcid: arcid)
        parentTanks.value = TankoubonView.empty(queryKey: "parent-tanks:${arcid}", language: language.value)
        relatedItems.value = SearchItemView.empty(queryKey: "related-archives:${arcid}", language: language.value)
        detailTagTranslations.value = TagTranslationView.empty(queryKey: "tag-translations:archive:${arcid}",
            language: language.value)
        detailLoadState.value = "loading"
        detailLoadError.value = ""
        detailMetaFromSnapshot = false
        detailPagesState.value = "loading"
        detailPagesError.value = ""
        navigate(Page.Detail(arcid))
        // source 详情先用快照立即呈现，后台仍刷新元数据；失败时保留快照（对齐 Web）。
        match (sourceDetailSnapshot(arcid)) {
            case Some(s) =>
                meta.value = Some(s)
                detailLoadState.value = "ready"
                detailMetaFromSnapshot = true
                syncSearchItemFromMeta(s)
                let snapBackdrop = if (s.backdropAssetId > 0) {
                    s.backdropAssetId
                } else {
                    s.coverAssetId
                }
                if (snapBackdrop > 0) {
                    requestBackdrop(arcid, snapBackdrop)
                } else if (s.coverUrl.trimAscii().size > 0) {
                    requestRemoteBackdrop(arcid, s.coverUrl)
                }
            case None => ()
        }
        // 没有可用服务器时**不要**让详情页停在"加载中"：直接落到错误态，
        // 用户能看到原因并返回（此前是 `?? return`，页面永久转圈 —— 真机复现）。
        let a = match (api) {
            case Some(x) => x
            case None =>
                let msg = t("login.noServersDetail")
                if (!detailMetaFromSnapshot) {
                    detailLoadState.value = "error"
                    detailLoadError.value = msg
                }
                detailPagesState.value = "error"
                detailPagesError.value = msg
                return
        }
        let lang = language.value
        let _ = worker.submitTagged("meta:${arcid}", lang, {=> a.metadata(arcid, lang: lang)})
        // 辅助卡片数据（页面预览/所属合集/相关推荐）：失败静默，卡片无数据即隐藏。
        let _ = worker.submit("dfiles:${arcid}", {=> a.files(arcid)})
        // 在线源档案没有站内合集归属/相关推荐/标签翻译，跳过这些无效请求（对齐 Web）。
        if (sourceNamespace(arcid).size == 0) {
            let _ = worker.submitTagged("ptanks:${arcid}", lang, {=> a.listArchiveTankoubons(arcid, lang: lang)})
            let _ = worker.submitTagged("related:${arcid}", lang, {=> a.relatedArchives(arcid, 12, lang: lang)})
            let _ = worker.submitTagged("tagtranslations:archive:${arcid}", lang, {
                => a.tagTranslations(lang, arcid: arcid)
            })
        }
    }

    public func retryDetail(arcid: String): Unit {
        openDetail(arcid)
    }

    // 打开合集详情：元数据 + 成员档案 + 相关合集三路并发。
    public func openTank(tankid: String): Unit {
        match (page.value) {
            case Page.Shelf => setDetailOrigin(true, false)
            case Page.Source => setDetailOrigin(false, true)
            case Page.Detail(_) | Page.Tank(_) | Page.Reader(_, _) => ()
            case _ => setDetailOrigin(false, false)
        }
        tank.value = None
        tankMembers.value = SearchItemView.empty(queryKey: "tank-members:${tankid}", language: language.value)
        tankRelated.value = TankoubonView.empty(queryKey: "tank-related:${tankid}", language: language.value)
        tankFilter.value = ""
        detailTagTranslations.value = TagTranslationView.empty(queryKey: "tag-translations:tank:${tankid}",
            language: language.value)
        tankLoadState.value = "loading"
        tankLoadError.value = ""
        tankMembersState.value = "loading"
        tankMembersError.value = ""
        navigate(Page.Tank(tankid))
        let a = match (api) {
            case Some(x) => x
            case None =>
                let msg = t("login.noServersDetail")
                tankLoadState.value = "error"
                tankLoadError.value = msg
                tankMembersState.value = "error"
                tankMembersError.value = msg
                return
        }
        let lang = language.value
        let _ = worker.submitTagged("tankmeta:${tankid}", lang, {=> a.getTankoubon(tankid, lang: lang)})
        // 成员档案按 256 项分批拉取并逐页写入 RocksDB membership，避免万级响应一次物化。
        let q = SearchQuery()
        q.tankoubonId = tankid
        q.sortby = "tank_order"
        q.order = "asc"
        q.pageSize = 256
        q.lang = lang
        let _ = worker.submitBulk("tankmembers:${tankid}", lang, {=> a.searchAll(q)})
        // 在线源合集没有站内相关合集/标签翻译，跳过无效请求。
        if (sourceNamespace(tankid).size == 0) {
            let _ = worker.submitTagged("tankrelated:${tankid}", lang, {
                => a.relatedTankoubons(tankid, 12, lang: lang)
            })
            let _ = worker.submitTagged("tagtranslations:tank:${tankid}", lang, {
                => a.tagTranslations(lang, tankid: tankid)
            })
        }
    }

    public func retryTank(tankid: String): Unit {
        openTank(tankid)
    }

    // 重取合集详情（成员增删/收藏切换成功后刷新）：与 openTank 同三路并发，
    // 但不清空现有 State、不切页（避免已渲染内容闪空）。同名任务在途去重兜底。
    private func refreshTankDetail(tankid: String): Unit {
        let a = api ?? return
        let lang = language.value
        let _ = worker.submitTagged("tankmeta:${tankid}", lang, {=> a.getTankoubon(tankid, lang: lang)})
        let q = SearchQuery()
        q.tankoubonId = tankid
        q.sortby = "tank_order"
        q.order = "asc"
        q.pageSize = 256
        q.lang = lang
        let _ = worker.submitBulk("tankmembers:${tankid}", lang, {=> a.searchAll(q)})
        if (sourceNamespace(tankid).size == 0) {
            let _ = worker.submitTagged("tankrelated:${tankid}", lang, {
                => a.relatedTankoubons(tankid, 12, lang: lang)
            })
        }
    }

    // 合集主操作：从首个成员档案开始阅读（按钮在无成员时禁用，不会空调用）。
    public func startTankReading(): Unit {
        let members = tankMembers.value
        if (members.size == 0) {
            return
        }
        openReader(members[0].arcid, 1)
    }

    // backdrop 模糊背景：元数据到货后，若有封面则提交 worker 任务，将封面缩到 ~256px 宽
    // 并经 vips 高斯模糊后解码为 RGBA 像素，供 detail_view 以 PixelImageView 放大为背景。
    // 失败静默（不 toast，不阻塞页面），backdrop 区域回退为纯色渐变。
    private func requestBackdrop(arcid: String, assetId: Int64): Unit {
        let a = api ?? return
        let imgKey = "backdrop:${arcid}"
        let c = cache()
        let _ = worker.submit(
            imgKey,
            {
                =>
                    // 与普通封面共享 asset:<id> 原始缓存文件（只分别执行普通解码或高斯
                    // 模糊解码），避免同一封面产生两份磁盘缓存。
                    let writer = ImageWriter(this, a, "asset:${assetId}", "/api/assets/${assetId}")
                    let rawKey = "asset:${assetId}"
                    let path = c.ensureCached(rawKey, writer)
                    let d = decodeBackdrop(path, 256)
                    return (imgKey, d)
            }
        )
    }


    // 在线源封面 backdrop：远程封面经无鉴权外部客户端下载后做模糊解码（与资产封面
    // 同一条缓存管线，rawKey 复用 remote:<hash> 磁盘缓存）。
    private func requestRemoteBackdrop(arcid: String, coverUrl: String): Unit {
        let url = coverUrl.trimAscii()
        if (url.size == 0) {
            return
        }
        let imgKey = "backdrop:${arcid}"
        let state = imageState(imgKey)
        if (state.value == "loading" || state.value == "ready") {
            return
        }
        let a = api ?? return
        state.value = "loading"
        let remoteKey = remoteImageKey(url)
        rememberRemoteImage(remoteKey, url)
        let keyCopy = remoteKey
        let c = cache()
        let _ = worker.submit(
            imgKey,
            {
                =>
                    let writer = ImageWriter(this, a, keyCopy, url)
                    let path = c.ensureCached(keyCopy, writer)
                    let d = decodeBackdrop(path, 256)
                    (imgKey, d)
            }
        )
    }

    // 阅读器音频封面背景：与详情页相同，在图片工作线程完成缩放和真高斯模糊。
    public func requestAudioBackdrop(assetId: Int64): String {
        let imgKey = "backdrop:audio:${assetId}"
        let state = imageState(imgKey)
        if (state.value == "loading" || state.value == "ready") {
            return imgKey
        }
        state.value = "loading"
        let a = api ?? return imgKey
        let c = cache()
        let _ = worker.submit(
            imgKey,
            {
                =>
                    // 与普通封面共享 asset:<id> 原始缓存文件，只解码档/模糊参数不同。
                    let writer = ImageWriter(this, a, "asset:${assetId}", "/api/assets/${assetId}")
                    let rawKey = "asset:${assetId}"
                    let path = c.ensureCached(rawKey, writer)
                    let d = decodeBackdrop(path, 320, blurSigma: 14.0)
                    return (imgKey, d)
            }
        )
        imgKey
    }

    public func openReader(arcid: String, startPage: Int64): Unit {
        if (recommendedArchiveOriginScene.size > 0 && recommendedArchiveOriginId == arcid) {
            trackRecommendation(recommendedArchiveOriginScene, recommendedArchiveOriginSeedType,
                recommendedArchiveOriginSeedId, "archive", arcid, "open_reader")
            recommendedArchiveOriginScene = ""
            recommendedArchiveOriginSeedType = ""
            recommendedArchiveOriginSeedId = ""
            recommendedArchiveOriginId = ""
        }
        match (page.value) {
            case Page.Shelf => setDetailOrigin(true, false)
            case Page.Source => setDetailOrigin(false, true)
            case _ => ()
        }
        playback.stop() // 换档案/重进阅读器：停掉上一媒体（旧进程不得泄漏）
        cancelQueuedPageThumbnails()
        lastLane = Book // 与 reader.open 的 activeLane=Book 复位对齐
        readerArcid = arcid
        pages.value = ArchivePageView.empty(arcid: arcid)
        // 顶栏标题/收藏态随档案切换：清掉上一档案的元数据，避免迟到结果显示错档案。
        meta.value = None
        detailMetaFromSnapshot = false
        // 无缝续读状态复位：候选/在途标记/解析缓存不跨档案（reader.open 内重置流）。
        appendInFlight = false
        appendResolvedFrom = ""
        readerNextId = ""
        readerNextCoverKey = ""
        readerNextTitle.value = ""
        // 状态机 0 基流索引；Page.Reader 路由与 readerIndex State 维持 1 基显示页码。
        reader.open(arcid, startPage - 1)
        readerIndex.value = reader.displayPage
        readerPageSlider.value = Float32(reader.displayPage)
        // 自动播放计时重置：每次进入阅读器都从此刻开始计时，避免继承旧的
        // lastAutoPlayTurnMs（来自上一本书或 AppModel 初始值 0）导致立即触发翻页并误判末页。
        // 必须在 api ?? return 之前，否则离线模式会跳过重置。
        lastAutoPlayTurnMs = reader.clock()
        navigate(Page.Reader(arcid, startPage))
        let a = api ?? return
        let _ = worker.submit("files:${arcid}", {=> a.files(arcid)})
        // 顶栏标题与收藏态（reader-redesign #topbar）：复用元数据通道。
        let lang = language.value
        let _ = worker.submitTagged("meta:${arcid}", lang, {=> a.metadata(arcid, lang: lang)})
    }

    // 翻到显示页码 n（1 基）：seamlessNext 开 = 当前 segment 内页码，关 = 全局页码
    //（对齐 frontend slider 语义）；流索引换算在 ReaderModel.gotoDisplayPage 内。
    public func gotoPage(n: Int64): Unit {
        reader.gotoDisplayPage(n - 1)
        readerIndex.value = reader.displayPage
        readerPageSlider.value = Float32(reader.displayPage)
    }

    // 条漫滚动位置 -> 0 基流索引。这里不能走 gotoPage（其入参是当前 segment 的
    // 1 基显示页码），否则无缝续读跨 segment 后会跳回错误页。滚动只在实际跨页时
    // 广播，避免每个滚轮事件都重建整棵阅读器视图。
    public func syncWebtoonScrollPage(streamIndex: Int64): Unit {
        if (streamIndex == reader.index) {
            return
        }
        reader.gotoPage(streamIndex)
        readerIndex.value = reader.displayPage
        readerPageSlider.value = Float32(reader.displayPage)
        readerVersion.value += 1
    }

    // dock Book lane 的 ‹ ›：按阅读顺序步进一个 spread（方向换算不需要——dock 按钮
    // 语义就是「上一页/下一页」逻辑方向）。镜像同步与版本广播同 readerKeyTurn。
    public func readerTurnPage(forward: Bool): Unit {
        reader.turnPage(forward)
        readerIndex.value = reader.displayPage
        readerPageSlider.value = Float32(reader.displayPage)
        readerVersion.value += 1
        perfReaderTurnMark()
    }

    // html 页 PgUp/PgDn/空格：先页内按视口高翻滚（重叠 24px）；到底/到顶后
    // 外溢现有翻页语义。返回是否消费（非 html 页/未就绪返回 false 由调用方放行）。
    public func readerHtmlPageTurn(down!: Bool): Bool {
        if (htmlPage.state != "ready") {
            return false
        }
        let vh = Float32(htmlPage.viewportHeight())
        if (vh <= 0.0) {
            return false
        }
        let delta = max(24.0, vh - 24.0)
        let moved = htmlPage.scrollBy(if (down) {
            delta
        } else {
            -delta
        })
        if (!moved) {
            reader.turnPage(down)
            readerIndex.value = reader.displayPage
            readerPageSlider.value = Float32(reader.displayPage)
        }
        readerVersion.value += 1
        true
    }

    // 方向键翻页（T2 阅读舞台接线）：cui Key 已在视图层映射为 KeyCode，方向换算
    //（RTL 反转/TTB 上下/webtoon 不响应）全部在 ReaderModel.keyDirection 内；
    // None（webtoon/无效键）自然不翻页。命中后同步 1 基镜像并 bump readerVersion——
    // 舞台的自绘翻页动画靠 readerVersion 触发的重建检测 index 变化。
    public func readerKeyTurn(key: KeyCode): Unit {
        match (reader.keyDirection(key)) {
            case Some(forward) =>
                // HTML 双页先在当前章节内翻 spread；到章节边界才进入前/后一档案页。
                // 单页 HTML 同样保留“先滚正文、再翻档案页”的既有语义。
                if (htmlPage.state == "ready" && readerHtmlPageTurn(down: forward)) {
                    return
                }
                reader.turnPage(forward)
                readerIndex.value = reader.displayPage
                readerPageSlider.value = Float32(reader.displayPage)
                readerVersion.value += 1
                perfReaderTurnMark()
            case None => ()
        }
    }

    // 进度回传：PUT /api/archives/:id/progress/:page，任务名 progress（失败静默，见 handleError）。
    // 兼容委托：翻页上报已由 ReaderModel 防抖管线接管，这里把 pending 尾巴立即发出即可。
    public func reportProgress(): Unit {
        reader.flushProgress()
    }

    // 预取目标快照：上一次预取集合与本次的差集 = 已离开预取区的页，取消其未开始任务
    //（P2.7 可见性驱动取消；已开始的让其完成，结果落磁盘/staged 无害）。
    private var lastPrefetchKeys = HashSet<String>()

    // 预取当前页前后各 2 页（经图片管线，并发上限由 requestImage 保证）。
    // 阅读页取高优先级：用户很快会翻到，不能排在详情缩略图/封面等普通图之后。
    // 只预取图片页（同 reader.onPrefetch 接线处的守卫）：audio/video/html 页
    // 不经图片管线展示，预取必然 4xx/5xx 或解码失败，且 error 态不挡 requestImage
    // 重复入队——音频档案里这会让每页翻页都重试全部曲目（重试风暴）。
    public func prefetchAround(): Unit {
        let total = pages.value.size
        let cur = readerIndex.value
        let next = HashSet<String>()
        for (d in [-2, -1, 1, 2]) {
            let idx = cur + d
            if (idx >= 1 && idx <= total) {
                let p = pages.value[idx - 1]
                if (p.pageType == "image" || p.pageType == "") {
                    let pid = p.id
                    let key = "page:${readerArcid}:${pid}"
                    next.add(key)
                    requestImage(key, "/api/archives/${percentEncode(readerArcid)}/page?path=${percentEncode(pid)}",
                        highPriority: true)
                }
            }
        }
        // 离开预取区且尚未开始的任务取消（排队中移除；在途/已完成的跳过）。
        for (old in lastPrefetchKeys) {
            if (!next.contains(old)) {
                cancelImage(old)
            }
        }
        lastPrefetchKeys = next
    }

    // ---- 阅读器顶栏（T13：reader-redesign #topbar）----
    // ReaderModel 是纯逻辑类（属性非 State），影响 UI 的变更经 readerVersion 通知视图重建：
    // 顶栏/阅读页先读 readerVersion.value 订阅，再读 reader.* 普通属性。
    public let readerVersion = State<Int64>(0)
    // chrome 可见性镜像（pump 比对同步；autoHide 超时/open 复位等非视图路径的兜底出口）。
    private var lastChromeSync: Bool = true
    // 当前 spread 的媒体镜像。媒体加载只随内容 spread 变化，绝不能随 dock 展开项变化。
    private var lastLane: LaneId = Book
    // 当前 spread 的 html 页镜像（-1=无）：html 会话生命周期只跟 spread 走。
    private var lastHtmlPageIdx: Int64 = -1
    // 自动播放计时：上次自动翻页（或开关/间隔变更）的时钟读数（reader.clock 基准）。
    private var lastAutoPlayTurnMs: Int64 = 0
    // ---- 无缝续读：下一档案解析/拼接状态 ----
    private var appendInFlight = false // 解析/拼接在途（防重；openReader 复位）
    private var appendResolvedFrom = "" // 已完成解析链的源 arcid（成败都记，避免重复打）
    private var readerNextId = "" // 候选档案 id（""=未解析到）
    public var readerNextCoverKey = "" // 候选封面 asset key（""=无；结束页卡片用）

    // 候选档案标题（结束页卡片「下一档案：X」；seamless 关时也预解析）。
    public let readerNextTitle = State<String>("")

    // 顶栏 ⇄ 钮：循环切换阅读模式（ltr→rtl→ttb→webtoon→ltr），持久化在 ReaderModel 内完成。
    public func cycleReadingMode(): Unit {
        let next = match (reader.mode) {
            case ReadingMode.SingleLtr => ReadingMode.SingleRtl
            case ReadingMode.SingleRtl => ReadingMode.SingleTtb
            case ReadingMode.SingleTtb => ReadingMode.Webtoon
            case ReadingMode.Webtoon => ReadingMode.SingleLtr
        }
        reader.setMode(next)
        readerVersion.value += 1
    }

    // 舞台中央点击：显隐 chrome（顶栏）。
    public func toggleReaderChrome(): Unit {
        reader.toggleChrome()
        readerVersion.value += 1
    }

    // 鼠标/键盘活动：刷新自动隐藏计时；chrome 因此重新亮出时立即同步视图
    //（隐藏→亮出方向由 pump 的镜像比对兜底，二者都是 setIfChanged 语义，空转零成本）。
    public func noteReaderActivity(): Unit {
        let before = reader.chromeVisible
        reader.noteActivity()
        if (reader.chromeVisible != before) {
            readerVersion.value += 1
        }
    }

    // ---- 阅读器面板/浮层（State，视图直接订阅）----

    // 设置面板与页面导航侧栏互斥：开一个关另一个（屏幕右侧只有一块抽屉空间）。
    public let readerSettingsOpen = State<Bool>(false)
    public let readerSidebarOpen = State<Bool>(false)
    // 媒体信息浮层开关：初值取 settings（持久化键 readerShowInfo）。
    public let readerShowInfo: State<Bool>
    // dock 页码 Slider 绑定：State 已实现 Bindable<Float32>，直接绑它即可；
    // 本镜像只随 gotoPage/openReader/页表到货同步（Slider 拖动提交仍走 gotoPage）。
    public let readerPageSlider = State<Float32>(1.0)
    // 自动播放间隔 Slider 镜像（reader_panels 设置抽屉）：模型侧写入时同步镜像，
    // 镜像与模型值不一致即为用户拖动，视图构建期提交 setReaderAutoPlayInterval。
    public let autoPlayIntervalSlider = State<Float32>(3.0)

    public func toggleReaderSettings(): Unit {
        readerSettingsOpen.value = !readerSettingsOpen.value
        if (readerSettingsOpen.value) {
            readerSidebarOpen.value = false
        }
    }

    public func toggleReaderSidebar(): Unit {
        readerSidebarOpen.value = !readerSidebarOpen.value
        if (readerSidebarOpen.value) {
            readerSettingsOpen.value = false
        }
    }

    public func closeReaderPanels(): Unit {
        readerSettingsOpen.value = false
        readerSidebarOpen.value = false
    }

    // 信息浮层开关：写 settings 并落盘（与 reader.onPersist 同款 saveSettings）。
    public func toggleReaderShowInfo(): Unit {
        readerShowInfo.value = !readerShowInfo.value
        settings.readerShowInfo = readerShowInfo.value
        persistSettings(settings)
    }

    // ---- 阅读选项的 UI 入口：委托 ReaderModel 持久化，bump readerVersion 通知视图 ----

    public func setReadingMode(m: ReadingMode): Unit {
        reader.setMode(m)
        readerVersion.value += 1
    }
    public func toggleReaderDoublePage(): Unit {
        reader.setDoublePage(!reader.doublePage)
        htmlPage.setDoublePage(reader.doublePage)
        applyHtmlThemeCss()
        readerVersion.value += 1
    }
    public func toggleReaderSplitCover(): Unit {
        reader.setSplitCover(!reader.splitCover)
        readerVersion.value += 1
    }
    public func toggleReaderLongPage(): Unit {
        reader.setLongPage(!reader.longPage)
        readerVersion.value += 1
    }
    public func toggleReaderTapTurnPage(): Unit {
        reader.setTapTurnPage(!reader.tapTurnPage)
        readerVersion.value += 1
    }
    public func toggleReaderDoubleTapZoom(): Unit {
        reader.setDoubleTapZoom(!reader.doubleTapZoom)
        readerVersion.value += 1
    }
    public func toggleReaderAutoHide(): Unit {
        reader.setAutoHide(!reader.autoHide)
        readerVersion.value += 1
    }
    public func toggleReaderSeamlessNext(): Unit {
        reader.setSeamlessNext(!reader.seamlessNext)
        readerVersion.value += 1
    }
    public func toggleReaderAutoPlay(): Unit {
        reader.setAutoPlay(!reader.autoPlay)
        // 开关变化即重置计时起点：开 → 从现在起一个间隔后首翻；关 → 残留计时不得翻页。
        lastAutoPlayTurnMs = reader.clock()
        readerVersion.value += 1
    }
    // 间隔变更即生效：重置计时起点，下一次翻页按新间隔起算；镜像同步回 Slider。
    public func setReaderAutoPlayInterval(n: Int64): Unit {
        reader.setAutoPlayIntervalSec(n)
        autoPlayIntervalSlider.value = Float32(reader.autoPlayIntervalSec)
        lastAutoPlayTurnMs = reader.clock()
        readerVersion.value += 1
    }

    // ---- html 阅读排版（M4.3）：字号/页边距档位，持久化 + 立即重建 UA CSS ----

    public func setReaderHtmlFontSize(n: Int64): Unit {
        reader.setHtmlFontSize(n)
        applyHtmlThemeCss()
        readerVersion.value += 1
    }

    public func setReaderHtmlMargin(n: Int64): Unit {
        reader.setHtmlMargin(n)
        applyHtmlThemeCss()
        readerVersion.value += 1
    }

    // 深浅色与排版档位统一的 UA CSS 应用出口（init / 主题切换 / 档位变更共用）。
    private func applyHtmlThemeCss(): Unit {
        htmlPage.setDoublePage(reader.doublePage)
        htmlPage.setThemeCss(
            htmlThemeCss(isLight(), fontSize: reader.htmlFontSize, margin: reader.htmlMargin,
                doublePage: reader.doublePage))
    }

    // ---- lane ⇄ 播放同步 ----

    // UI 手动切 lane：只改变 dock 展开的控制组。frontend 的 lane 不是内容源选择器，
    // 因此这里不得加载、停止或替换当前 spread 的媒体。
    public func syncReaderLane(l: LaneId): Unit {
        reader.setActiveLane(l)
        readerVersion.value += 1
    }

    // ---- 无缝续读：下一档案解析与拼接 ----

    // 候选是否已解析到（结束页「打开下一档案」按钮使能判定）。
    public func hasNextCandidate(): Bool {
        readerNextId.size > 0
    }

    // 结束页「打开下一档案」：候选已解析时整档打开（openReader 会复位拼接状态）。
    public func openReaderNext(): Unit {
        if (readerNextId.size == 0) {
            return
        }
        openReader(readerNextId, 1)
    }

    // 进入末尾虚拟页触发（ReaderModel.onAppendNext 出口）：
    // 解析候选（档案在合集 → 合集内下一章；否则 relatedArchives 第一个未拼过的），
    // seamlessNext 开时继续取页表自动拼接，关时只展示候选。worker 线程跑，drain 回填。
    private func startAppendNext(arcid: String): Unit {
        if (appendInFlight || appendResolvedFrom == arcid) {
            return
        }
        let a = match (api) {
            case Some(x) => x
            case None =>
                // 离线（快照装置）：直接落失败态，结束页显示「没有下一档案」。
                reader.appendNextFailed("没有下一档案了")
                readerVersion.value += 1
                return
        }
        appendInFlight = true
        let appended = reader.appendedArcids
        let seamless = reader.seamlessNext
        let lang = language.value
        let _ = worker.submitTagged(
            "next.resolve",
            lang,
            {
                =>
                    var candidate: ?(String, String, Int64) = None
                    let tanks = a.listArchiveTankoubons(arcid, lang: lang)
                    if (tanks.size > 0) {
                        // 合集内按 tank_order 找当前档案的下一章（跳过已拼接的）。
                        let q = SearchQuery()
                        q.tankoubonId = tanks[0].id
                        q.sortby = "tank_order"
                        q.order = "asc"
                        q.pageSize = 256
                        q.lang = lang
                        let members = a.searchAll(q).items
                        var i: Int64 = 0
                        while (i < members.size) {
                            if (members[Int64(i)].arcid == arcid) {
                                var j = i + 1
                                while (j < members.size) {
                                    let m = members[Int64(j)]
                                    if (!appended.contains(m.arcid)) {
                                        candidate = Some((m.arcid, m.title, m.coverAssetId))
                                        break
                                    }
                                    j++
                                }
                                break
                            }
                            i++
                        }
                    }
                    if (candidate.isNone()) {
                        for (r in a.relatedArchives(arcid, 10, lang: lang)) {
                            if (!appended.contains(r.arcid)) {
                                candidate = Some((r.arcid, r.title, r.coverAssetId))
                                break
                            }
                        }
                    }
                    (arcid, seamless, candidate)
            }
        )
    }

    // spread 内容 → 播放联动：音视频统一走 libVLC，视频额外读取内存帧；
    // 无媒体的 spread 才停播。调用方只传 reader.spreadMediaLane()。
    private func syncPlaybackToLane(l: LaneId): Unit {
        match (l) {
            case Audio(i) => match (reader.pageAt(i)) {
                case Some(p) =>
                    let arc = reader.arcidOfReal(i)
                    let url = "${activeBaseUrl()}/api/archives/${percentEncode(arc)}/page?path=${percentEncode(p.sourcePath)}"
                    let token = match (settings.activeProfile()) {
                        case Some(profile) => profile.token
                        case None => match (selectedProfile()) {
                            case Some(profile) => profile.token
                            case None => ""
                        }
                    }
                    let proxy = match (mediaProxy) {
                        case Some(existing) => existing
                        case None =>
                            let created = MediaProxy()
                            mediaProxy = Some(created)
                            created
                    }
                    playback.loadRemote(arc, i, proxy.open(url, token), "", video: false)
                    playback.loadLyrics(p.lyricsAssetId)
                    // 进入音频页自动播放：已加载且未在播放时启动
                    if (playback.loaded && !playback.playing) {
                        playback.play()
                    }
                case None => ()
            }
            case Book => playback.stop()
            case Html(_) => playback.stop() // html 页无媒体；Blitz 离屏渲染不在此驱动
            case Video(i) => match (reader.pageAt(i)) {
                case Some(p) =>
                    let arc = reader.arcidOfReal(i)
                    let path = p.sourcePath
                    let url = "${activeBaseUrl()}/api/archives/${percentEncode(arc)}/page?path=${percentEncode(path)}"
                    let token = match (settings.activeProfile()) {
                        case Some(profile) => profile.token
                        case None => match (selectedProfile()) {
                            case Some(profile) => profile.token
                            case None => ""
                        }
                    }
                    let proxy = match (mediaProxy) {
                        case Some(existing) => existing
                        case None =>
                            let created = MediaProxy()
                            mediaProxy = Some(created)
                            created
                    }
                    playback.loadRemote(arc, i, proxy.open(url, token), "", stableCacheKey: "${arc}:${p.sourcePath}",
                        subtitleUrl: url, subtitleBearer: token)
                    playback.loadSubtitles(p.subtitleAttachments)
                    // 进入视频页自动播放：已加载且未在播放时启动
                    if (playback.loaded && !playback.playing) {
                        playback.play()
                    }
                case None => ()
            }
        }
    }

    public func close(): Unit {
        stopTaskStream()
        playback.stop()
        htmlPage.close()
        match (mediaProxy) {
            case Some(proxy) => proxy.close()
            case None => ()
        }
        match (api) {
            case Some(a) => a.close()
            case None => ()
        }
        match (offlineCache) {
            case Some(c) => c.close()
            case None => ()
        }
    }

    // 顶栏 ♥：切换当前档案收藏；元数据未到货（arcid 不匹配）时忽略，完成后由 dispatch 刷新 meta。
    public func toggleReaderFavorite(): Unit {
        match (meta.value) {
            case Some(m) =>
                if (m.arcid == readerArcid) {
                    toggleFavorite(readerArcid, !m.isfavorite)
                }
            case None => ()
        }
    }

    // 重取详情元数据（收藏/未读切换成功后由 dispatch 触发刷新）。
    public func refreshMeta(arcid: String): Unit {
        let a = api ?? return
        let lang = language.value
        let _ = worker.submitTagged("meta:${arcid}", lang, {=> a.metadata(arcid, lang: lang)})
    }

    // 元数据刷新/保存后把规范 SearchItem 投影写回共享对象：搜索/浏览行/书架/合集成员等
    // 视图按 rank 重读同一实体，标题、简介、标签等重叠字段不再各持一份拷贝。
    // 规范实体按 (language, arcid) 全库共享，因此只需：热窗/内存中的可见副本原地更新
    // （屏幕上正在显示的行），外加一次规范记录直查直写（实体在库中但不可见的场景）。
    // 旧实现按 rank 全扫描每个视图，persisted 视图每 rank 两次 RocksDB 点查，
    // 实测单次 meta 同步在 UI 线程耗时 25.8ms（大书库），还会把可见行挤出热窗。
    private func syncSearchItemFromMeta(meta: ArchiveMeta): Unit {
        if (meta.arcid.size == 0) {
            return
        }
        let synced = searchItemFromMeta(meta)
        let apply = {it: SearchItem => copySearchProjection(it, synced)}
        var found = false
        for (view in [items.value, relatedItems.value, tankMembers.value, shelfFavorites.value, shelfHistory.value,
            recentRead.value, recentFav.value]) {
            match (view.updateCachedCopy(meta.arcid, apply)) {
                case Some(it) =>
                    let _ = view.persist(it)
                    found = true
                case None => ()
            }
        }
        for (row in browseRows.value) {
            match (row.items.updateCachedCopy(meta.arcid, apply)) {
                case Some(it) =>
                    let _ = row.items.persist(it)
                    found = true
                case None => ()
            }
        }
        if (!found) {
            // 所有视图热窗均未命中：对规范实体键做一次直查直写，后续任意视图按 rank
            // 重读都会拿到新投影；实体本就不在库中（NotFound）时与旧扫描行为一致地跳过。
            for (view in [items.value, relatedItems.value, tankMembers.value, shelfFavorites.value, shelfHistory.value,
                recentRead.value, recentFav.value]) {
                match (view.loadByArcid(meta.arcid)) {
                    case Some(it) =>
                        copySearchProjection(it, synced)
                        let _ = view.persist(it)
                        return
                    case None => ()
                }
            }
        }
    }

    private func refreshDetailLocalized(arcid: String): Unit {
        let a = api ?? return
        let lang = language.value
        refreshMeta(arcid)
        if (sourceNamespace(arcid).size == 0) {
            let _ = worker.submitTagged("ptanks:${arcid}", lang, {=> a.listArchiveTankoubons(arcid, lang: lang)})
            let _ = worker.submitTagged("related:${arcid}", lang, {
                => a.relatedArchives(arcid, 12, lang: lang)
            })
        }
    }

    public func toggleFavorite(arcid: String, fav: Bool): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "favorite:${arcid}",
            {
                =>
                    a.setFavorite(arcid, fav)
                    return fav
            }
        )
    }

    // 档案卡收藏：乐观翻转首页/搜索/合集成员中的同一档案并立即重绘；
    // 失败由 handleError 统一 toast（不回滚，下次行/网格数据到货自愈）。
    // persisted 视图按 rank 线性扫描是 UI 线程上的 RocksDB 点查，空视图先短路。
    public func toggleFavoriteOnCard(arcid: String): Unit {
        var target = false
        var found = false
        if (items.value.size > 0) {
            for (it in items.value) {
                if (it.arcid == arcid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    let _ = items.value.persist(it)
                    break
                }
            }
        }
        for (row in browseRows.value) {
            if (row.items.size == 0) {
                continue
            }
            for (it in row.items) {
                if (it.arcid == arcid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    let _ = row.items.persist(it)
                    break
                }
            }
        }
        if (tankMembers.value.size > 0) {
            for (it in tankMembers.value) {
                if (it.arcid == arcid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    let _ = tankMembers.value.persist(it)
                    break
                }
            }
        }
        if (shelfFavorites.value.size > 0) {
            for (it in shelfFavorites.value) {
                if (it.arcid == arcid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    let _ = shelfFavorites.value.persist(it)
                    break
                }
            }
        }
        if (shelfHistory.value.size > 0) {
            for (it in shelfHistory.value) {
                if (it.arcid == arcid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    let _ = shelfHistory.value.persist(it)
                    break
                }
            }
        }
        if (!found) {
            return
        }
        items.value = items.value
        browseRows.value = browseRows.value
        tankMembers.value = tankMembers.value
        shelfFavorites.value = shelfFavorites.value
        shelfHistory.value = shelfHistory.value
        invalidateShelfDerived()
        toggleFavorite(arcid, target)
    }

    // 合集卡收藏：endpoint 与 frontend FavoriteService 的 tankoubon 分支一致。
    public func toggleTankFavoriteOnCard(tankid: String): Unit {
        var target = false
        var found = false
        for (it in items.value) {
            if (it.itemType == "tankoubon" && it.tankoubonId == tankid) {
                if (!found) {
                    target = !it.isfavorite
                    found = true
                }
                it.isfavorite = target
                let _ = items.value.persist(it)
                break
            }
        }
        for (row in browseRows.value) {
            for (it in row.items) {
                if (it.itemType == "tankoubon" && it.tankoubonId == tankid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    let _ = row.items.persist(it)
                    break
                }
            }
        }
        for (i in 0..parentTanks.value.size) {
            match (parentTanks.value.itemAt(i)) {
                case Some(it) =>
                    if (it.id == tankid) {
                        if (!found) {
                            target = !it.isfavorite
                            found = true
                        }
                        it.isfavorite = target
                        let _ = parentTanks.value.persist(it)
                        break
                    }
                case None => ()
            }
        }
        for (i in 0..tankRelated.value.size) {
            match (tankRelated.value.itemAt(i)) {
                case Some(it) =>
                    if (it.id == tankid) {
                        if (!found) {
                            target = !it.isfavorite
                            found = true
                        }
                        it.isfavorite = target
                        let _ = tankRelated.value.persist(it)
                        break
                    }
                case None => ()
            }
        }
        for (it in shelfFavorites.value) {
            if (it.itemType == "tankoubon" && it.tankoubonId == tankid) {
                if (!found) {
                    target = !it.isfavorite
                    found = true
                }
                it.isfavorite = target
                let _ = shelfFavorites.value.persist(it)
                break
            }
        }
        match (tank.value) {
            case Some(it) =>
                if (it.id == tankid) {
                    if (!found) {
                        target = !it.isfavorite
                        found = true
                    }
                    it.isfavorite = target
                    tank.value = Some(it)
                }
            case None => ()
        }
        if (!found) {
            return
        }
        items.value = items.value
        browseRows.value = browseRows.value
        parentTanks.value = parentTanks.value
        tankRelated.value = tankRelated.value
        shelfFavorites.value = shelfFavorites.value
        invalidateShelfDerived()
        let a = api ?? return
        let nextFavorite = target
        let _ = worker.submit(
            "tank-favorite:${tankid}",
            {
                =>
                    a.setTankFavorite(tankid, nextFavorite)
                    return nextFavorite
            }
        )
    }

    public func toggleIsNew(arcid: String, isNew: Bool): Unit {
        // 与 toggleFavoriteOnCard 一致：先乐观更新已加载投影中的同档案条目，再发请求；
        // 卡片右键菜单/批量栏/详情页共用，无需等待服务端重拉即可翻转「新/已读」标签。
        var found = false
        if (items.value.size > 0) {
            for (it in items.value) {
                if (it.arcid == arcid) {
                    it.isnew = isNew
                    let _ = items.value.persist(it)
                    found = true
                    break
                }
            }
        }
        for (row in browseRows.value) {
            if (row.items.size == 0) {
                continue
            }
            for (it in row.items) {
                if (it.arcid == arcid) {
                    it.isnew = isNew
                    let _ = row.items.persist(it)
                    found = true
                    break
                }
            }
        }
        if (tankMembers.value.size > 0) {
            for (it in tankMembers.value) {
                if (it.arcid == arcid) {
                    it.isnew = isNew
                    let _ = tankMembers.value.persist(it)
                    found = true
                    break
                }
            }
        }
        if (shelfFavorites.value.size > 0) {
            for (it in shelfFavorites.value) {
                if (it.arcid == arcid) {
                    it.isnew = isNew
                    let _ = shelfFavorites.value.persist(it)
                    found = true
                    break
                }
            }
        }
        if (shelfHistory.value.size > 0) {
            for (it in shelfHistory.value) {
                if (it.arcid == arcid) {
                    it.isnew = isNew
                    let _ = shelfHistory.value.persist(it)
                    found = true
                    break
                }
            }
        }
        if (relatedItems.value.size > 0) {
            for (it in relatedItems.value) {
                if (it.arcid == arcid) {
                    it.isnew = isNew
                    let _ = relatedItems.value.persist(it)
                    found = true
                    break
                }
            }
        }
        match (meta.value) {
            case Some(m) =>
                if (m.arcid == arcid) {
                    m.isnew = isNew
                    meta.value = Some(m)
                    found = true
                }
            case None => ()
        }
        if (found) {
            items.value = items.value
            browseRows.value = browseRows.value
            tankMembers.value = tankMembers.value
            shelfFavorites.value = shelfFavorites.value
            shelfHistory.value = shelfHistory.value
            relatedItems.value = relatedItems.value
        }
        let a = api ?? return
        let _ = worker.submit(
            "isnew:${arcid}",
            {
                =>
                    a.setIsNew(arcid, isNew)
                    return isNew
            }
        )
    }

    public func beginArchiveDownloadSelection(request: FileDialogRequest, arcid: String): Unit {
        pendingDownloadArcids = ArrayList<String>()
        pendingDownloadArcids.add(arcid)
        pendingDownloadBatch = false
        archiveDownloadDialog.value = Some(request)
    }

    public func beginBatchArchiveDownloadSelection(request: FileDialogRequest, arcids: ArrayList<String>): Unit {
        pendingDownloadArcids = ArrayList<String>()
        for (id in arcids) {
            pendingDownloadArcids.add(id)
        }
        pendingDownloadBatch = true
        archiveDownloadDialog.value = Some(request)
    }

    public func startSourceArchiveDownload(arcid: String): Unit {
        if (!isAdmin.value) {
            showError("source 下载需要管理员权限")
            return
        }
        let ns = sourceNamespace(arcid)
        let remoteId = sourceRemoteId(arcid)
        if (ns.size == 0 || remoteId.size == 0) {
            showError("无效的 source 档案 ID")
            return
        }
        let category = match (selectedUploadCategory()) {
            case Some(value) => value
            case None =>
                openUploadDrawer()
                uploadTabIndex.value = 1
                toaster.show("请先在下载抽屉选择入库分类，再重试 source 下载", kind: ToastKind.Info)
                return
        }
        let _ = worker.submit(
            "source-download:${arcid}",
            {
                =>
                    let a = api ?? throw Exception("尚未连接服务器")
                    a.downloadSourceArchive(ns, remoteId, category.id)
                    return arcid
            }
        )
    }

    private func pollArchiveDownloadDialog(): Unit {
        match (archiveDownloadDialog.value) {
            case Some(request) => match (request.result()) {
                case FileDialogResult.FileDialogPending => ()
                case FileDialogResult.FileDialogCanceled =>
                    archiveDownloadDialog.value = None<FileDialogRequest>
                    pendingDownloadArcids = ArrayList<String>()
                case FileDialogResult.FileDialogFailed(message) =>
                    archiveDownloadDialog.value = None<FileDialogRequest>
                    pendingDownloadArcids = ArrayList<String>()
                    showError(if (message.size > 0) {
                        "打开保存位置失败：${message}"
                    } else {
                        "打开保存位置失败"
                    })
                case FileDialogResult.FileDialogSelected(paths, _) =>
                    archiveDownloadDialog.value = None<FileDialogRequest>
                    if (paths.size == 0 || pendingDownloadArcids.size == 0) {
                        pendingDownloadArcids = ArrayList<String>()
                        return
                    }
                    let target = paths[0]
                    let ids = pendingDownloadArcids
                    let batch = pendingDownloadBatch
                    pendingDownloadArcids = ArrayList<String>()
                    let _ = worker.submitDownload(
                        if (batch) {
                            "archive-download:batch"
                        } else {
                            "archive-download:${ids[0]}"
                        },
                        {
                            =>
                                let a = api ?? throw Exception("尚未连接服务器")
                                var ok: Int64 = 0
                                for (id in ids) {
                                    try {
                                        if (batch) {
                                            let _ = a.downloadArchiveToFolder(id, target)
                                        } else {
                                            let _ = a.downloadArchiveToPath(id, target)
                                        }
                                        ok += 1
                                    } catch (_: Exception) {}
                                }
                                if (ok == 0) {
                                    throw Exception("下载失败")
                                }
                                return (ok, ids.size, target)
                        }
                    )
            }
            case None => ()
        }
    }

    public func batchSetIsNew(arcids: ArrayList<String>, isNew: Bool): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "batch.isnew",
            {
                =>
                    var ok: Int64 = 0
                    for (id in arcids) {
                        try {
                            a.setIsNew(id, isNew);
                            ok += 1
                        } catch (_: Exception) {}
                    }
                    return (isNew, ok, arcids.size)
            }
        )
    }

    // 批量编辑（对齐 Web BatchEditDialog / useHomeSelection.applyBatchEdit）：
    // 按 scope 选择档案/合集；标题前后缀、简介追加/替换/清空、标签增删、可选元数据插件。
    // 逐条读取现有元数据后合并写回（服务端 patch 语义为省略字段保持原值，这里显式回写
    // 现有资产槽位避免丢失封面/背景/logo）。单条失败不打断整批，返回成功/总数。
    public func applyBatchEdit(arcids: ArrayList<String>, tankIds: ArrayList<String>, req: BatchEditRequest): Unit {
        if (batchEditApplying.value) {
            return
        }
        if (!req.updateTitle && !req.updateSummary && !req.updateTags && !req.runMetadataPlugin) {
            showError("请至少选择一个修改字段")
            return
        }
        let pluginNs = req.metadataPluginNamespace.trimAscii()
        if (req.runMetadataPlugin && pluginNs.size == 0) {
            showError("请选择元数据插件")
            return
        }
        let applyToArchives = req.scope != "tankoubon"
        let applyToTanks = req.scope != "archive"
        let archives: ArrayList<String> = if (applyToArchives) {
            arcids
        } else {
            ArrayList<String>()
        }
        let tanks: ArrayList<String> = if (applyToTanks) {
            tankIds
        } else {
            ArrayList<String>()
        }
        if (archives.size == 0 && tanks.size == 0) {
            return
        }
        let a = api ?? return
        batchEditApplying.value = true
        let _ = worker.submit(
            "batch.edit",
            {
                =>
                    var ok: Int64 = 0
                    var total: Int64 = 0
                    for (id in archives) {
                        total += 1
                        var success = true
                        if (req.updateTitle || req.updateSummary || req.updateTags) {
                            try {
                                let meta = a.metadata(id)
                                let title = if (req.updateTitle) {
                                    batchEditNextTitle(meta.title, req.titlePrefix, req.titleSuffix)
                                } else {
                                    meta.title
                                }
                                let desc = if (req.updateSummary) {
                                    batchEditNextSummary(meta.description, req.summaryMode, req.summaryValue)
                                } else {
                                    meta.description
                                }
                                let tags = if (req.updateTags) {
                                    batchEditMergeTags(meta.tags, req.tagsAdd, req.tagsRemove)
                                } else {
                                    meta.tags
                                }
                                let joined = String.join(tags.toArray(), delimiter: ",")
                                a.updateArchiveMetadata(id,
                                    metadataRootBodyFull(title, desc, joined, "", meta.coverAssetId,
                                        meta.backdropAssetId, meta.clearlogoAssetId))
                            } catch (_: Exception) {
                                success = false
                            }
                        }
                        if (success && req.runMetadataPlugin) {
                            try {
                                let _ = a.runMetadataPlugin("archive", id, pluginNs, req.metadataPluginParam)
                            } catch (_: Exception) {
                                success = false
                            }
                        }
                        if (success) {
                            ok += 1
                        }
                    }
                    for (id in tanks) {
                        total += 1
                        var success = true
                        if (req.updateTitle || req.updateSummary || req.updateTags) {
                            try {
                                let info = a.getTankoubon(id)
                                let title = if (req.updateTitle) {
                                    batchEditNextTitle(info.name, req.titlePrefix, req.titleSuffix)
                                } else {
                                    info.name
                                }
                                let desc = if (req.updateSummary) {
                                    batchEditNextSummary(info.description, req.summaryMode, req.summaryValue)
                                } else {
                                    info.description
                                }
                                let tags = if (req.updateTags) {
                                    batchEditMergeTags(info.tags, req.tagsAdd, req.tagsRemove)
                                } else {
                                    info.tags
                                }
                                let joined = String.join(tags.toArray(), delimiter: ",")
                                a.updateTankoubonMetadata(id,
                                    metadataRootBodyFull(title, desc, joined, "", info.coverAssetId,
                                        info.backdropAssetId, info.clearlogoAssetId))
                            } catch (_: Exception) {
                                success = false
                            }
                        }
                        if (success && req.runMetadataPlugin) {
                            try {
                                let _ = a.runMetadataPlugin("tankoubon", id, pluginNs, req.metadataPluginParam)
                            } catch (_: Exception) {
                                success = false
                            }
                        }
                        if (success) {
                            ok += 1
                        }
                    }
                    return (ok, total)
            }
        )
    }

    public func searchExactTag(displayTag: String): Unit {
        let display = displayTag.trimAscii()
        if (display.size == 0) {
            return
        }
        var canonical = display
        let translations = detailTagTranslations.value
        for (i in 0..translations.size) {
            match (translations.entryAt(i)) {
                case Some((raw, translated)) =>
                    let expected = match (raw.indexOf(":")) {
                        case Some(j) => "${raw[0..j]}:${translated}"
                        case None => translated
                    }
                    if (expected == display) {
                        canonical = raw
                        break
                    }
                case None => ()
            }
        }
        searchText.value = if (canonical.endsWith("$")) {
            canonical
        } else {
            "${canonical}$"
        }
        submitFilter()
        navigate(Page.Library)
    }

    public func trackRecommendation(scene: String, seedType: String, seedId: String, itemType: String, itemId: String,
        interaction: String): Unit {
        let a = api ?? return
        let task = "recommendation:${scene}:${interaction}:${itemType}:${itemId}"
        let _ = worker.submit(
            task,
            {
                =>
                    a.recordRecommendationInteraction(scene, seedType, seedId, itemType, itemId, interaction)
                    return itemId
            }
        )
    }

    public func openRecommendedArchive(scene: String, seedType: String, seedId: String, arcid: String): Unit {
        trackRecommendation(scene, seedType, seedId, "archive", arcid, "click")
        openDetail(arcid)
        recommendedArchiveOriginScene = scene
        recommendedArchiveOriginSeedType = seedType
        recommendedArchiveOriginSeedId = seedId
        recommendedArchiveOriginId = arcid
    }

    public func openRecommendedTank(scene: String, seedType: String, seedId: String, tankid: String): Unit {
        trackRecommendation(scene, seedType, seedId, "tankoubon", tankid, "click")
        openTank(tankid)
    }

    // ---- 多选操作 ----

    // 长按/右键首项进入选择模式并选中该项。
    public func enterSelection(id: String): Unit {
        selectionMode.value = true
        selectedIds.value.add(id)
        selectedIds.value = selectedIds.value
    }

    // 选择模式下点选：切换选中态（空选不自动退出，退出由 exitSelection 显式控制）。
    public func toggleSelected(id: String): Unit {
        if (selectedIds.value.contains(id)) {
            selectedIds.value.remove(id)
        } else {
            selectedIds.value.add(id)
        }
        selectedIds.value = selectedIds.value
    }

    public func clearSelection(): Unit {
        selectedIds.value.clear()
        selectedIds.value = selectedIds.value
    }

    public func exitSelection(): Unit {
        clearSelection()
        selectionMode.value = false
    }

    public func isSelected(id: String): Bool {
        selectedIds.value.contains(id)
    }

    public func selectedCount(): Int64 {
        selectedIds.value.size
    }

    // ---- 详情页/批量动作 ----

    // 删除档案：成功后 toast、若仍在该档案详情页则退回书库，并刷新列表（dispatch 处理）。
    public func deleteArchive(arcid: String): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "deletearchive:${arcid}",
            {
                =>
                    a.deleteArchive(arcid)
                    return arcid
            }
        )
    }

    // 卡片右键菜单删除：请求确认（弹窗在应用外壳渲染），确认后按类型调用删除接口。
    public func requestCardDelete(kind: String, id: String, title: String): Unit {
        cardDeleteKind.value = kind
        cardDeleteId.value = id
        cardDeleteTitle.value = title
        cardDeleteOpen.value = true
    }

    public func confirmCardDelete(): Unit {
        let kind = cardDeleteKind.value
        let id = cardDeleteId.value
        cardDeleteOpen.value = false
        if (id.size == 0) {
            return
        }
        if (kind == "tank") {
            deleteCurrentTank(id)
        } else {
            deleteArchive(id)
        }
    }

    // 删除合集：成功后 toast、若仍在该合集详情页则退回书库，并刷新列表（dispatch 处理）。
    public func deleteCurrentTank(id: String): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "deletetank:${id}",
            {
                =>
                    a.deleteTankoubon(id)
                    return id
            }
        )
    }

    // 合集详情页收藏切换：复用 setTankFavorite，乐观更新详情页数据的 isfavorite
    // （卡片场景见 toggleTankFavoriteOnCard；失败由 handleError 统一 toast）。
    public func setTankFavoriteOnDetail(id: String, fav: Bool): Unit {
        match (tank.value) {
            case Some(t) =>
                if (t.id == id) {
                    t.isfavorite = fav
                    tank.value = Some(t)
                }
            case None => ()
        }
        let a = api ?? return
        let _ = worker.submit(
            "tank-favorite:${id}",
            {
                =>
                    a.setTankFavorite(id, fav)
                    return fav
            }
        )
    }

    // 批量加入合集：逐个 addTankMember，单条失败不打断批量，
    // 完成后 toast 成功/总数并刷新合集详情成员列表与书库（dispatch 处理）。
    public func addArchivesToTank(tankId: String, arcids: ArrayList<String>): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "tankadd:${tankId}",
            {
                =>
                    var ok: Int64 = 0
                    for (arcid in arcids) {
                        try {
                            a.addTankMember(tankId, arcid)
                            ok += 1
                        } catch (_: Exception) {
                            // 单条失败跳过，结果按 成功/总数 汇报
                        }
                    }
                    return (ok, arcids.size)
            }
        )
    }

    // 新建合集并批量加入：createTankoubon 后逐个 addTankMember。
    public func createTankAndAdd(name: String, arcids: ArrayList<String>): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "tankcreate:${name}",
            {
                =>
                    let tankId = a.createTankoubon(name)
                    var ok: Int64 = 0
                    for (arcid in arcids) {
                        try {
                            a.addTankMember(tankId, arcid)
                            ok += 1
                        } catch (_: Exception) {
                            // 单条失败跳过，结果按 成功/总数 汇报
                        }
                    }
                    return (ok, arcids.size)
            }
        )
    }

    // 批量移出合集：逐个 removeTankMember，完成后刷新合集详情（dispatch 处理）。
    public func removeTankMembers(tankId: String, arcids: ArrayList<String>): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "tankremove:${tankId}",
            {
                =>
                    var ok: Int64 = 0
                    for (arcid in arcids) {
                        try {
                            a.removeTankMember(tankId, arcid)
                            ok += 1
                        } catch (_: Exception) {
                            // 单条失败跳过，结果按 成功/总数 汇报
                        }
                    }
                    return (ok, arcids.size)
            }
        )
    }

    // 批量删除：档案与合集按 id 分两列传入（UI 层按 isTankItem 拆分 selectedIds），
    // 逐个删除；完成后 toast 成功/总数、刷新书库并退出选择模式（dispatch 处理）。
    public func batchDelete(arcids: ArrayList<String>, tankIds: ArrayList<String>): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "batch.delete",
            {
                =>
                    var ok: Int64 = 0
                    for (arcid in arcids) {
                        try {
                            a.deleteArchive(arcid)
                            ok += 1
                        } catch (_: Exception) {
                        }
                    }
                    for (tankId in tankIds) {
                        try {
                            a.deleteTankoubon(tankId)
                            ok += 1
                        } catch (_: Exception) {
                        }
                    }
                    return (ok, arcids.size + tankIds.size)
            }
        )
    }

    // 批量收藏/取消收藏：档案走 setFavorite、合集走 setTankFavorite；完成后 toast + 刷新。
    public func batchFavorite(arcids: ArrayList<String>, tankIds: ArrayList<String>, fav: Bool): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "batch.favorite",
            {
                =>
                    var ok: Int64 = 0
                    for (arcid in arcids) {
                        try {
                            a.setFavorite(arcid, fav)
                            ok += 1
                        } catch (_: Exception) {
                        }
                    }
                    for (tankId in tankIds) {
                        try {
                            a.setTankFavorite(tankId, fav)
                            ok += 1
                        } catch (_: Exception) {
                        }
                    }
                    return (fav, ok, arcids.size + tankIds.size)
            }
        )
    }

    // ---- 主题 ----

    // 构建期主题判定：视图构建时拿不到 ctx.theme（绘制期上下文），需要铺底/描边色时
    // 用本判定在 palette.cj 的明/暗常量间二选一（settings.theme 由 setTheme 即时更新并触发重绘）。
    public func isLight(): Bool {
        match (getVariable("LANLU_FORCE_THEME")) {
            case Some(v) =>
                if (v == "light") {
                    return true
                } else if (v == "dark") {
                    return false
                }
            case None => ()
        }
        settings.theme == "light"
    }

    // 主题应用回调由 main.cj 注入：lanluThemeDark/Light 与 DesktopApp 都在 root 包，
    // app 包直接引用会成环，故以 (String) -> Unit 回调桥接（参数 "dark"|"light"）。
    public var themeChangeHandler: ?(String) -> Unit = None

    // ── 主题涟漪动画状态 ──
    // 点击切换主题时不立即应用，而是经 ThemeRipple 组件播放扩展圆动画，
    // 动画覆盖全窗口后再执行实际切换（网页 Material 涟漪式明暗切换）。
    public var themeRipplePending: Bool = false
    public var themeRippleTarget: String = ""
    // 触发点使用窗口逻辑坐标；负值表示没有指针来源（例如设置页分段切换），
    // ThemeRipple 会回落到窗口中心。
    public var themeRippleX: Float32 = -1.0
    public var themeRippleY: Float32 = -1.0
    public var themeToggleX: Float32 = -1.0
    public var themeToggleY: Float32 = -1.0

    // 切换主题：不再即切即生效，改为设置待处理标记，由 ThemeRipple 组件
    // 播放涟漪动画并在完成时回调 applyPendingTheme 落盘并应用新主题。
    public func setTheme(mode: String): Unit {
        setThemeAt(mode, -1.0, -1.0)
    }

    // 标题栏主题按钮把实际点击点传进来，使扩散圆与参考页一样从按钮处揭开。
    public func setThemeAt(mode: String, x: Float32, y: Float32): Unit {
        requestTheme(mode, x, y, -1.0, -1.0)
    }

    // 主题按钮同时提供实际点击点（涟漪圆心）与按钮中心（图标形变中心）。
    public func setThemeFromToggle(mode: String, x: Float32, y: Float32, toggleX: Float32, toggleY: Float32): Unit {
        requestTheme(mode, x, y, toggleX, toggleY)
    }

    private func requestTheme(mode: String, x: Float32, y: Float32, toggleX: Float32, toggleY: Float32): Unit {
        if (mode != "dark" && mode != "light") {
            return
        }
        // 动画期间拒绝第二次切换，避免待处理目标和正在绘制的目标互相覆盖。
        if (mode == settings.theme || themeRipplePending || themeRippleTarget.size > 0) {
            return
        }
        themeRippleTarget = mode
        themeRippleX = x
        themeRippleY = y
        themeToggleX = toggleX
        themeToggleY = toggleY
        themeRipplePending = true
    }

    private var themePersistPending: Bool = false

    // 主题切换的设置落盘：动画结束时调用；无待落盘时为空操作。
    public func flushPendingThemePersist(): Unit {
        if (themePersistPending) {
            themePersistPending = false
            persistSettings(settings)
        }
    }

    // 主题切换首帧调用：更新内存设置、经注入回调应用到 DesktopApp（落盘推迟到动画结束）。
    public func applyPendingTheme(): Unit {
        if (themeRippleTarget.size == 0) {
            return
        }
        settings.theme = themeRippleTarget
        // 落盘由 ThemeRipple 在动画结束时调用 flushPendingThemePersist（避开切换首帧）。
        themePersistPending = true
        // html 阅读纸面同步新主题（活动会话立即重渲染，下一帧取新帧）。
        htmlPage.setThemeCss(
            htmlThemeCss(themeRippleTarget == "light", fontSize: reader.htmlFontSize, margin: reader.htmlMargin,
                doublePage: reader.doublePage))
        if (let Some(h) <- themeChangeHandler) {
            h(themeRippleTarget)
        }
        themeRippleTarget = ""
        themeRippleX = -1.0
        themeRippleY = -1.0
        themeToggleX = -1.0
        themeToggleY = -1.0
    }

    // 设置界面字体（需重启生效）。
    public func setFontPath(path: String): Unit {
        settings.fontPath = path
        persistSettings(settings)
        toaster.show(t("appearance.fontRestart"), kind: ToastKind.Info)
    }

    /** Translates one application message using the current effective language. */
    public func t(key: String, params!: Array<(String, String)> = []): String {
        localizer.text(language.value, key, params: params)
    }

    public func effectiveLanguageName(): String {
        t("language.name.${language.value}")
    }

    /** Applies and persists a display-language preference without restarting the application. */
    public func setLanguagePreference(preference: String): Unit {
        let normalized = normalizeLanguagePreference(preference)
        let next = resolveLanguage(normalized)
        if (settings.languagePreference == normalized && language.value == next) {
            return
        }
        settings.languagePreference = normalized
        language.value = next
        persistSettings(settings)
        autocompleteSuggestions.value = ArrayList<TagSuggestion>()
        autocompleteVisible.value = false
        autocompleteRequestId++
        for (row in browseRows.value) {
            if (row.key == "resume") {
                row.title = t("library.resume")
            } else if (row.key == "random") {
                row.title = t("library.random")
            }
        }
        browseRows.value = browseRows.value
        refreshLocalizedData()
        toaster.show(t("language.changed", params: [("language", effectiveLanguageName())]), kind: ToastKind.Success)
    }

    private func refreshLocalizedData(): Unit {
        match (page.value) {
            case Page.Library => refreshLibrary()
            case Page.Shelf => refreshShelf()
            case Page.Detail(arcid) => refreshDetailLocalized(arcid)
            case Page.Tank(tankid) => refreshTankDetail(tankid)
            case Page.Reader(arcid, _) => refreshMeta(arcid)
            case _ => ()
        }
    }

    // ---- 设置页 ----

    // 拉取服务器信息（结果经 dispatch 的 "info" 分支写入 serverInfo）。
    public func loadServerInfo(): Unit {
        let a = api ?? return
        let _ = worker.submit("info", {=> a.info()})
    }

    // 同步读磁盘缓存总量刷新展示（设置页进场与清理后调用）。
    public func refreshCacheInfo(): Unit {
        let bytes = cache().totalBytes()
        cacheInfo.value = t("cache.size", params: [("size", "${bytes / 1048576}")])
    }

    // 诊断页离线缓存概览：RocksDB 扫描放工作线程，完成后回填 State。
    public func loadDiagnostics(): Unit {
        diagnosticsLoading.value = true
        let _ = worker.submit(
            "diag.offline",
            {
                =>
                    match (offlineCache) {
                        case Some(c) =>
                            let d = c.diagnostics()
                            "schema 版本 ${d.schemaVersion} · 响应缓存 ${d.respCount} · 进度缓存 ${d.progressCount} · 离线资源 ${d.objectCount}"
                        case None => "未启用（当前仅使用在线请求缓存）"
                    }
            }
        )
    }

    // 清图片缓存：磁盘目录 + cui 纹理缓存（路径纹理 + 像素纹理）+ imageStates 三处一起复位。
    // 注意命名：cui 有全局 clearImageCache()（路径纹理缓存），model 方法起名 clearCache 避免遮蔽歧义。
    public func clearCache(): Unit {
        cache().clear()
        subtitleCache().clear()
        clearImageCache() // cui 路径纹理缓存（按文件路径解码的 GPU 纹理）
        clearPixelImages() // cui 像素纹理缓存（含已建纹理与 staged 像素）
        synchronized(imageMutex) {
            imageStates.clear()
        }
        // 联动清理离线响应/进度缓存（当前服务器前缀；跨服务器互不影响）。
        match (offlineCache) {
            case Some(c) => c.clearServer(fnv1a64Hex(activeBaseUrl()))
            case None => ()
        }
        refreshCacheInfo()
        toaster.show(t("cache.cleared"), kind: ToastKind.Success)
    }

    // 封面圆角说明（asset: key 专用）：实现已移至 img 包 roundCoverAlphaNative，在解码
    // 工作线程内直接修改原生 RGBA 内存，不再经 UI dispatch 遍历像素（见 startImageTask）。

    // ---- 每帧泵：把工作线程结果写回 State（UI 线程）----

    /*
     * pump 自带的周期定时器（chrome 自动隐藏 / 自动翻页 / 进度防抖尾巴）中最近一个的
     * 剩余毫秒，供主循环注册定时帧请求（DesktopApp.requestFrameAfter）：循环空转等待时
     * 在最近到期时刻被唤醒，醒后那次迭代正常 pump 触发对应逻辑。时钟基准与 pump 内部
     * 一致（reader.clock），返回的是相对剩余量（已钳制 ≥0），与调用方时基无关。
     * 无活动定时器时返回 None，主循环可无限期等待（输入/worker 唤醒兜底）。
     */
    public func nextPumpTimerMs(): ?Int64 {
        var best: ?Int64 = None
        if (loginAvatarDueMs >= 0) {
            best = earliestTimer(best, loginAvatarDueMs - reader.clock())
        }
        let onReaderPage = match (page.value) {
            case Page.Reader(_, _) => true
            case _ => false
        }
        if (onReaderPage) {
            if (reader.autoHide && reader.chromeVisible) {
                best = earliestTimer(best, reader.lastActivityMs + READER_CHROME_AUTOHIDE_MS - reader.clock())
            }
            if (reader.autoPlay && reader.pageCount > 0) {
                best = earliestTimer(best, lastAutoPlayTurnMs + reader.autoPlayIntervalSec * 1000 - reader.clock())
            }
            best = earliestTimer(best, reader.nextProgressFlushMs())
        }
        best
    }

    private func earliestTimer(current: ?Int64, candidate: ?Int64): ?Int64 {
        match (candidate) {
            case None => current
            case Some(ms) =>
                let clamped = max(Int64(0), ms)
                match (current) {
                    case Some(existing) => Some(min(existing, clamped))
                    case None => Some(clamped)
                }
        }
    }

    public func pump(): Unit {
        reader.tick() // 进度防抖周期驱动：窗口到点补发 pending 尾巴
        pollLoginAvatarDebounce()
        pollUploadFileDialog()
        pollAssetUploadDialog()
        pollTagExportDialog()
        pollTagImportDialog()
        pollArchiveDownloadDialog()
        maybeSweepCache() // 磁盘缓存周期 sweep 判定（#10，判定本身零 I/O）

        // chrome 自动隐藏计时（T13）：autoHide 开且 READER_CHROME_AUTOHIDE_MS 无活动则隐藏
        // 顶栏，仅在阅读页生效（离开阅读器后 reader 状态闲置，不应静默翻转）。
        match (page.value) {
            case Page.Reader(_, _) =>
                if (reader.autoHide && reader.chromeVisible && reader.clock() - reader.lastActivityMs >=
                    READER_CHROME_AUTOHIDE_MS) {
                    reader.toggleChrome()
                }
            case _ => ()
        }
        // 任务记录 SSE 生命周期：离开设置页即停（板块内进入/切筛选由视图侧负责）。
        match (page.value) {
            case Page.Settings => ()
            case _ => stopTaskStream()
        }
        // 自动播放驱动（对齐 frontend useReaderAutoPlay）：每 intervalSec 秒前进一个
        // spread；翻到末 spread 无法前进时自动停（到底自动停）并提示。计时基准
        // reader.clock（与进度防抖 tick 同惯例）；webtoon 本实现是分页的，同样步进。
        // 仅在阅读页生效（离开阅读器后 reader 状态闲置，与 chrome 自动隐藏同约束）。
        let onReaderPage = match (page.value) {
            case Page.Reader(_, _) => true
            case _ => false
        }
        if (onReaderPage && reader.autoPlay && reader.pageCount > 0) {
            if (reader.clock() - lastAutoPlayTurnMs >= reader.autoPlayIntervalSec * 1000) {
                let before = reader.index
                readerTurnPage(true)
                lastAutoPlayTurnMs = reader.clock()
                if (reader.index == before) {
                    reader.setAutoPlay(false)
                    readerVersion.value += 1
                    toaster.show("已自动翻页到末页", kind: ToastKind.Info)
                }
            }
        }
        // chrome 可见性镜像：超时隐藏/open 复位等非视图路径的变更经 readerVersion 广播。
        if (reader.chromeVisible != lastChromeSync) {
            lastChromeSync = reader.chromeVisible
            readerVersion.value += 1
        }
        // 媒体生命周期只跟当前 spread 走；点击 dock lane 不进入这条链。
        let spreadLane = reader.spreadMediaLane()
        if (!spreadLane.equals(lastLane)) {
            lastLane = spreadLane
            syncPlaybackToLane(lastLane)
            readerVersion.value += 1
        }
        // html 页生命周期同媒体：翻离/离开阅读器即关会话（framebuffer 归还）；
        // 进入 html 页 open 标称视口，舞台首帧经 ensureViewport 校正为真实物理像素。
        let htmlIdx: Int64 = if (onReaderPage) {
            match (reader.spreadHtmlPage()) {
                case Some(i) => i
                case None => -1
            }
        } else {
            -1
        }
        if (htmlIdx != lastHtmlPageIdx) {
            lastHtmlPageIdx = htmlIdx
            if (htmlIdx < 0) {
                htmlPage.close()
            } else {
                match (reader.pageAt(htmlIdx)) {
                    case Some(p) =>
                        let arc = reader.arcidOfReal(htmlIdx)
                        let path = if (p.sourcePath.size > 0) {
                            p.sourcePath
                        } else {
                            p.id
                        }
                        htmlPage.open(arc, path, 1280, 800, 1.0)
                    case None => ()
                }
            }
            readerVersion.value += 1
        }
        // 离线回退通知轮询：worker 置位后在此（UI 线程）toast。
        pollOfflineNotice()
        let pumpT0 = MonoTime.now()
        let results = worker.drain()
        for (r in results) {
            if (r.tag.size > 0 && r.tag != language.value) {
                if (r.name.startsWith("row:")) {
                    onRowTaskFinished()
                }
                continue
            }
            if (r.error.size > 0) {
                handleError(r);
                continue
            }
            let dispatchT0 = MonoTime.now()
            if (r.name.startsWith("img:") || r.name.startsWith("imgdl:")) {
                imgDiag("[img] result name=${r.name} err=${r.error.size}")
            }
            dispatch(r)
            // LANLU_PERF 打点：按结果名前缀分桶的 dispatch 成本（定位 pump p99 尖刺归属：
            // 图片类 img:/imgdl:、章节文件 files:、行/分类/会话/元数据各自独立桶，其余归 other）。
            if (SubtitlePerf.enabled()) {
                SubtitlePerf.sampleUs(pumpDispatchBucket(r.name), (MonoTime.now() - dispatchT0).toMicroseconds())
            }
        }
        // LANLU_PERF 打点：有结果时的 drain+dispatch UI 线程成本；并驱动 5s 滚动汇总。
        if (SubtitlePerf.enabled()) {
            if (results.size > 0) {
                SubtitlePerf.sampleUs("pump_dispatch_us", (MonoTime.now() - pumpT0).toMicroseconds())
            }
            perfFlushTick()
        }
    }

    // pump 分桶：img:/imgdl: 归图片，files: 归章节文件；other 再细分——静态分析表明
    // row:/categories 的 dispatch 只是字段/State 赋值（无观察者、无 I/O），me 多一次
    // leading 落盘（saveSettings 即时写契约），meta: 含 syncSearchItemFromMeta 的热窗
    // 更新加规范实体直查直写（已消除全视图 RocksDB 扫描）；剩余杂项仍归 pump_other_us。
    private func pumpDispatchBucket(name: String): String {
        if (name.startsWith("img:") || name.startsWith("imgdl:")) {
            return "pump_img_us"
        }
        if (name.startsWith("files:")) {
            return "pump_files_us"
        }
        if (name.startsWith("row:")) {
            return "pump_row_us"
        }
        if (name == "categories") {
            return "pump_categories_us"
        }
        if (name == "me") {
            return "pump_me_us"
        }
        if (name.startsWith("meta:")) {
            return "pump_meta_us"
        }
        "pump_other_us"
    }

    private func handleError(r: ApiResult): Unit {
        if (r.name == "batch.edit") {
            batchEditApplying.value = false
        }
        // 二次认证：弹窗内联展示错误（验证码/密码错误不触发全局登出）。
        if (r.name == "stepup.options") {
            stepUpLoading.value = false
            stepUpError.value = r.error
            if (r.status == 401) {
                logout()
            }
            return
        }
        if (r.name == "stepup.verify") {
            stepUpSubmitting.value = false
            stepUpError.value = r.error
            // 二次认证 401 通常是密码/验证码错误（仅弹窗内联提示）；
            // 仅当服务端明确是会话失效时才退出登录。
            if (r.status == 401 && r.error.contains("失效")) {
                logout()
            }
            return
        }
        if (r.name == "act.totp.start" || r.name == "act.totp.confirm") {
            showError(r.error)
            return
        }
        // 服务端要求二次认证（step-up 未授权）：提示先完成身份确认，不清会话。
        if (r.status == 428) {
            showError("该操作需要二次身份验证，请重新操作并完成身份验证")
            return
        }
        // 助手状态查询失败按不可用处理（不触发全局登出/提示）。
        if (r.name == "assistant.status") {
            assistantStatus.value = AssistantStatus()
            assistantOpen.value = false
            return
        }
        // 书架两路错误在页面内联呈现；普通网络失败不再叠一层 toast。
        if (r.name == "shelf:favorites" || r.name == "shelf:history") {
            if (r.name == "shelf:favorites") {
                shelfFavoritesLoading.value = false
                shelfFavoritesFailed.value = true
            } else {
                shelfHistoryLoading.value = false
                shelfHistoryFailed.value = true
            }
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
                showError(r.error)
            }
            return
        }
        if (r.name.startsWith("upload:")) {
            let id = r.name.removePrefix("upload:")
            match (findUpload(id)) {
                case Some(item) =>
                    item.status = "error"
                    item.message = if (r.error.size > 0) {
                        r.error
                    } else {
                        "上传失败"
                    }
                    uploadFiles.value = uploadFiles.value
                case None => ()
            }
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name.startsWith("download:")) {
            let id = r.name.removePrefix("download:")
            match (findDownload(id)) {
                case Some(item) =>
                    item.status = "error"
                    item.message = if (r.error.size > 0) {
                        r.error
                    } else {
                        "下载失败"
                    }
                    downloadTasks.value = downloadTasks.value
                case None => ()
            }
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        // 自动补全是辅助能力：普通网络失败静默收起，会话失效仍走全局登出。
        if (r.name.startsWith("autocomplete:")) {
            if (r.name == autocompleteTaskName) {
                autocompleteLoading.value = false
                autocompleteSuggestions.value = ArrayList<TagSuggestion>()
                autocompleteVisible.value = false
            }
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
                showError(r.error)
            }
            return
        }
        // 图片下载阶段失败：置 error 态并补发队列（与 img: 解码失败同款处理）。
        // 下载阶段成功的中间结果在 dispatch 中静默忽略。
        if (r.name.startsWith("imgdl:")) {
            finishImageTask()
            // 不 toast 但留 stderr 痕迹：Windows 上批量封面失败类故障（如缺解码器）
            // 全靠这条日志定位（与 [boot]/[win] 诊断风格一致）。
            eprintln("[img] download failed ${r.name}: ${r.error}")
            imgDiag("[img] download failed ${r.name}: ${r.error}")
            imageState(r.name.removePrefix("imgdl:")).value = "error"
            return
        }
        // 图片任务失败不 toast，只置 error 态并补发队列。
        if (r.name.startsWith("img:")) {
            finishImageTask()
            eprintln("[img] decode failed ${r.name}: ${r.error}")
            imgDiag("[img] decode failed ${r.name}: ${r.error}")
            imageState(r.name.removePrefix("img:")).value = "error"
            return
        }
        if (r.name == "sweep" || r.name == "progress") {
            return // 后台维护类任务失败不打扰用户
        }
        // backdrop 解码失败静默（不 toast，不阻塞页面），backdrop 区域回退为纯色渐变。
        if (r.name.startsWith("backdrop:")) {
            if (r.name.startsWith("backdrop:audio:")) {
                imageState(r.name).value = "error"
            }
            return
        }
        // 续读解析/拼接失败：结束页落「没有下一档案」态（不 toast，阅读器内联展示）。
        if (r.name == "next.resolve" || r.name.startsWith("next.files")) {
            appendInFlight = false
            reader.appendNextFailed("没有下一档案了")
            readerVersion.value += 1
            return
        }
        // html 取字节失败：阅读器内联错误态（可点击重试），不 toast；
        // 与图片管线同惯例，401 不做全局 logout。htmlres 须先于 html 匹配。
        if (r.name.startsWith("htmlres:")) {
            htmlPage.resourceFailed(r.name.removePrefix("htmlres:"), "")
            return
        }
        if (r.name.startsWith("html:")) {
            htmlPage.htmlFailed(r.name.removePrefix("html:"), r.error)
            readerVersion.value += 1
            return
        }
        // 媒体下载失败：回填 PlaybackModel error 态（阅读器内联展示），不 toast；
        // 401 不做全局 logout——阅读器内图片管线同样不因此踢出会话，保持一致。
        if (r.name.startsWith("playback:")) {
            playback.onFailed(r.name.removePrefix("playback:"), r.error)
            readerVersion.value += 1
            return
        }
        if (r.name.startsWith("lyrics:")) {
            return
        }
        if (r.name == "diag.offline") {
            diagnosticsLoading.value = false
            diagnosticsOffline.value = "读取失败：${r.error}"
            return
        }
        if (r.name == "tags.export" || r.name == "tags.import") {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name.startsWith("asset.upload:")) {
            assetUploading.value = false
            metadataAssetUploading.value = false
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name == "plugin.catalog") {
            pluginCatalogLoading.value = false
            pluginCatalogError.value = r.error
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name.startsWith("plugin.config:")) {
            pluginConfigLoading.value = false
            let ns = r.name.removePrefix("plugin.config:")
            if (ns == pluginConfigNs.value) {
                pluginConfigError.value = r.error
            }
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("plugin.check")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name.startsWith("editsave:")) {
            metadataEditorSaving.value = false
            showError(r.error)
            return
        }
        if (r.name.startsWith("metadata-plugin:")) {
            metadataPluginRunning.value = false
            showError(r.error)
            return
        }
        if (r.name.startsWith("meta:")) {
            let arcid = r.name.removePrefix("meta:")
            let current = match (page.value) {
                case Page.Detail(cur) => arcid == cur
                case Page.Reader(cur, _) => arcid == cur
                case _ => false
            }
            if (!current) {
                if (r.error.contains("失效") || r.error.contains("401")) {
                    logout()
                }
                return
            }
            if (detailMetaFromSnapshot && meta.value.isSome()) {
                if (r.error.contains("失效") || r.error.contains("401")) {
                    logout()
                }
                return
            }
            detailLoadState.value = "error"
            detailLoadError.value = r.error
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("tankmeta:")) {
            let tankid = r.name.removePrefix("tankmeta:")
            let current = match (page.value) {
                case Page.Tank(cur) => tankid == cur
                case _ => false
            }
            if (!current) {
                if (r.error.contains("失效") || r.error.contains("401")) {
                    logout()
                }
                return
            }
            tankLoadState.value = "error"
            tankLoadError.value = r.error
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("dfiles:")) {
            detailPagesState.value = "error"
            detailPagesError.value = r.error
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("tankmembers:")) {
            tankMembersState.value = "error"
            tankMembersError.value = r.error
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("tagtranslations:")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("recommendation:")) {
            return // 推荐反馈不影响主交互，失败静默并允许下次继续上报
        }
        if (r.name.startsWith("archive-download:")) {
            showError(r.error)
            return
        }
        if (r.name == "source:plugins") {
            sourcePluginsLoading.value = false
            sourcePluginsLoaded.value = true
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name.startsWith("source:filters:")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("source:browse:")) {
            let reqId = try {
                Int64.parse(r.name.removePrefix("source:browse:"))
            } catch (_: Exception) {
                -1
            }
            if (reqId == sourceRequestId) {
                sourceLoading.value = false
                sourceItems.value = ArrayList<SourceItem>()
                sourceHasNext.value = false
                sourceError.value = "加载在线源内容失败，请稍后重试"
                showError(r.error)
            }
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name == "source:library:add") {
            sourceSubmitting.value = false
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name == "source:library:remove") {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            showError(r.error)
            return
        }
        if (r.name.startsWith("source:library:")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
            }
            return
        }
        if (r.name.startsWith("source:libget:")) {
            return
        }
        if (r.name.startsWith("source-download:")) {
            showError(r.error)
            return
        }
        // 嵌套档案的辅助元数据加载失败不关闭编辑器：保留搜索条目提供的基础草稿，
        // 页侧栏显示为空即可，避免一次非关键请求失败中断整个编辑流程。
        if (r.name.startsWith("editmeta:") || r.name.startsWith("editfiles:")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
                showError(r.error)
            }
            return
        }
        // 浏览模式行任务失败：不 toast（9 行并发失败会刷屏），行内呈现可点击重试；
        // 401/会话失效仍走全局 logout + 提示。
        if (r.name.startsWith("row:")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
                showError(r.error)
                return
            }
            let key = r.name.removePrefix("row:")
            for (row in browseRows.value) {
                if (row.key == key) {
                    row.loading = false
                    row.failed = true
                }
            }
            browseRows.value = browseRows.value
            onRowTaskFinished() // 失败也算落盘：补发下一批分类行
            return
        }
        // 详情辅助卡片（页面预览/所属合集/相关推荐）失败静默：卡片无数据即隐藏；
        // 401/会话失效仍走全局 logout + 提示（同 row: 分支惯例）。
        if (r.name.startsWith("ptanks:") || r.name.startsWith("related:") || r.name.startsWith("tankrelated:")) {
            if (r.error.contains("失效") || r.error.contains("401")) {
                logout()
                showError(r.error)
            }
            return
        }
        if (r.name == "testconn") {
            testConnResult.value = r.error
            return
        }
        // 在线探测失败：只落 offline 状态，不 toast 不打扰。
        if (r.name.startsWith("probe:")) {
            probeState(r.name.removePrefix("probe:")).value = "offline"
            return
        }
        // 静默恢复会话失败（含 401）：清掉已存 token 停留登录页，不 toast 不打扰。
        if (r.name == "me") {
            match (selectedProfile()) {
                case Some(p) => p.token = ""
                case None => ()
            }
            match (settings.activeProfile()) {
                case Some(p) => p.token = ""
                case None => ()
            }
            persistSettings(settings)
            return
        }
        // TOTP 验证失败（401=验证码错误）：不 logout（本就未登录），内联错误条展示。
        if (r.name == "login-totp") {
            loading.value = false
            loginError.value = r.error
            return
        }
        // 登录失败（凭据错误/无法连接等）：内联错误条展示，不 toast。
        if (r.name == "login") {
            loading.value = false
            loginError.value = r.error
            return
        }
        if (r.name == "login") {
            loading.value = false
        }
        if (r.name == "search") {
            loading.value = false
        }
        // 登录任务的 401 是“用户名或密码错误”而非会话失效，不做 logout（本就未登录）。
        if (r.name != "login" && (r.error.contains("失效") || r.error.contains("401"))) {
            logout()
        }
        showError(r.error)
    }

    private func dispatch(r: ApiResult): Unit {
        let name = r.name
        if (name == "upload.progress") {
            match (r.payload) {
                case Some(payload) =>
                    let (id, stage, progress, message) = (payload as (String, String, Int64, String)).getOrThrow()
                    match (findUpload(id)) {
                        case Some(item) =>
                            item.status = stage
                            item.progress = if (stage == "queued") {
                                0
                            } else {
                                max(item.progress, progress)
                            }
                            if (message.size > 0) {
                                item.message = message
                            }
                            uploadFiles.value = uploadFiles.value
                        case None => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("upload:")) {
            match (r.payload) {
                case Some(payload) =>
                    let (id, result) = (payload as (String, ArchiveUploadResult)).getOrThrow()
                    match (findUpload(id)) {
                        case Some(item) =>
                            if (result.success) {
                                item.status = "success"
                                item.progress = 100
                                item.message = "上传完成"
                                hasCompletedUploads = true
                            } else if (result.fileExists) {
                                item.status = "fileExists"
                                item.message = if (result.error.size > 0) {
                                    result.error
                                } else {
                                    "文件已存在"
                                }
                            } else {
                                item.status = "error"
                                item.message = if (result.error.size > 0) {
                                    result.error
                                } else {
                                    "上传失败"
                                }
                            }
                            uploadFiles.value = uploadFiles.value
                        case None => ()
                    }
                case None => ()
            }
        } else if (name == "download.progress") {
            match (r.payload) {
                case Some(payload) =>
                    let (id, stage, progress, message) = (payload as (String, String, Int64, String)).getOrThrow()
                    match (findDownload(id)) {
                        case Some(item) =>
                            item.status = stage
                            item.progress = if (stage == "queued") {
                                0
                            } else {
                                max(item.progress, progress)
                            }
                            if (message.size > 0) {
                                item.message = message
                            }
                            downloadTasks.value = downloadTasks.value
                        case None => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("download:")) {
            match (r.payload) {
                case Some(payload) =>
                    let (id, result) = (payload as (String, ArchiveUploadResult)).getOrThrow()
                    match (findDownload(id)) {
                        case Some(item) =>
                            if (result.success) {
                                item.status = "success"
                                item.progress = 100
                                item.message = "下载完成，已入库"
                                hasCompletedDownloads = true
                            } else {
                                item.status = "error"
                                item.message = if (result.error.size > 0) {
                                    result.error
                                } else {
                                    "下载失败"
                                }
                            }
                            downloadTasks.value = downloadTasks.value
                        case None => ()
                    }
                case None => ()
            }
        } else if (name == "login" || name == "login-totp") {
            loading.value = false
            match (r.payload) {
                case Some(p) =>
                    let (a, d, sid, cid) = (p as (LanluApi, LoginData, String, String)).getOrThrow()
                    if (cid.size > 0) {
                        // 202 挑战：切 TOTP 表单，等待 verifyTotp 提交。
                        // a 不转交（verifyTotp 另建实例），不 close 会泄漏一个连接池（#31）。
                        a.close()
                        totpChallengeId.value = cid
                    } else {
                        totpChallengeId.value = ""
                        pendingLoginUsername = ""
                        api = a
                        match (settings.profileById(sid)) {
                            case Some(prof) =>
                                prof.token = d.token
                                prof.username = d.username
                                prof.lastUsedAt = nowLabel()
                                settings.activeServerId = sid
                            case None => ()
                        }
                        persistSettings(settings)
                        // 换服登录必须复位图片缓存：缓存目录按 serverUrl 派生，而 imageStates
                        // 的 key（asset:42 等）与服务器无关，不复位会把旧服务器的图误判为
                        // “已加载”，新下载也会落进旧目录；CUI 的路径/像素纹理（含 staged）
                        // 也按同一 key 键控，必须一并释放，否则同 asset id 显示上一台服务器
                        // 的旧图（顺序：先路径纹理、后像素纹理（纹理→staged），见 clearCache）。
                        imageCache = None
                        clearImageCache()
                        clearPixelImages()
                        synchronized(imageMutex) {
                            imageStates.clear()
                        }
                        settings.username = d.username
                        applyAccountIdentity(d)
                        navigate(Page.Library)
                        loadCategories()
                        loadLibraryInitial()
                        loadSourceLibrary()
                        loadAssistantStatus()
                        // 登录成功：服务端已恢复，补报该服务器的离线阅读进度。
                        match (settings.profileById(sid)) {
                            case Some(prof) => flushOfflineProgress(prof)
                            case None => ()
                        }
                    }
                case None => ()
            }
        } else if (name == "testconn") {
            testConnResult.value = "ok"
        } else if (name.startsWith("probe:")) {
            // 探测成功：任务载荷即服务器 id（见 probeServers）。
            match (r.payload) {
                case Some(p) =>
                    let pid = (p as String).getOrThrow()
                    probeState(pid).value = "online"
                    // 服务端已恢复：补报该服务器的离线阅读进度。
                    match (settings.profileById(pid)) {
                        case Some(prof) => flushOfflineProgress(prof)
                        case None => ()
                    }
                case None => ()
            }
        } else if (name == "me") {
            // 静默恢复成功同样视为一次使用：刷新 lastUsedAt 并置 active，
            // 否则"最后使用的服务器"与实际不符（按服务器各存会话语义）。
            match (selectedProfile()) {
                case Some(prof) =>
                    prof.lastUsedAt = nowLabel()
                    settings.activeServerId = prof.id
                    persistSettings(settings)
                case None => ()
            }
            // me() 返回同 LoginData 结构：同步管理员标记与账号资料（头像/ID）。
            match (r.payload) {
                case Some(p) =>
                    let d = (p as LoginData).getOrThrow()
                    applyAccountIdentity(d)
                    if (d.username.size > 0) {
                        settings.username = d.username
                        match (settings.activeProfile()) {
                            case Some(prof) => prof.username = d.username
                            case None => ()
                        }
                    }
                case None => ()
            }
            navigate(Page.Library)
            loadCategories()
            loadLibraryInitial()
            loadSourceLibrary()
            loadAssistantStatus()
            // LANLU_PERF 打点：会话恢复端到端（tryResumeSession→me 到货）。
            if (SubtitlePerf.enabled()) {
                SubtitlePerf.spanEnd("session_resume")
                SubtitlePerf.emit("session_resume_ms", SubtitlePerf.getGauge("session_resume"), "ms")
                // 首批浏览行抓取区间起点（与 session_resume 首尾相接，终点在首个 row: dispatch）。
                SubtitlePerf.spanStart("rows_fetch")
            }
        } else if (name.startsWith("autocomplete:")) {
            match (r.payload) {
                case Some(p) =>
                    let (requestId, queryText, suggestions) = (p as (Int64, String, ArrayList<TagSuggestion>))
                        .getOrThrow()
                    if (requestId == autocompleteRequestId) {
                        autocompleteQuery.value = queryText
                        autocompleteSuggestions.value = suggestions
                        autocompleteLoading.value = false
                        autocompleteVisible.value = suggestions.size > 0
                    }
                case None => ()
            }
        } else if (name == "search") {
            loading.value = false
            match (r.payload) {
                case Some(p) =>
                    let sp = (p as SearchPage).getOrThrow()
                    items.value = sp.items
                    recordsTotal.value = sp.recordsTotal
                    currentPage.value = sp.page
                    if (sp.page == 1 && sourceMergeAllowedForSearch()) {
                        let cid = sourceCategoryIdByCatid(selectedCategoryId())
                        if (cid > 0) {
                            items.value = mergeSourceItems(items.value, sourceArchivesForCategory(cid))
                        }
                    }
                case None => ()
            }
        } else if (name == "shelf:favorites") {
            shelfFavoritesLoading.value = false
            match (r.payload) {
                case Some(p) =>
                    shelfFavorites.value = (p as SearchPage).getOrThrow().items
                    invalidateShelfDerived()
                    shelfFavoritesLoaded = true
                    shelfFavoritesFailed.value = false
                case None => ()
            }
        } else if (name == "shelf:history") {
            shelfHistoryLoading.value = false
            match (r.payload) {
                case Some(p) =>
                    shelfHistory.value = (p as SearchPage).getOrThrow().items
                    invalidateShelfDerived()
                    shelfHistoryLoaded = true
                    shelfHistoryFailed.value = false
                case None => ()
            }
        } else if (name == "set.overview") {
            match (r.payload) {
                case Some(p) =>
                    let (stats, trend, read, fav) = (p as (UserStats, ArrayList<TrendPoint>, SearchItemView, 
                        SearchItemView)).getOrThrow()
                    userStats.value = stats
                    userTrend.value = trend
                    recentRead.value = read
                    recentFav.value = fav
                case None => ()
            }
        } else if (name == "set.cloud") {
            match (r.payload) {
                case Some(p) => tagCloud.value = (p as ArrayList<CloudTag>).getOrThrow()
                case None => ()
            }
        } else if (name == "set.users") {
            match (r.payload) {
                case Some(p) => adminUsers.value = (p as ArrayList<AdminUserItem>).getOrThrow()
                case None => ()
            }
        } else if (name == "set.sys") {
            match (r.payload) {
                case Some(p) => sysSettings.value = (p as ArrayList<SysSetting>).getOrThrow()
                case None => ()
            }
        } else if (name == "set.cats") {
            match (r.payload) {
                case Some(p) => adminCategories.value = (p as ArrayList<AdminCategoryItem>).getOrThrow()
                case None => ()
            }
        } else if (name.startsWith("set.tags")) {
            match (r.payload) {
                case Some(p) => tagPage.value = (p as TagListPage).getOrThrow()
                case None => ()
            }
        } else if (name == "set.tagns") {
            match (r.payload) {
                case Some(p) => tagNs.value = (p as ArrayList<String>).getOrThrow()
                case None => ()
            }
        } else if (name == "set.filters") {
            match (r.payload) {
                case Some(p) => smartFilters.value = (p as ArrayList<SmartFilterItem>).getOrThrow()
                case None => ()
            }
        } else if (name.startsWith("set.tasks.stream:")) {
            // 流式整页推送：仅当结果筛选与当前订阅一致才应用
            //（旧流尾帧/切板块后的残留一律丢弃）。
            let st = name.removePrefix("set.tasks.stream:")
            match (r.payload) {
                case Some(p) =>
                    if (st == taskStreamStatus) {
                        taskPage.value = (p as TaskListPage).getOrThrow()
                    }
                case None => ()
            }
        } else if (name == "set.cron") {
            match (r.payload) {
                case Some(p) =>
                    let (st, tasks) = (p as (CronStatus, ArrayList<CronTask>)).getOrThrow()
                    cronStatus.value = st
                    cronTasks.value = tasks
                case None => ()
            }
        } else if (name == "set.plugins") {
            match (r.payload) {
                case Some(p) => plugins.value = (p as ArrayList<PluginItem>).getOrThrow()
                case None => ()
            }
        } else if (name == "set.security") {
            match (r.payload) {
                case Some(p) =>
                    let (se, tk, pk, tp, perm) = (p as (ArrayList<SessionItem>, ArrayList<TokenItem>, ArrayList<PasskeyItem>, 
                        TotpStatus, ArrayList<TokenPermissionDef>)).getOrThrow()
                    sessions.value = se
                    apiTokens.value = tk
                    passkeys.value = pk
                    totpStatus.value = tp
                    tokenPermissions.value = perm
                case None => ()
            }
        } else if (name == "lib.smartfilters") {
            match (r.payload) {
                case Some(p) =>
                    let all = (p as ArrayList<SmartFilterItem>).getOrThrow()
                    let enabled = ArrayList<SmartFilterItem>()
                    for (f in all) {
                        if (f.enabled) {
                            enabled.add(f)
                        }
                    }
                    publicSmartFilters.value = enabled
                case None => ()
            }
        } else if (name == "stepup.options") {
            stepUpLoading.value = false
            match (r.payload) {
                case Some(p) => stepUpMethods.value = (p as ArrayList<String>).getOrThrow()
                case None => ()
            }
        } else if (name == "stepup.verify") {
            stepUpSubmitting.value = false
            stepUpOpen.value = false
            stepUpError.value = ""
            let kind = stepUpPendingKind.value
            let a1 = stepUpPendingArg1.value
            let a2 = stepUpPendingArg2.value
            let aid = stepUpPendingId.value
            stepUpPendingKind.value = ""
            stepUpPendingArg1.value = ""
            stepUpPendingArg2.value = ""
            stepUpPendingId.value = 0
            if (kind == "change.credentials") {
                actChangeCredentials(a1, a2)
            } else if (kind == "reset.user.password") {
                actResetUserPassword(aid, a1)
            } else if (kind == "totp.regen") {
                actTotpRegenerate(a1)
            } else if (kind == "totp.enroll.start") {
                actTotpEnrollStart(a1)
            } else if (kind == "totp.disable") {
                actTotpDisable()
            } else if (kind == "passkey.revoke") {
                actRevokePasskey(aid)
            }
        } else if (name == "act.totp.start") {
            match (r.payload) {
                case Some(p) =>
                    totpEnrollment.value = Some((p as TotpEnrollment).getOrThrow())
                    totpRecoveryCodes.value = ArrayList<String>()
                    toaster.show("已生成绑定密钥，请录入验证码完成启用", kind: ToastKind.Success)
                case None => ()
            }
        } else if (name == "act.totp.confirm") {
            match (r.payload) {
                case Some(p) =>
                    totpRecoveryCodes.value = (p as ArrayList<String>).getOrThrow()
                    totpEnrollment.value = None
                    toaster.show("双重验证已启用，请妥善保存恢复码", kind: ToastKind.Success)
                    loadAuthSecurity()
                case None => ()
            }
        } else if (name == "act.totp.regen") {
            match (r.payload) {
                case Some(p) =>
                    totpRecoveryCodes.value = (p as ArrayList<String>).getOrThrow()
                    toaster.show("新的恢复码已生成", kind: ToastKind.Success)
                    loadAuthSecurity()
                case None => ()
            }
        } else if (name == "diag.offline") {
            diagnosticsLoading.value = false
            match (r.payload) {
                case Some(p) => diagnosticsOffline.value = (p as String).getOrThrow()
                case None => ()
            }
        } else if (name == "tags.export") {
            match (r.payload) {
                case Some(p) => toaster.show((p as String).getOrThrow(), kind: ToastKind.Success)
                case None => ()
            }
        } else if (name == "tags.import") {
            match (r.payload) {
                case Some(p) => toaster.show((p as String).getOrThrow(), kind: ToastKind.Success)
                case None => ()
            }
            tagsVersion.value += 1
        } else if (name.startsWith("asset.upload:")) {
            assetUploading.value = false
            metadataAssetUploading.value = false
            let rest = name.removePrefix("asset.upload:")
            let sep = match (rest.indexOf(":")) {
                case Some(i) => i
                case None => rest.size
            }
            let kind = rest[0..sep]
            match (r.payload) {
                case Some(p) =>
                    let pair = (p as (String, String)).getOrThrow()
                    let path = pair[0]
                    let raw = pair[1]
                    if (kind.startsWith("metadata_")) {
                        let assetId = uploadResultTaskId(unwrapDataRaw(raw), "assetId")
                        if (assetId <= 0) {
                            showError("上传失败：服务器未返回资源 ID")
                        } else {
                            if (kind == "metadata_cover") {
                                metadataCoverAssetId.value = assetId
                            } else if (kind == "metadata_backdrop") {
                                metadataBackdropAssetId.value = assetId
                            } else if (kind == "metadata_clearlogo") {
                                metadataClearlogoAssetId.value = assetId
                            } else if (kind == "metadata_thumb") {
                                metadataThumbAssetId.value = assetId
                                let plist = metadataEditorPages.value
                                if (metadataEditorPageIndex >= 0 && metadataEditorPageIndex < plist.size) {
                                    match (plist.itemAt(metadataEditorPageIndex)) {
                                        case Some(page) =>
                                            page.thumbAssetId = assetId
                                            plist.invalidateRank(metadataEditorPageIndex)
                                            metadataEditorPages.value = plist
                                        case None => ()
                                    }
                                }
                            } else if (kind == "metadata_attachment") {
                                addMetadataAttachmentAsset(assetId, Path(path).fileName)
                            }
                            metadataEditorDirty.value = true
                            toaster.show("资源上传成功", kind: ToastKind.Success)
                        }
                    } else if (kind == "user_avatar") {
                        let nested = unwrapDataRaw(raw)
                        let avatarId = if (uploadResultTaskId(nested, "avatarAssetId") > 0) {
                            uploadResultTaskId(nested, "avatarAssetId")
                        } else {
                            uploadResultTaskId(nested, "assetId")
                        }
                        if (avatarId <= 0) {
                            showError("上传失败：服务器未返回头像资源 ID")
                        } else {
                            avatarAssetId.value = avatarId
                            requestImage("asset:${avatarId}", "/api/assets/${avatarId}")
                            toaster.show("头像已更新", kind: ToastKind.Success)
                        }
                    } else if (kind == "tag_icon" || kind == "tag_background") {
                        toaster.show(if (kind == "tag_icon") {
                            "标签图标已更新"
                        } else {
                            "标签背景已更新"
                        }, kind: ToastKind.Success)
                        tagsVersion.value += 1
                        loadTagNamespaces()
                    } else if (kind == "plugin") {
                        let err = pluginResultText(raw, "error")
                        let msg = pluginResultText(raw, "message")
                        if (err.size > 0 && !pluginResultSuccess(raw)) {
                            showError(err)
                        } else {
                            toaster.show(if (msg.size > 0) {
                                msg
                            } else {
                                "插件上传成功"
                            }, kind: ToastKind.Success)
                            loadPlugins()
                        }
                    }
                case None => ()
            }
        } else if (name == "plugin.catalog") {
            pluginCatalogLoading.value = false
            pluginCatalogError.value = ""
            match (r.payload) {
                case Some(p) => pluginCatalog.value = (p as ArrayList<PluginCatalogSource>).getOrThrow()
                case None => ()
            }
        } else if (name.startsWith("plugin.config:")) {
            pluginConfigLoading.value = false
            let ns = name.removePrefix("plugin.config:")
            if (ns == pluginConfigNs.value) {
                pluginConfigError.value = ""
                match (r.payload) {
                    case Some(p) =>
                        let params = (p as ArrayList<PluginParam>).getOrThrow()
                        pluginConfigParams.value = params
                        let initial = HashMap<String, String>()
                        for (param in params) {
                            initial.add(param.name, param.value)
                        }
                        pluginConfigValues.value = initial
                    case None => ()
                }
            }
        } else if (name.startsWith("plugin.check:")) {
            match (r.payload) {
                case Some(p) => toaster.show((p as String).getOrThrow(), kind: ToastKind.Info)
                case None => ()
            }
        } else if (name == "plugin.checkall") {
            match (r.payload) {
                case Some(p) => toaster.show((p as String).getOrThrow(), kind: ToastKind.Info)
                case None => ()
            }
        } else if (name.startsWith("act.")) {
            // 动作成功：payload 是 toast 文案；按任务名 reload 对应板块。
            match (r.payload) {
                case Some(p) => toaster.show((p as String).getOrThrow(), kind: ToastKind.Success)
                case None => ()
            }
            if (name.startsWith("act.user")) {
                loadAdminUsers()
            } else if (name.startsWith("act.sys")) {
                loadSysSettings()
            } else if (name.startsWith("act.cat")) {
                loadAdminCategories()
            } else if (name.startsWith("act.tag")) {
                // 标签保存后推进版本号，由 tagsPage 按当前筛选重拉（避免丢失筛选条件）。
                tagsVersion.value += 1
                loadTagNamespaces()
            } else if (name.startsWith("act.filter")) {
                loadSmartFilters()
            } else if (name.startsWith("act.cron")) {
                loadCron()
            } else if (name.startsWith("act.plugin")) {
                loadPlugins()
            } else if (name.startsWith("act.cred") || name.startsWith("act.totp") || name.startsWith("act.session") ||
                name.startsWith("act.token") || name.startsWith("act.passkey")) {
                // 改名成功：同步本地会话用户名并落盘，避免顶栏/会话仍是旧名。
                if (name == "act.cred" && pendingCredUsername.size > 0) {
                    settings.username = pendingCredUsername
                    match (settings.activeProfile()) {
                        case Some(p) => p.username = pendingCredUsername
                        case None => ()
                    }
                    persistSettings(settings)
                    pendingCredUsername = ""
                }
                if (name == "act.cred" && pendingCredLogout) {
                    // 改密后服务端已撤销全部会话（对齐 Web 改密成功后 logout）。
                    pendingCredLogout = false
                    logout()
                } else {
                    loadAuthSecurity()
                }
            }
        } else if (name == "assistant.status") {
            match (r.payload) {
                case Some(p) =>
                    let st = (p as AssistantStatus).getOrThrow()
                    assistantStatus.value = st
                    if (!st.available) {
                        assistantOpen.value = false
                    }
                case None => ()
            }
        } else if (name == "assistant:event") {
            match (r.payload) {
                case Some(p) =>
                    let (gen, kind, data) = (p as (Int64, String, String)).getOrThrow()
                    let active = synchronized(assistantStreamMutex) {
                        !assistantStreamCancel && assistantStreamGen == gen
                    }
                    if (active) {
                        handleAssistantEvent(kind, data)
                    }
                case None => ()
            }
        } else if (name == "categories") {
            match (r.payload) {
                case Some(p) =>
                    categories.value = (p as ArrayList<CategoryItem>).getOrThrow()
                    // 分类到达后补齐浏览模式分类行（随机行已先行，已加载行原样保留）。
                    loadBrowseRows()
                case None => ()
            }
        } else if (name.startsWith("row:")) {
            // 浏览模式行到货：对号入座写回（行内字段可变，整体重赋值推进代次触发重绘）。
            let key = name.removePrefix("row:")
            for (row in browseRows.value) {
                if (row.key == key) {
                    match (r.payload) {
                        case Some(p) =>
                            row.items = sourceMergedRowItems(row, (p as SearchPage).getOrThrow().items)
                        case None => ()
                    }
                    row.loading = false
                    row.failed = false
                    // 诊断（行到货打一次）：coverAssetId 全为 0 时卡片不会出图、也不显示占位文案，
                    // 现象与"图片解码坏了"很难区分——这里直接给出区分依据（DTO 解析 vs 渲染）。
                    if (row.items.size > 0) {
                        var zero = 0
                        for (it in row.items) {
                            if (it.coverAssetId <= 0) {
                                zero++
                            }
                        }
                        imgDiag(
                            "[img] row=${key} items=${row.items.size} coverIdZero=${zero} first=${row.items[0].coverAssetId}")
                    }
                }
            }
            browseRows.value = browseRows.value
            onRowTaskFinished() // 本批落盘：补发下一批分类行

            // LANLU_PERF 打点：首批浏览行到货（首屏内容可用的近似点，只报一次）。
            if (SubtitlePerf.enabled() && !firstRowsEmitted) {
                firstRowsEmitted = true
                SubtitlePerf.spanEnd("first_rows")
                SubtitlePerf.emit("first_rows_ms", SubtitlePerf.getGauge("first_rows"), "ms")
                // 首批浏览行抓取区间终点（起点在 me dispatch 的 loadBrowseRows 之后）。
                SubtitlePerf.spanEnd("rows_fetch")
                SubtitlePerf.emit("rows_fetch_ms", SubtitlePerf.getGauge("rows_fetch"), "ms")
            }
        } else if (name.startsWith("meta:")) {
            match (r.payload) {
                case Some(p) =>
                    // 迟到结果对号入座：详情页已从 A 切到 B 时，A 的元数据不得覆盖 B 的页面。
                    // arcid 取任务名（一定等于请求目标），不依赖响应体回传字段。
                    let arcid = name.removePrefix("meta:")
                    match (page.value) {
                        case Page.Detail(cur) =>
                            if (arcid == cur) {
                                let m = (p as ArchiveMeta).getOrThrow()
                                detailMetaFromSnapshot = false
                                rememberSourceMetaSnapshot(arcid, m)
                                meta.value = Some(m)
                                detailLoadState.value = "ready"
                                detailLoadError.value = ""
                                // 把规范字段投影写回共享 SearchItem 视图，避免两份字段漂移。
                                syncSearchItemFromMeta(m)
                                // 优先真实 backdrop，缺省才退回封面模糊背景。
                                let backdropAsset = if (m.backdropAssetId > 0) {
                                    m.backdropAssetId
                                } else {
                                    m.coverAssetId
                                }
                                if (backdropAsset > 0) {
                                    requestBackdrop(arcid, backdropAsset)
                                } else if (m.coverUrl.trimAscii().size > 0) {
                                    requestRemoteBackdrop(arcid, m.coverUrl)
                                }
                            }
                        // 阅读器顶栏只要标题/收藏态，不请求 backdrop；
                        // 顺手回填 segment 标题（结束页卡片「已读完《X》」用）。
                        case Page.Reader(cur, _) =>
                            if (arcid == cur) {
                                let m = (p as ArchiveMeta).getOrThrow()
                                rememberSourceMetaSnapshot(arcid, m)
                                meta.value = Some(m)
                                syncSearchItemFromMeta(m)
                                reader.setSegmentTitle(arcid, m.title)
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("editmeta:")) {
            match (r.payload) {
                case Some(p) =>
                    let arcid = name.removePrefix("editmeta:")
                    if (metadataEditorOpen.value && arcid == metadataEditorArchiveId) {
                        let m = (p as ArchiveMeta).getOrThrow()
                        metadataEditorArchiveMeta.value = Some(m)
                        loadArchiveEditorDraft()
                    }
                case None => ()
            }
        } else if (name.startsWith("tankedit:")) {
            match (r.payload) {
                case Some(p) =>
                    let tankid = name.removePrefix("tankedit:")
                    if (metadataEditorOpen.value && metadataEditorLevel.value == 0 && metadataEditorTankId == tankid) {
                        let t = (p as TankoubonInfo).getOrThrow()
                        metadataEditorTankTitle = t.name
                        if (!metadataEditorDirty.value) {
                            metadataTitle.value = t.name
                            metadataDescription.value = t.description
                            metadataTags.value = joinTags(t.tags)
                            metadataCoverAssetId.value = t.coverAssetId
                            metadataBackdropAssetId.value = t.backdropAssetId
                            metadataClearlogoAssetId.value = t.clearlogoAssetId
                        }
                    }
                case None => ()
            }
        } else if (name.startsWith("editfiles:")) {
            match (r.payload) {
                case Some(p) =>
                    let arcid = name.removePrefix("editfiles:")
                    if (metadataEditorOpen.value && arcid == metadataEditorArchiveId) {
                        metadataEditorPages.value = (p as ArchivePageView).getOrThrow()
                    }
                case None => ()
            }
        } else if (name.startsWith("editsave:")) {
            metadataEditorSaving.value = false
            metadataEditorDirty.value = false
            metadataEditorOpen.value = false
            toaster.show("元数据已保存", kind: ToastKind.Success)
            // 页级编辑成功后只更新单页主记录并让热点窗口失效，不重新整本拉取页表。
            if (name.startsWith("editsave:page:")) {
                let remainder = name.removePrefix("editsave:page:")
                let sep = remainder.lastIndexOf(":")
                if (let Some(i) <- sep) {
                    let arcid = remainder[0..i]
                    let rank = try {
                        Int64.parse(remainder[i + 1..remainder.size])
                    } catch (_: Exception) {
                        -1
                    }
                    if (rank >= 0 && detailPages.value.arcid == arcid) {
                        match (detailPages.value.itemAt(rank)) {
                            case Some(edited) =>
                                let view = detailPages.value
                                view.invalidateRank(rank)
                                match (offlineCacheFor()) {
                                    case Some(c) => match (settings.activeProfile()) {
                                        case Some(p) => let _ = c.updatePage(fnv1a64Hex(p.baseUrl),
                                            offlineAccountScope(p.id, p.username, p.token), arcid, rank, edited)
                                        case None => ()
                                    }
                                    case None => ()
                                }
                            case None => ()
                        }
                    }
                }
            }
            match (page.value) {
                case Page.Detail(arcid) =>
                    refreshMeta(arcid)
                    let a = api ?? return
                    let _ = worker.submit("dfiles:${arcid}", {=> a.files(arcid)})
                case Page.Tank(tankid) => openTank(tankid)
                case Page.Library => refreshLibrary()
                case Page.Shelf => refreshShelf()
                case _ => ()
            }
        } else if (name.startsWith("metadata-plugin:")) {
            metadataPluginRunning.value = false
            metadataPluginPreview.value = true
            toaster.show("元数据插件任务已创建，将在服务端写回", kind: ToastKind.Success)
        } else if (name.startsWith("dfiles:")) {
            match (r.payload) {
                case Some(p) =>
                    // 迟到结果对号入座（同 meta: 分支）：仅当前详情页匹配时才写页面预览页表。
                    let arcid = name.removePrefix("dfiles:")
                    match (page.value) {
                        case Page.Detail(cur) =>
                            if (arcid == cur) {
                                detailPages.value = (p as ArchivePageView).getOrThrow()
                                detailPagesState.value = "ready"
                                detailPagesError.value = ""
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("ptanks:")) {
            match (r.payload) {
                case Some(p) =>
                    let arcid = name.removePrefix("ptanks:")
                    match (page.value) {
                        case Page.Detail(cur) =>
                            if (arcid == cur) {
                                parentTanks.value = (p as TankoubonView).getOrThrow()
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("related:")) {
            match (r.payload) {
                case Some(p) =>
                    let arcid = name.removePrefix("related:")
                    match (page.value) {
                        case Page.Detail(cur) =>
                            if (arcid == cur) {
                                relatedItems.value = (p as SearchItemView).getOrThrow()
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("tagtranslations:")) {
            match (r.payload) {
                case Some(p) => detailTagTranslations.value = (p as TagTranslationView).getOrThrow()
                case None => ()
            }
        } else if (name.startsWith("tankmeta:")) {
            match (r.payload) {
                case Some(p) =>
                    let tankid = name.removePrefix("tankmeta:")
                    match (page.value) {
                        case Page.Tank(cur) =>
                            if (tankid == cur) {
                                let t = (p as TankoubonInfo).getOrThrow()
                                tank.value = Some(t)
                                tankLoadState.value = "ready"
                                tankLoadError.value = ""
                                let backdropAsset = if (t.backdropAssetId > 0) {
                                    t.backdropAssetId
                                } else {
                                    t.coverAssetId
                                }
                                if (backdropAsset > 0) {
                                    requestBackdrop("tank:${tankid}", backdropAsset)
                                } else if (t.coverUrl.trimAscii().size > 0) {
                                    requestRemoteBackdrop("tank:${tankid}", t.coverUrl)
                                }
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("tankmembers:")) {
            match (r.payload) {
                case Some(p) =>
                    let tankid = name.removePrefix("tankmembers:")
                    match (page.value) {
                        case Page.Tank(cur) =>
                            if (tankid == cur) {
                                tankMembers.value = (p as SearchPage).getOrThrow().items
                                tankMembersState.value = "ready"
                                tankMembersError.value = ""
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("tankrelated:")) {
            match (r.payload) {
                case Some(p) =>
                    let tankid = name.removePrefix("tankrelated:")
                    match (page.value) {
                        case Page.Tank(cur) =>
                            if (tankid == cur) {
                                tankRelated.value = (p as TankoubonView).getOrThrow()
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("files:")) {
            match (r.payload) {
                case Some(p) =>
                    // 迟到结果对号入座：files:A 晚于 files:B 到达时不得覆盖 B 的页表，
                    // 否则 readerArcid 是 B 而 pages 是 A 的，阅读器每页 404。
                    let arcid = name.removePrefix("files:")
                    match (page.value) {
                        case Page.Reader(cur, _) =>
                            if (arcid == cur) {
                                let view = (p as ArchivePageView).getOrThrow()
                                pages.value = view
                                // 起始页来自可能过期的 progress；页表到货钳制+spread 吸附
                                // 在 ReaderModel 内完成，readerIndex 同步回 1 基。
                                reader.setPages(view)
                                readerIndex.value = reader.displayPage
                                readerPageSlider.value = Float32(reader.displayPage)
                            }
                        case _ => ()
                    }
                case None => ()
            }
        } else if (name.startsWith("deletearchive:")) {
            // 删除档案成功：toast、仍在该详情页则退回书库、刷新列表。
            toaster.show("档案已删除", kind: ToastKind.Success)
            let arcid = name.removePrefix("deletearchive:")
            match (page.value) {
                case Page.Detail(cur) =>
                    if (arcid == cur) {
                        navigate(Page.Library)
                    }
                case _ => ()
            }
            refreshLibrary()
        } else if (name.startsWith("deletetank:")) {
            // 删除合集成功：toast、仍在该合集详情页则退回书库、刷新列表。
            toaster.show("合集已删除", kind: ToastKind.Success)
            let tankid = name.removePrefix("deletetank:")
            match (page.value) {
                case Page.Tank(cur) =>
                    if (tankid == cur) {
                        navigate(Page.Library)
                    }
                case _ => ()
            }
            refreshLibrary()
        } else if (name.startsWith("tankadd:")) {
            // 批量加入合集完成：toast 成功/总数，刷新合集详情成员列表与书库。
            match (r.payload) {
                case Some(p) =>
                    let (ok, total) = (p as (Int64, Int64)).getOrThrow()
                    let kind = if (ok == total) {
                        ToastKind.Success
                    } else if (ok == 0) {
                        ToastKind.Error
                    } else {
                        ToastKind.Warning
                    }
                    toaster.show("已加入合集 ${ok}/${total}", kind: kind)
                case None => ()
            }
            let tankid = name.removePrefix("tankadd:")
            match (page.value) {
                case Page.Tank(cur) =>
                    if (tankid == cur) {
                        refreshTankDetail(tankid)
                    }
                case _ => ()
            }
            refreshLibrary()
        } else if (name.startsWith("tankremove:")) {
            // 批量移出合集完成：toast 成功/总数，刷新合集详情成员列表。
            match (r.payload) {
                case Some(p) =>
                    let (ok, total) = (p as (Int64, Int64)).getOrThrow()
                    toaster.show("已移出合集 ${ok}/${total}", kind: ToastKind.Success)
                case None => ()
            }
            let tankid = name.removePrefix("tankremove:")
            match (page.value) {
                case Page.Tank(cur) =>
                    if (tankid == cur) {
                        refreshTankDetail(tankid)
                    }
                case _ => ()
            }
        } else if (name.startsWith("tankcreate:")) {
            // 新建合集并加入完成：toast 成功/总数，刷新书库（新合集卡片入场）。
            match (r.payload) {
                case Some(p) =>
                    let (ok, total) = (p as (Int64, Int64)).getOrThrow()
                    let kind = if (ok == total) {
                        ToastKind.Success
                    } else {
                        ToastKind.Warning
                    }
                    toaster.show("合集已创建（加入 ${ok}/${total}）", kind: kind)
                case None => ()
            }
            refreshLibrary()
        } else if (name == "batch.delete") {
            // 批量删除完成：toast 成功/总数、刷新书库并退出选择模式。
            match (r.payload) {
                case Some(p) =>
                    let (ok, total) = (p as (Int64, Int64)).getOrThrow()
                    toaster.show("已删除 ${ok}/${total}", kind: ToastKind.Success)
                case None => ()
            }
            refreshLibrary()
            exitSelection()
        } else if (name == "batch.favorite") {
            // 批量收藏完成：toast 成功/总数并刷新书库（保留选择模式，便于连续操作）。
            match (r.payload) {
                case Some(p) =>
                    let (fav, ok, total) = (p as (Bool, Int64, Int64)).getOrThrow()
                    let verb = if (fav) {
                        "已收藏"
                    } else {
                        "已取消收藏"
                    }
                    toaster.show("${verb} ${ok}/${total}", kind: ToastKind.Success)
                case None => ()
            }
            refreshLibrary()
        } else if (name == "batch.isnew") {
            match (r.payload) {
                case Some(p) =>
                    let (isNew, ok, total) = (p as (Bool, Int64, Int64)).getOrThrow()
                    toaster.show(if (isNew) {
                        "已标为未读 ${ok}/${total}"
                    } else {
                        "已标为已读 ${ok}/${total}"
                    }, kind: ToastKind.Success)
                case None => ()
            }
            match (page.value) {
                case Page.Tank(id) => refreshTankDetail(id)
                case _ => refreshLibrary()
            }
        } else if (name == "batch.edit") {
            batchEditApplying.value = false
            match (r.payload) {
                case Some(p) =>
                    let (ok, total) = (p as (Int64, Int64)).getOrThrow()
                    toaster.show("已更新元数据 ${ok}/${total}",
                        kind: if (ok == total) {
                            ToastKind.Success
                        } else {
                            ToastKind.Warning
                        })
                case None => ()
            }
            match (page.value) {
                case Page.Tank(id) => refreshTankDetail(id)
                case _ => refreshLibrary()
            }
        } else if (name.startsWith("archive-download:")) {
            match (r.payload) {
                case Some(p) =>
                    let (ok, total, _) = (p as (Int64, Int64, String)).getOrThrow()
                    // 载荷 path 是壳返回的沙盒中间路径（系统保存/文件夹选择器完成后再由壳搬到
                    // 用户选择的位置），不是用户可见路径；只展示结果数量与"所选位置"。
                    toaster.show("已下载 ${ok}/${total} 到所选位置", kind: ToastKind.Success)
                case None => ()
            }
        } else if (name == "source:plugins") {
            sourcePluginsLoading.value = false
            sourcePluginsLoaded.value = true
            sourcePluginIndex.value = 0
            let enabled = ArrayList<SourcePlugin>()
            match (r.payload) {
                case Some(p) =>
                    let all = (p as ArrayList<SourcePlugin>).getOrThrow()
                    for (pl in all) {
                        if (pl.enabled) {
                            enabled.add(pl)
                        }
                    }
                case None => ()
            }
            sourcePlugins.value = enabled
            if (enabled.size > 0) {
                sourceEnterPlugin(enabled[0].namespace)
            } else {
                sourceItems.value = ArrayList<SourceItem>()
                sourceFilters.value = ArrayList<SourceFilter>()
                sourceFilterValues.value = HashMap<String, String>()
                sourceLoaded.value = false
                sourceLoading.value = false
                sourceHasNext.value = false
            }
        } else if (name.startsWith("source:filters:")) {
            let ns = name.removePrefix("source:filters:")
            if (ns == selectedSourcePlugin()) {
                match (r.payload) {
                    case Some(p) =>
                        let res = (p as SourceFilterResult).getOrThrow()
                        sourceFilters.value = if (res.success) {
                            res.filters
                        } else {
                            ArrayList<SourceFilter>()
                        }
                    case None => ()
                }
            }
        } else if (name.startsWith("source:browse:")) {
            match (r.payload) {
                case Some(p) =>
                    let (reqId, page, res) = (p as (Int64, Int64, SourceBrowsePage)).getOrThrow()
                    if (reqId == sourceRequestId) {
                        sourceLoading.value = false
                        sourcePage.value = page
                        if (res.success) {
                            sourceItems.value = res.items
                            sourceHasNext.value = res.hasNext
                            sourceError.value = ""
                            for (item in res.items) {
                                rememberSourceSnapshot(item)
                            }
                        } else {
                            sourceItems.value = ArrayList<SourceItem>()
                            sourceHasNext.value = false
                            sourceError.value = "加载在线源内容失败，请稍后重试"
                            if (res.error.size > 0) {
                                showError(res.error)
                            }
                        }
                    }
                case None => ()
            }
        } else if (name == "source:library:add") {
            sourceSubmitting.value = false
            match (r.payload) {
                case Some(p) =>
                    let (ok, total, lastError, singleTitle) = (p as (Int64, Int64, String, String)).getOrThrow()
                    if (ok > 0) {
                        if (total == 1) {
                            toaster.show("\"${singleTitle}\" 已添加到分类", kind: ToastKind.Success)
                        } else {
                            toaster.show("已添加 ${ok} 个在线条目到分类", kind: ToastKind.Success)
                        }
                    }
                    if (ok < total) {
                        let msg = if (lastError.size > 0) {
                            lastError
                        } else {
                            "${total - ok} 个条目添加失败"
                        }
                        toaster.show(msg, kind: ToastKind.Error)
                    }
                    if (ok > 0) {
                        for (item in sourceDialogItems.value) {
                            rememberSourceSnapshot(item)
                        }
                        sourceDialogOpen.value = false
                        sourceDialogItems.value = ArrayList<SourceItem>()
                        sourceExitSelection()
                        sourceLibraryRefreshPending = true
                        loadSourceLibrary()
                    }
                case None => ()
            }
        } else if (name == "source:library:remove") {
            toaster.show("已从分类移除", kind: ToastKind.Success)
            sourceLibraryRefreshPending = true
            loadSourceLibrary()
        } else if (name.startsWith("source:libget:")) {
            let sid = name.removePrefix("source:libget:")
            match (r.payload) {
                case Some(p) =>
                    if (sourceDialogOpen.value && sourceDialogItems.value.size == 1 &&
                        sourceDialogItems.value[0].sourceId() == sid) {
                        let list = (p as ArrayList<SourceLibraryItem>).getOrThrow()
                        for (it in list) {
                            if (it.normalizedSourceId() == sid) {
                                sourceDialogCategoryId.value = it.categoryId
                                break
                            }
                        }
                    }
                case None => ()
            }
        } else if (name.startsWith("source:library:")) {
            let seqText = name.removePrefix("source:library:")
            let seq = try {
                Int64.parse(seqText)
            } catch (_: Exception) {
                -1
            }
            if (seq == sourceLibraryRequestSeq) {
                match (r.payload) {
                    case Some(p) =>
                        let list = (p as ArrayList<SourceLibraryItem>).getOrThrow()
                        rememberSourceLibrarySnapshots(list)
                        sourceLibraryItems.value = list
                    case None => ()
                }
                mergeSourceLibraryIntoViews()
                if (sourceLibraryRefreshPending) {
                    sourceLibraryRefreshPending = false
                    refreshLibrary()
                }
            }
        } else if (name.startsWith("source-download:")) {
            toaster.show("source 下载任务已创建", kind: ToastKind.Success)
        } else if (name.startsWith("tank-favorite:")) {
            // 取消收藏后条目应从书架即时消失；重取同时校正乐观更新。
            if (shelfFavoritesLoaded) {
                loadShelfFavorites()
            }
            match (page.value) {
                case Page.Tank(tankid) => refreshTankDetail(tankid)
                case _ => ()
            }
        } else if (name.startsWith("favorite:") || name.startsWith("isnew:")) {
            if (name.startsWith("favorite:") && shelfFavoritesLoaded) {
                loadShelfFavorites()
            }
            // 收藏/未读切换成功：仍在详情页/阅读页则重取元数据刷新展示
            match (page.value) {
                case Page.Detail(arcid) => refreshMeta(arcid)
                case Page.Reader(arcid, _) => refreshMeta(arcid)
                case _ => ()
            }
        } else if (name == "info") {
            match (r.payload) {
                case Some(p) => serverInfo.value = Some((p as ServerInfo).getOrThrow())
                case None => ()
            }
        } else if (name.startsWith("imgdl:")) {
        // 下载阶段成功是中间结果（解码由下载线程内提交到解码池），静默忽略。
        } else if (name.startsWith("img:")) {
            finishImageTask()
            let key = name.removePrefix("img:")
            match (r.payload) {
                case Some(p) =>
                    // 载荷 (String, ?NativeDecodedImage)：None = 下载完成但已不可见，跳过解码
                    // 的结果（静默，状态保持当前值，重新可见时会再次入队）。
                    let (k, d) = (p as (String, ?NativeDecodedImage)).getOrThrow()
                    imgDiag("[img] img-ok key=${k} has=${d.isSome()}")
                    match (d) {
                        case Some(img) =>
                            // 像素已在工作线程解好（圆角也已就地完成）；这里只登记 staged
                            // 原生像素（UI 线程，所有权交 cui 释放），纹理由 PixelImageView
                            // 首帧绘制时惰性创建。
                            stageNativePixelImage(k, img.width, img.height, img.pointer(), NativeImageReleaser(img))
                            imageState(k).value = "ready"
                            // LANLU_PERF 打点：e2e（requestImage→上屏前）+ 分阶段明细；
                            // 若该图属于翻页待达集合，集齐时 emit reader_turn_ms。
                            if (SubtitlePerf.enabled()) {
                                var dlUs: Int64 = 0
                                var decUs: Int64 = 0
                                synchronized(imgPerfStageMutex) {
                                    match (imgPerfStage.get(k)) {
                                        case Some(v) =>
                                            dlUs = v[0]
                                            decUs = v[1]
                                            imgPerfStage.remove(k)
                                        case None => ()
                                    }
                                }
                                var e2eUs: Int64 = 0
                                match (imgPerfT0.get(k)) {
                                    case Some(t0) =>
                                        e2eUs = (MonoTime.now() - t0).toMicroseconds()
                                        imgPerfT0.remove(k)
                                    case None => ()
                                }
                                SubtitlePerf.sampleUs("img_e2e_us", e2eUs)
                                // 逐图明细仅在 LANLU_PERF_VERBOSE=1 时输出：洪泛期 UI 线程
                                // 同步 println 本身是 pump 尖刺来源；聚合采样不受影响。
                                if (SubtitlePerf.verbose()) {
                                    println(
                                        "[perf] img ${k} ${img.width}x${img.height} e2e=${e2eUs / 1000}ms dl=${dlUs / 1000}ms dec=${decUs / 1000}ms")
                                }
                                if (readerTurnPending.contains(k)) {
                                    readerTurnPending.remove(k)
                                    if (readerTurnPending.isEmpty()) {
                                        match (readerTurnT0) {
                                            case Some(t0) =>
                                                readerTurnT0 = None
                                                SubtitlePerf.emit("reader_turn_ms",
                                                    (MonoTime.now() - t0).toMilliseconds(), "ms")
                                            case None => ()
                                        }
                                    }
                                }
                            }
                        case None => ()
                    }
                case None =>
                    imageState(key).value = "error"
                    // 解码失败此前完全静默（真机只能看到占位图，无法区分坏缓存/后端不支持该格式）。
                    // 打一行带 key 与原因的日志：低频事件，直接进 hilog/控制台，便于真机定位。
                    imgDiag("[img] decode failed key=${key}: ${r.error}")
                    // LANLU_PERF 打点：失败也要清起点，避免残留影响后续重试的 e2e。
                    if (SubtitlePerf.enabled()) {
                        imgPerfT0.remove(key)
                        synchronized(imgPerfStageMutex) {
                            imgPerfStage.remove(key)
                        }
                    }
            }
        } else if (name.startsWith("backdrop:")) {
            // backdrop 解码到货：直接登记 staged 原生像素（不经过 img 管线，不需圆角），
            // 失败静默。
            match (r.payload) {
                case Some(p) =>
                    let (k, d) = (p as (String, NativeDecodedImage)).getOrThrow()
                    stageNativePixelImage(k, d.width, d.height, d.pointer(), NativeImageReleaser(d))
                    if (k.startsWith("backdrop:audio:")) {
                        imageState(k).value = "ready"
                    }
                case None => ()
            }
        } else if (name.startsWith("htmlres:")) {
            // 子资源到货：回填 WebviewSession（key 对号入座，迟到结果由模型内丢弃）。
            match (r.payload) {
                case Some(p) =>
                    let (key, url, bytes) = (p as (String, String, Array<UInt8>)).getOrThrow()
                    htmlPage.resourceLoaded(key, url, bytes)
                    readerVersion.value += 1
                case None => ()
            }
        } else if (name.startsWith("html:")) {
            // 正文到货：灌入 Blitz 会话，首帧由舞台 takeHtmlFrame 取走。
            match (r.payload) {
                case Some(p) =>
                    let (key, bytes) = (p as (String, Array<UInt8>)).getOrThrow()
                    htmlPage.htmlLoaded(key, bytes)
                    readerVersion.value += 1
                case None => ()
            }
        } else if (name.startsWith("playback:")) {
            // 媒体下载到货：回填 PlaybackModel（key 对号入座，迟到结果由模型内丢弃）。
            match (r.payload) {
                case Some(p) =>
                    // 载荷包含音频缓存路径及可选 LRC 歌词文本；时长开播后由 libVLC 回填。
                    let (key, path, lyrics) = (p as (String, String, String)).getOrThrow()
                    playback.onDownloaded(key, path, lyrics: lyrics)
                    readerVersion.value += 1
                case None => ()
            }
        } else if (name.startsWith("lyrics:")) {
            match (r.payload) {
                case Some(p) =>
                    let (key, lyrics) = (p as (String, String)).getOrThrow()
                    playback.onLyricsDownloaded(key, lyrics)
                    readerVersion.value += 1
                case None => ()
            }
        } else if (name.startsWith("subtitle:")) {
            // 外挂字幕文本到货：回填 PlaybackModel（key 对号入座，迟到结果由模型内丢弃）。
            match (r.payload) {
                case Some(p) =>
                    let (key, assetId, text) = (p as (String, Int64, String)).getOrThrow()
                    playback.onSubtitleDownloaded(key, assetId, text)
                    readerVersion.value += 1
                case None => ()
            }
        } else if (name.startsWith("subprobe:")) {
            match (r.payload) {
                case Some(p) =>
                    SubtitlePerf.spanEnd("subtitle_probe_e2e")
                    let (key, generation, streams) = (p as (String, UInt64, ArrayList<SubtitleStreamInfo>)).getOrThrow()
                    playback.onEmbeddedSubtitleProbed(key, generation, streams)
                    readerVersion.value += 1
                case None =>
                    SubtitlePerf.spanEnd("subtitle_probe_e2e")
                    if (name == "subprobe:${playback.mediaGeneration}:${playback.mediaKey}") {
                        playback.onEmbeddedSubtitleFailed(playback.mediaKey, playback.mediaGeneration, r.error)
                    }
            }
        } else if (name.startsWith("subscan:")) {
            match (r.payload) {
                case Some(p) =>
                    SubtitlePerf.spanEnd("subtitle_scan_e2e")
                    let (key, generation, tracks) = (p as (String, UInt64, ArrayList<ExtractedSubtitleTrack>))
                        .getOrThrow()
                    playback.onEmbeddedSubtitleScanned(key, generation, tracks)
                    readerVersion.value += 1
                case None =>
                    SubtitlePerf.spanEnd("subtitle_scan_e2e")
                    if (name == "subscan:${playback.mediaGeneration}:${playback.mediaKey}") {
                        playback.onEmbeddedSubtitleFailed(playback.mediaKey, playback.mediaGeneration, r.error)
                    }
            }
        } else if (name == "next.resolve") {
            // 候选解析到货：无候选 → 失败态；有候选 → 记录（卡片展示）；
            // seamlessNext 开时继续取页表自动拼接。
            appendInFlight = false
            match (r.payload) {
                case Some(p) =>
                    let (fromArc, seamless, candidate) = (p as (String, Bool, ?(String, String, Int64))).getOrThrow()
                    appendResolvedFrom = fromArc
                    match (candidate) {
                        case Some((id, title, coverId)) =>
                            readerNextId = id
                            readerNextTitle.value = title
                            // 结束页卡片封面（asset 管线低优先级；失败静默占位）。
                            if (coverId > 0) {
                                readerNextCoverKey = "asset:${coverId}"
                                requestImage(readerNextCoverKey, "/api/assets/${coverId}")
                            }
                            if (seamless) {
                                match (api) {
                                    case Some(a) =>
                                        appendInFlight = true
                                        let _ = worker.submit("next.files:${id}", {
                                            => (id, title, a.files(id))
                                        })
                                    case None => ()
                                }
                            }
                        case None =>
                            reader.appendNextFailed("没有下一档案了")
                            readerVersion.value += 1
                    }
                case None => ()
            }
        } else if (name.startsWith("next.files")) {
            // 候选页表到货：追加 segment 重建流（当前位置不变，末尾虚拟页顺延）。
            appendInFlight = false
            match (r.payload) {
                case Some(p) =>
                    let (id, title, view) = (p as (String, String, ArchivePageView)).getOrThrow()
                    if (view.size == 0) {
                        reader.appendNextFailed("没有下一档案了")
                    } else {
                        reader.appendArchive(id, title, view)
                    }
                    readerVersion.value += 1
                case None => ()
            }
        }
    }

    // ==================== 设置区扩展：数据加载 ====================
    // 惯例：worker.submit 同名在途去重；失败统一走 handleError（401 → logout + toast）。

    // 概览 dashboard：统计 + 30 天趋势 + 最近阅读/收藏（最近活动用 search 聚合，对齐 frontend）。
    public func loadOverviewExtras(): Unit {
        let a = api ?? return
        let lang = language.value
        let _ = worker.submitTagged(
            "set.overview",
            lang,
            {
                =>
                    let stats = a.userStats()
                    let trend = a.userTrend(30)
                    let qr = SearchQuery()
                    qr.sortby = "lastread"
                    qr.order = "desc"
                    qr.pageSize = 3
                    qr.lang = lang
                    let read = a.search(qr).items
                    let qf = SearchQuery()
                    qf.sortby = "lastread"
                    qf.order = "desc"
                    qf.favoriteonly = true
                    qf.pageSize = 3
                    qf.lang = lang
                    let fav = a.search(qf).items
                    (stats, trend, read, fav)
            }
        )
    }

    public func loadTagCloud(): Unit {
        let a = api ?? return
        let lang = language.value
        let _ = worker.submitTagged("set.cloud", lang, {=> a.tagCloud(200, lang: lang)})
    }

    public func loadAdminUsers(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.users", {=> a.adminUsers()})
    }

    public func loadSysSettings(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.sys", {=> a.systemSettings()})
    }

    public func loadAdminCategories(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.cats", {=> a.adminCategories()})
    }

    public func loadTagPage(q: String, ns: String, offset: Int64): Unit {
        let a = api ?? return
        // 任务名带筛选参数，避免快速切换筛选时后一次请求被同名去重静默丢弃。
        let _ = worker.submit("set.tags:${q}:${ns}:${offset}", {=> a.adminTagPage(q, ns, offset, 20)})
    }

    public func loadTagNamespaces(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.tagns", {=> a.adminTagNamespaces()})
    }

    public func loadSmartFilters(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.filters", {=> a.smartFilters()})
    }

    // ---- 任务记录 SSE 实时订阅（对齐 web 前端 EventSource：进入页即长连，帧到即刷新）----
    // 生命周期：tasksPage 组合时 ensureTaskStream(status)；切筛选→按新 status 重连；
    // 切走板块（settings_view）/离开设置页（pump）→ stopTaskStream。
    // 取消仅置标志位不跨线程关流：服务端 15s ping 会唤醒 read，旧线程最迟一个 ping 周期
    // 内自行退出，其间尾帧由 dispatch 的 status 一致性校验丢弃（代次 gen 兜底）。
    private let taskStreamMutex = Mutex()
    private var taskStreamGen: Int64 = 0
    private var taskStreamRunning = false
    private var taskStreamCancel = false
    private var taskStreamStatus = ""

    public func ensureTaskStream(status: String): Unit {
        let a = match (api) {
            case Some(x) => x
            case None => return
        }
        var resetPage = false
        let gen = synchronized(taskStreamMutex) {
            if (taskStreamRunning && taskStreamStatus == status) {
                return
            }
            taskStreamCancel = true // 停旧流（靠 gen 代次判停，见块头注释）
            resetPage = taskStreamStatus != status
            taskStreamStatus = status
            taskStreamCancel = false
            taskStreamRunning = true
            taskStreamGen += 1
            taskStreamGen
        }
        // 筛选变化：清掉旧筛选的页面数据，避免新快照到货前展示错筛选列表。
        if (resetPage) {
            taskPage.value = None
        }
        let _ = spawn {
            taskStreamLoop(a, status, gen)
        }
    }

    public func restartTaskStream(status: String): Unit {
        stopTaskStream()
        ensureTaskStream(status)
    }

    public func stopTaskStream(): Unit {
        synchronized(taskStreamMutex) {
            taskStreamCancel = true
            taskStreamRunning = false
            taskStreamStatus = ""
            taskStreamGen += 1
        }
    }

    private func isTaskStreamCancelled(gen: Int64): Bool {
        synchronized(taskStreamMutex) {
            taskStreamCancel || taskStreamGen != gen
        }
    }

    // 断线/服务端关流 2s 后重连（对齐 EventSource retry）；401 投错误结果走全局登出后退出。
    private func taskStreamLoop(a: LanluApi, status: String, gen: Int64): Unit {
        while (!isTaskStreamCancelled(gen)) {
            try {
                a.streamTaskList(status, 10, {page => postTaskStreamPage(status, gen, page)})
                // 流正常结束（服务端关闭）：取消则退出，否则走统一退避重连。
                if (isTaskStreamCancelled(gen)) {
                    return
                }
                sleep(Duration.second * 2)
            } catch (e: Exception) {
                if (isTaskStreamCancelled(gen)) {
                    return
                }
                match (e as ApiException) {
                    case Some(ae) =>
                        if (ae.status == 401) {
                            worker.post("set.tasks.stream:${status}", None, error: ae.message)
                            return
                        }
                    case None => ()
                }
                sleep(Duration.second * 2)
            }
        }
    }

    private func postTaskStreamPage(status: String, gen: Int64, page: TaskListPage): Bool {
        if (isTaskStreamCancelled(gen)) {
            return false
        }
        worker.post("set.tasks.stream:${status}", Some(page))
        return true
    }

    public func loadCron(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.cron", {=> (a.cronStatus(), a.cronTasks())})
    }

    public func loadPlugins(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.plugins", {=> a.plugins()})
    }

    // 账户安全五路数据打包一路返回（dispatch 解包写五个 State）。
    public func loadAuthSecurity(): Unit {
        let a = api ?? return
        let _ = worker.submit("set.security", {
            => (a.listSessions(), a.listTokens(), a.listPasskeys(), a.totpStatus(), a.tokenPermissions())
        })
    }

    // 公共智能筛选（书库侧栏）：失败静默，不阻塞浏览。
    public func loadPublicSmartFilters(): Unit {
        let a = api ?? return
        let _ = worker.submit("lib.smartfilters", {=> a.publicSmartFilters()})
    }

    // 首页视图模式切换：写 State + 持久化（对齐 Web HomeViewMenu）。
    public func setHomeViewMode(mode: String): Unit {
        let normalized = normalizeHomeViewMode(mode)
        if (homeViewMode.value == normalized) {
            return
        }
        let wasCategoryRows = showsCategoryRows()
        homeViewMode.value = normalized
        settings.homeViewMode = normalized
        persistSettings(settings)
        // 首页落地态从分类行切到档案流时立即拉第一页；反向切回直接复用已加载的分类行，
        // 其余流式布局间切换复用同一批 items（对齐 Web 视图切换复用首屏的行为）。
        if (isBrowseMode() && wasCategoryRows && normalized != "category-rows") {
            submitSearch(1)
        }
    }

    // 应用公共智能筛选（对齐 Web buildSmartFilterHref）：写入全部查询条件并进入结果网格。
    public func applySmartFilter(f: SmartFilterItem): Unit {
        clearAutocomplete()
        searchText.value = f.query
        query.filter = f.query.trimAscii()
        favOnly.value = false
        newOnly.value = f.newonly
        untaggedOnly.value = f.untaggedonly
        dateFrom.value = resolveSmartFilterDate(f.dateFrom)
        dateTo.value = resolveSmartFilterDate(f.dateTo)
        categoryIndex.value = 0
        // 对齐 Web：智能筛选固定 groupby_tanks=true（桌面 tankGroupIndex 0 = 开）。
        tankGroupIndex.value = 0
        let rawSort = f.sortBy.trimAscii()
        // 对齐 Web normalizeSearchSortBy：服务端旧字段 date_added 归一为 created_at。
        let sb = if (rawSort == "date_added") {
            "created_at"
        } else {
            rawSort
        }
        // 空/_default 时 Web 不传 sortby，回到默认排序（created_at），不能沿用上次排序。
        sortIndex.value = 1
        if (sb.size > 0 && sb != "_default") {
            var found = -1
            for (i in 0..SEARCH_SORT_FIELDS.size) {
                if (SEARCH_SORT_FIELDS[i] == sb) {
                    found = i
                    break
                }
            }
            if (found >= 0) {
                sortIndex.value = found
            }
        }
        orderIndex.value = if (f.sortOrder.trimAscii() == "asc") {
            0
        } else {
            1
        }
        // 智能筛选条件为空时保持首页落地态（同 Web href="?groupby_tanks=true"）；
        // 有 q/newonly/untagged/date 时 isBrowseMode 自然为 false。
        browseExited = false
        applyFilters()
    }

    // 相对天数（如 "-7"/"0"）转 yyyy-MM-dd；其余原样返回。
    private func resolveSmartFilterDate(value: String): String {
        let raw = value.trimAscii()
        if (raw.size == 0) {
            return ""
        }
        try {
            let days = Int64.parse(raw)
            let target = DateTime.fromUnixTimeStamp(Duration.second * (DateTime.now().toUnixTimeStamp().toSeconds() +
                days * 86400))
            return target.format("yyyy-MM-dd")
        } catch (_: Exception) {
            return raw
        }
    }

    // ==================== 设置区扩展：写操作 ====================
    // 统一模式：worker 执行 → 成功 toast + 按任务名 reload 对应板块（见 dispatch 的 act.* 分支）；
    // 失败走 handleError。submitAct 不传闭包，reload 由 dispatch 按任务名前缀触发。

    private func submitAct(name: String, okToast: String, job: () -> Any): Unit {
        let _ = worker.submit(
            name,
            {
                =>
                    job()
                    okToast
            }
        )
    }

    // ---- 用户管理 ----
    public func actCreateUser(username: String, admin: Bool): Unit {
        let a = api ?? return
        let _ = worker.submit("act.user.create",
            {=> "用户创建成功 \"${username}\"，生成密码: ${a.adminCreateUser(username, admin)}"})
    }
    public func actDeleteUser(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.user.del",
            "用户已删除",
            {
                =>
                    a.adminDeleteUser(id);
                    ""
            }
        )
    }
    public func actSetUserRole(id: Int64, admin: Bool): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.user.role",
            "角色已更新",
            {
                =>
                    a.adminSetUserRole(id, admin);
                    ""
            }
        )
    }
    public func actResetUserPassword(id: Int64, pw: String): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.user.resetpw",
            "密码已重置",
            {
                =>
                    a.adminResetUserPassword(id, pw);
                    ""
            }
        )
    }

    // ---- 系统设置 ----
    public func actSaveSysSettings(entries: ArrayList<(String, String)>): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.sys.save",
            "设置已保存",
            {
                =>
                    a.saveSystemSettings(entries);
                    ""
            }
        )
    }

    // ---- 分类管理 ----
    public func actToggleCategory(catid: String, enabled: Bool): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cat.toggle",
            "分类已更新",
            {
                =>
                    a.updateCategory(catid, "{\"enabled\":${enabled}}")
                    ""
            }
        )
    }
    public func actDeleteCategory(catid: String): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cat.del",
            "分类已删除",
            {
                =>
                    a.deleteCategory(catid);
                    ""
            }
        )
    }
    public func actScanCategory(catid: String): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cat.scan",
            "已提交分类扫描任务",
            {
                =>
                    a.scanCategory(catid);
                    ""
            }
        )
    }
    public func actScanAllCategories(): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cat.scanall",
            "已提交全库扫描任务",
            {
                =>
                    a.scanAllCategories();
                    ""
            }
        )
    }
    public func actSaveCategory(catid: String, jsonBody: String): Unit {
        if (catid.size == 0) {
            let a = api ?? return
            let _ = submitAct(
                "act.cat.save",
                "分类已创建",
                {
                    =>
                        a.createCategory(jsonBody);
                        ""
                }
            )
        } else {
            let a = api ?? return
            let _ = submitAct(
                "act.cat.save",
                "分类已保存",
                {
                    =>
                        a.updateCategory(catid, jsonBody);
                        ""
                }
            )
        }
    }

    // ---- 标签管理 ----
    public func actSaveTag(id: Int64, jsonBody: String): Unit {
        if (id == 0) {
            let a = api ?? return
            let _ = submitAct(
                "act.tag.save",
                "标签已创建",
                {
                    =>
                        a.createTag(jsonBody);
                        ""
                }
            )
        } else {
            let a = api ?? return
            let _ = submitAct(
                "act.tag.save",
                "标签已保存",
                {
                    =>
                        a.updateTag(id, jsonBody);
                        ""
                }
            )
        }
    }
    public func actDeleteTag(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.tag.del",
            "标签已删除",
            {
                =>
                    a.deleteTag(id);
                    ""
            }
        )
    }

    // ---- 智能分类 ----
    public func actToggleFilter(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.filter.toggle",
            "已更新",
            {
                =>
                    a.toggleSmartFilter(id);
                    ""
            }
        )
    }
    public func actDeleteFilter(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.filter.del",
            "删除成功",
            {
                =>
                    a.deleteSmartFilter(id);
                    ""
            }
        )
    }
    public func actSaveFilter(id: Int64, jsonBody: String): Unit {
        if (id == 0) {
            let a = api ?? return
            let _ = submitAct(
                "act.filter.save",
                "智能分类已创建",
                {
                    =>
                        a.createSmartFilter(jsonBody);
                        ""
                }
            )
        } else {
            let a = api ?? return
            let _ = submitAct(
                "act.filter.save",
                "智能分类已保存",
                {
                    =>
                        a.updateSmartFilter(id, jsonBody);
                        ""
                }
            )
        }
    }
    // 上移/下移：先在本地 State 换序（立即反馈），再提交全量顺序。
    public func actMoveFilter(id: Int64, up: Bool): Unit {
        let a = api ?? return
        let list = smartFilters.value
        var idx = -1
        for (i in 0..list.size) {
            if (list[i].id == id) {
                idx = i
                break
            }
        }
        let target = if (up) {
            idx - 1
        } else {
            idx + 1
        }
        if (idx < 0 || target < 0 || target >= list.size) {
            return
        }
        let tmp = list[idx]
        list[idx] = list[target]
        list[target] = tmp
        smartFilters.value = list // 整体重赋值推进 State 代次
        let ids = ArrayList<Int64>()
        for (f in list) {
            ids.add(f.id)
        }
        let _ = submitAct(
            "act.filter.reorder",
            "顺序已保存",
            {
                =>
                    a.reorderSmartFilters(ids);
                    ""
            }
        )
    }

    // ---- 任务记录 ----
    public func actCancelTask(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.task.cancel",
            "任务已取消",
            {
                =>
                    a.cancelTask(id);
                    ""
            }
        )
    }
    public func actRetryTask(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.task.retry",
            "已重新加入任务队列",
            {
                =>
                    a.retryTask(id);
                    ""
            }
        )
    }

    // ---- 定时任务 ----
    public func actCronServiceToggle(): Unit {
        let a = api ?? return
        let running = match (cronStatus.value) {
            case Some(s) => s.running;
            case None => false
        }
        if (running) {
            let _ = submitAct(
                "act.cron.svc",
                "定时任务服务已停止",
                {
                    =>
                        a.cronStop();
                        ""
                }
            )
        } else {
            let _ = submitAct(
                "act.cron.svc",
                "定时任务服务已启动",
                {
                    =>
                        a.cronStart();
                        ""
                }
            )
        }
    }
    public func actCronToggle(id: Int64, enabled: Bool): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cron.toggle",
            "已更新",
            {
                =>
                    a.cronSetEnabled(id, enabled);
                    ""
            }
        )
    }
    public func actCronTrigger(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cron.trigger",
            "已手动触发任务",
            {
                =>
                    a.cronTrigger(id);
                    ""
            }
        )
    }
    public func actCronDelete(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.cron.del",
            "定时任务已删除",
            {
                =>
                    a.cronDeleteTask(id);
                    ""
            }
        )
    }
    public func actCronSave(id: Int64, jsonBody: String): Unit {
        if (id == 0) {
            let a = api ?? return
            let _ = submitAct(
                "act.cron.save",
                "定时任务已创建",
                {
                    =>
                        a.cronCreateTask(jsonBody);
                        ""
                }
            )
        } else {
            let a = api ?? return
            let _ = submitAct(
                "act.cron.save",
                "定时任务已保存",
                {
                    =>
                        a.cronUpdateTask(id, jsonBody);
                        ""
                }
            )
        }
    }
    // 启动任务设置（复用系统设置批量接口，单项保存）。
    public func actSaveStartup(key: String, value: Bool): Unit {
        let a = api ?? return
        let entries = ArrayList<(String, String)>()
        entries.add((key, "${value}"))
        let _ = submitAct(
            "act.sys.save",
            "启动任务设置已保存",
            {
                =>
                    a.saveSystemSettings(entries);
                    ""
            }
        )
    }

    // ---- 插件管理 ----
    public func actPluginEnabled(ns: String, enabled: Bool): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.plugin.toggle",
            "已更新",
            {
                =>
                    a.setPluginEnabled(ns, enabled);
                    ""
            }
        )
    }
    public func actPluginDelete(ns: String): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.plugin.del",
            "插件已删除",
            {
                =>
                    a.deletePlugin(ns);
                    ""
            }
        )
    }
    public func actPluginSaveConfig(ns: String, jsonBody: String): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.plugin.cfg",
            "插件配置已保存",
            {
                =>
                    a.savePluginConfig(ns, jsonBody);
                    ""
            }
        )
    }

    // ---- 二次认证（step-up，对齐 Web StepUpDialog）----
    // 高风险动作先打开弹窗完成身份确认，验证成功后再执行 pending 动作。
    public func requestStepUp(purpose: String, action: StepUpPendingAction): Unit {
        let a = api ?? return
        let pendingKind = action.kind
        let pendingArg1 = action.arg1
        let pendingArg2 = action.arg2
        let pendingId = action.id
        stepUpPendingKind.value = pendingKind
        stepUpPendingArg1.value = pendingArg1
        stepUpPendingArg2.value = pendingArg2
        stepUpPendingId.value = pendingId
        stepUpPurpose.value = purpose
        stepUpError.value = ""
        stepUpMethods.value = ArrayList<String>()
        stepUpLoading.value = true
        stepUpSubmitting.value = false
        stepUpOpen.value = true
        let _ = worker.submit("stepup.options", {=> a.stepUpOptions()})
    }

    public func cancelStepUp(): Unit {
        stepUpPendingKind.value = ""
        stepUpPendingArg1.value = ""
        stepUpPendingArg2.value = ""
        stepUpPendingId.value = 0
        stepUpOpen.value = false
        stepUpLoading.value = false
        stepUpSubmitting.value = false
        stepUpError.value = ""
    }

    public func submitStepUpPassword(password: String): Unit {
        let a = api ?? return
        let trimmed = password.trimAscii()
        if (trimmed.size == 0) {
            stepUpError.value = "请输入当前密码"
            return
        }
        stepUpError.value = ""
        stepUpSubmitting.value = true
        let _ = worker.submit("stepup.verify", {
            =>
                a.stepUpVerifyPassword(password);
                "ok"
        })
    }

    public func submitStepUpTotp(code: String, recoveryCode: String): Unit {
        let a = api ?? return
        let codeText = code.trimAscii()
        let recoveryText = recoveryCode.trimAscii()
        if (codeText.size == 0) {
            if (recoveryText.size == 0) {
                stepUpError.value = "请输入验证码或恢复码"
                return
            }
        }
        stepUpError.value = ""
        stepUpSubmitting.value = true
        let _ = worker.submit("stepup.verify", {
            =>
                a.stepUpVerifyTotp(codeText, recoveryText);
                "ok"
        })
    }

    // ---- 账户安全 ----
    public func actChangeCredentials(username: String, password: String): Unit {
        let a = api ?? return
        let changedName = username.size > 0 && username != settings.username
        if (changedName) {
            pendingCredUsername = username
        }
        let _ = submitAct(
            "act.cred",
            "凭据已保存",
            {
                =>
                    if (username.size > 0 && username != settings.username) {
                        a.changeUsername(username)
                    }
                    if (password.size > 0) {
                        a.changePassword(password)
                        pendingCredLogout = true
                    }
                    ""
            }
        )
    }
    public func actTotpDisable(): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.totp.off",
            "双重验证已关闭",
            {
                =>
                    a.totpDisable();
                    ""
            }
        )
    }
    // TOTP 绑定第一步：服务端返回 challengeId/secret/otpauthUri，前端展示手动密钥与 URI。
    public func actTotpEnrollStart(name: String): Unit {
        let a = api ?? return
        let _ = worker.submit("act.totp.start", {=> a.totpEnrollStart(name.trimAscii())})
    }
    // TOTP 绑定第二步：提交验证码，服务端返回一次性恢复码。
    public func actTotpEnrollConfirm(challengeId: String, code: String, name: String): Unit {
        let a = api ?? return
        let _ = worker.submit("act.totp.confirm", {=> a.totpEnrollConfirm(challengeId, code.trimAscii(), name.trimAscii())})
    }
    public func actTotpRegenerate(code: String): Unit {
        let a = api ?? return
        let _ = worker.submit("act.totp.regen", {=> a.totpRegenerate(code.trimAscii())})
    }
    public func actUpdateTokenPermissions(id: Int64, permissions: ArrayList<String>): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.token.perms",
            "Token 权限已更新",
            {
                =>
                    a.updateTokenPermissions(id, permissions);
                    ""
            }
        )
    }
    public func actRevokeSession(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.session.revoke",
            "登录会话已撤销",
            {
                =>
                    a.revokeSession(id);
                    ""
            }
        )
    }
    public func actRevokeOtherSessions(): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.session.revokeothers",
            "其他设备已全部退出",
            {
                =>
                    a.revokeOtherSessions();
                    ""
            }
        )
    }
    public func actCreateToken(name: String): Unit {
        let a = api ?? return
        let _ = worker.submit(
            "act.token.create",
            {
                =>
                    let t = a.createToken(name)
                    "Token已创建: ${t.token}（仅显示一次）"
            }
        )
    }
    public func actCreateTokenWithPermissions(name: String, permissions: ArrayList<String>): Unit {
        let a = api ?? return
        let defs = tokenPermissions.value
        var allSelected = defs.size > 0 && permissions.size == defs.size
        if (allSelected) {
            for (d in defs) {
                if (!permissions.contains(d.key)) {
                    allSelected = false
                }
            }
        }
        // 对齐 Web AuthTokensCard：全选时省略 permissions（服务端默认全部权限）。
        let payload: ?ArrayList<String> = if (allSelected) {
            None
        } else {
            Some(permissions)
        }
        let _ = worker.submit(
            "act.token.create",
            {
                =>
                    let t = a.createToken(name, permissions: payload)
                    "Token已创建: ${t.token}（仅显示一次）"
            }
        )
    }
    public func actRevokeToken(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.token.revoke",
            "Token 已撤销",
            {
                =>
                    a.revokeToken(id);
                    ""
            }
        )
    }
    public func actRevokePasskey(id: Int64): Unit {
        let a = api ?? return
        let _ = submitAct(
            "act.passkey.revoke",
            "Passkey 已删除",
            {
                =>
                    a.revokePasskey(id);
                    ""
            }
        )
    }

    // ==================== AI 助手 ====================

    public func loadAssistantStatus(): Unit {
        let a = api ?? return
        let _ = worker.submit("assistant.status", {=> a.assistantStatus()})
    }

    public func assistantOpenPanel(): Unit {
        if (assistantStatus.value.available) {
            assistantOpen.value = true
        }
    }

    public func assistantClosePanel(): Unit {
        assistantOpen.value = false
    }

    public func assistantTogglePanel(): Unit {
        if (assistantOpen.value) {
            assistantOpen.value = false
        } else {
            assistantOpenPanel()
        }
    }

    public func assistantSetInput(text: String): Unit {
        // 先落局部副本再写 State，规避形参直接赋值被优化掉的问题。
        let textCopy: String = text
        assistantInput.value = textCopy
    }

    public func assistantToggleProcess(id: String): Unit {
        let list = assistantMessages.value
        for (m in list) {
            if (m.id == id) {
                m.processExpanded = !m.processExpanded
            }
        }
        assistantMessages.value = list
    }

    private func assistantPublish(): Unit {
        let list = assistantMessages.value
        assistantMessages.value = list
    }

    private func assistantFindIndex(id: String): Int64 {
        let list = assistantMessages.value
        for (i in 0..list.size) {
            if (list[i].id == id) {
                return i
            }
        }
        -1
    }

    private func assistantCurrentId(): String {
        synchronized(assistantStreamMutex) {
            return assistantStreamingId
        }
    }

    private func settleAssistantSteps(msg: AssistantMessage, status: String): Unit {
        for (s in msg.steps) {
            if (s.status == "running") {
                s.status = status
            }
        }
    }

    private func mergeAssistantAttachments(msg: AssistantMessage, incoming: ArrayList<AssistantAttachment>): Unit {
        for (item in incoming) {
            var exists = false
            for (existing in msg.attachments) {
                if (existing.kind == item.kind && existing.id == item.id) {
                    exists = true
                    break
                }
            }
            if (!exists) {
                msg.attachments.add(item)
            }
        }
    }

    private func assistantApplyStep(msg: AssistantMessage, ev: AssistantStepEvent): Unit {
        if (ev.stage == "thinking") {
            let step = AssistantStep()
            step.kind = "thinking"
            step.round = ev.round
            step.status = "running"
            msg.steps.add(step)
        } else if (ev.stage == "tool_start") {
            for (s in msg.steps) {
                if (s.kind == "thinking" && s.status == "running") {
                    s.status = "done"
                }
            }
            let step = AssistantStep()
            step.kind = "tool"
            step.round = ev.round
            step.tool = ev.tool
            step.arguments = ev.arguments
            step.status = "running"
            msg.steps.add(step)
        } else if (ev.stage == "tool_end") {
            var matched = false
            var i = msg.steps.size - 1
            while (i >= 0) {
                let s = msg.steps[i]
                if (s.kind == "tool" && s.round == ev.round && s.tool == ev.tool && s.status == "running") {
                    s.status = if (ev.ok) {
                        "done"
                    } else {
                        "error"
                    }
                    s.resultPreview = ev.resultPreview
                    matched = true
                    break
                }
                i -= 1
            }
            if (!matched) {
                for (s in msg.steps) {
                    if (s.kind == "thinking" && s.status == "running") {
                        s.status = "done"
                    }
                }
                let step = AssistantStep()
                step.kind = "tool"
                step.round = ev.round
                step.tool = ev.tool
                step.arguments = ev.arguments
                step.status = if (ev.ok) {
                    "done"
                } else {
                    "error"
                }
                step.resultPreview = ev.resultPreview
                msg.steps.add(step)
            }
        }
        mergeAssistantAttachments(msg, ev.attachments)
    }

    private func handleAssistantEvent(kind: String, data: String): Unit {
        let id = assistantCurrentId()
        if (id.size == 0) {
            return
        }
        let idx = assistantFindIndex(id)
        if (idx < 0) {
            return
        }
        let list = assistantMessages.value
        let msg = list[idx]
        if (kind == "step") {
            assistantApplyStep(msg, parseAssistantStepEvent(data))
            assistantPublish()
        } else if (kind == "delta") {
            let chunk = parseAssistantMessageEvent(data, "content", data)
            msg.content += chunk
            settleAssistantSteps(msg, "done")
            assistantPublish()
        } else if (kind == "done") {
            let ev = parseAssistantDoneEvent(data)
            msg.toolCalls = ev.toolCalls
            mergeAssistantAttachments(msg, ev.attachments)
            msg.pending = false
            settleAssistantSteps(msg, "done")
            assistantPublish()
        } else if (kind == "error") {
            let message = parseAssistantMessageEvent(data, "message", "AI request failed")
            msg.error = message
            msg.pending = false
            settleAssistantSteps(msg, "error")
            assistantError.value = message
            assistantSending.value = false
            assistantPublish()
        } else if (kind == "transport_error") {
            msg.error = data
            msg.pending = false
            settleAssistantSteps(msg, "error")
            assistantError.value = data
            assistantSending.value = false
            assistantPublish()
        } else if (kind == "stream_end") {
            if (msg.pending) {
                msg.pending = false
                settleAssistantSteps(msg, "done")
                assistantPublish()
            }
            assistantSending.value = false
        }
    }

    private func assistantStreamLoop(a: LanluApi, body: String, gen: Int64): Unit {
        try {
            a.streamAssistantChat(body, {event, data => postAssistantEvent(gen, event, data)})
        } catch (e: Exception) {
            if (!isAssistantStreamCancelled(gen)) {
                worker.post("assistant:event", Some((gen, "transport_error", e.message)))
            }
        }
        if (!isAssistantStreamCancelled(gen)) {
            worker.post("assistant:event", Some((gen, "stream_end", "")))
        }
    }

    private func postAssistantEvent(gen: Int64, event: String, data: String): Bool {
        if (isAssistantStreamCancelled(gen)) {
            return false
        }
        worker.post("assistant:event", Some((gen, event, data)))
        true
    }

    private func isAssistantStreamCancelled(gen: Int64): Bool {
        synchronized(assistantStreamMutex) {
            assistantStreamCancel || assistantStreamGen != gen
        }
    }

    private func assistantHistoryJson(): String {
        let list = assistantMessages.value
        let indices = ArrayList<Int64>()
        for (i in 0..list.size) {
            let m = list[i]
            if (!m.pending && m.error.size == 0 && (m.role == "user" || m.role == "assistant") &&
                m.content.trimAscii().size > 0) {
                indices.add(i)
            }
        }
        let start = if (indices.size > 12) {
            indices.size - 12
        } else {
            0
        }
        let out = StringBuilder()
        out.append("[")
        var first = true
        var k = start
        while (k < indices.size) {
            let m = list[indices[k]]
            if (!first) {
                out.append(",")
            }
            first = false
            out.append("{\"role\":")
            out.append(jsonQuote(m.role))
            out.append(",\"content\":")
            out.append(jsonQuote(m.content))
            out.append("}")
            k += 1
        }
        out.append("]")
        out.toString()
    }

    private func assistantPageContext(): String {
        let path = match (page.value) {
            case Page.Library => "/"
            case Page.Shelf => "/shelf"
            case Page.Source => "/source"
            case Page.Detail(id) => "/archive?id=" + percentEncode(id)
            case Page.Tank(id) => "/tankoubon?id=" + percentEncode(id)
            case Page.Settings => "/settings"
            case Page.Reader(id, _) => "/reader?id=" + percentEncode(id)
            case Page.Login => "/login"
        }
        if (path == "/") {
            ""
        } else {
            "当前页面路径: " + path
        }
    }

    public func assistantSend(): Unit {
        let text = assistantInput.value.trimAscii()
        if (text.size == 0 || assistantSending.value || !assistantStatus.value.available) {
            return
        }
        let a = api ?? return
        assistantInput.value = ""
        let history = assistantHistoryJson()
        let pageContext = assistantPageContext()
        let body = "{\"message\":" + jsonQuote(text) + ",\"pageContext\":" + jsonQuote(pageContext) +
            ",\"history\":" + history + "}"
        assistantSequence += 1
        let seq = assistantSequence
        let userMsg = AssistantMessage()
        userMsg.id = "user-${seq}"
        userMsg.role = "user"
        userMsg.content = text
        let assistantMsg = AssistantMessage()
        assistantMsg.id = "assistant-${seq}"
        assistantMsg.role = "assistant"
        assistantMsg.pending = true
        let list = assistantMessages.value
        list.add(userMsg)
        list.add(assistantMsg)
        assistantMessages.value = list
        assistantSending.value = true
        assistantError.value = ""
        let gen = synchronized(assistantStreamMutex) {
            assistantStreamCancel = true
            assistantStreamGen += 1
            assistantStreamCancel = false
            assistantStreamingId = assistantMsg.id
            assistantStreamGen
        }
        let _ = spawn {
            assistantStreamLoop(a, body, gen)
        }
    }

    public func assistantCancel(): Unit {
        synchronized(assistantStreamMutex) {
            assistantStreamCancel = true
            assistantStreamGen += 1
            assistantStreamingId = ""
        }
        assistantSending.value = false
        let list = assistantMessages.value
        let next = ArrayList<AssistantMessage>()
        for (m in list) {
            if (m.pending && m.content.trimAscii().size == 0) {
                continue
            }
            if (m.pending) {
                m.pending = false
                settleAssistantSteps(m, "done")
            }
            next.add(m)
        }
        assistantMessages.value = next
    }

    public func assistantClearMessages(): Unit {
        synchronized(assistantStreamMutex) {
            assistantStreamCancel = true
            assistantStreamGen += 1
            assistantStreamingId = ""
        }
        assistantSending.value = false
        assistantError.value = ""
        assistantMessages.value = ArrayList<AssistantMessage>()
    }

    public func assistantResetSession(): Unit {
        assistantClearMessages()
        assistantOpen.value = false
        assistantInput.value = ""
        assistantStatus.value = AssistantStatus()
    }

    // 统计信息词云点击：携标签回书库搜索（对齐 frontend 词云跳 /?q= 的行为）。
    // 沿用详情页标签 chip 的既有链路：写 searchText → submitFilter 收束查询 → 切回书库页。
    public func searchFromSettings(tag: String): Unit {
        searchText.value = tag
        submitFilter()
        navigate(Page.Library)
    }
}
