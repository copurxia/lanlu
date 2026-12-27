package lcodec

import std.env.getVariable
import std.fs.{Directory, File, OpenMode, Path, remove}
import std.math.sqrt
import std.sync.Mutex

// 块拷贝：替代逐字节 CPointer 读写循环，将 libvips 原生内存一次性拷进仓颉数组
// （同服务端 vips_convert_utils.cj 的 proven 用法）。
foreign func memcpy(dest: CPointer<UInt8>, src: CPointer<UInt8>, n: UIntNative): CPointer<Unit>

// vips_init 全进程只允许一次，用 Mutex + 三态标记守卫（沿用原 vips_transcode.cj 的守卫）。
private let vipsMutex = Mutex()
private var vipsReady: ?Bool = None

private func ensureVips(): Unit {
    synchronized(vipsMutex) {
        match (vipsReady) {
            case Some(true) => return
            case Some(false) => throw Exception("libvips 初始化失败")
            case None =>
                let nameC = unsafe { LibC.mallocCString("lanlu-client-next") }
                let rc = VipsApi.initialize(nameC)
                unsafe { LibC.free(nameC) }
                if (rc != 0) {
                    vipsReady = Some(false)
                    throw Exception("libvips 初始化失败: ${VipsApi.takeErrorString()}")
                }
                // 与解码池线程数（worker.cj DECODE_THREADS=4）对齐：libvips 内部并发
                // 过高会与多个解码 worker 叠加造成 CPU 过度订阅（P1.6 流水线）。
                // 4 worker × vips 并发 2 = 8 线程，不超过 8 核物理上限。
                VipsApi.setConcurrency(2)
                vipsReady = Some(true)
        }
    }
}

// vips 解码产物（原生内存版）：RGBA 像素（R,G,B,A 字节序，长度 == width*height*4）直接
// 保存在 libvips 分配的内存中，不再 memcpy 成整图 Array<UInt8>。指针所有权唯一：
// close() 幂等释放（vips_free）；释放点覆盖被替换/淘汰/上传完成/清缓存/退出等全部路径。
// 所有权转移纪律：工作线程创建，UI 线程经 stageNativePixelImage 接管后由 cui 释放。
public class NativeDecodedImage {
    public let width: Int32
    public let height: Int32
    public let size: Int64
    private var ptr: ?CPointer<UInt8> = None
    // 像素缓冲归属：true=libvips 分配（g_free）；false=系统解码器/纯仓颉/libavif 分配（free）。
    private let vipsOwned: Bool

    public init(width: Int32, height: Int32, ptr: CPointer<UInt8>, size: Int64, vipsOwned!: Bool = true) {
        this.width = width
        this.height = height
        this.size = size
        this.ptr = Some(ptr)
        this.vipsOwned = vipsOwned
    }

    // 底层指针；已释放时返回空指针（调用方按需防御）。
    public func pointer(): CPointer<UInt8> {
        match (ptr) {
            case Some(p) => p
            case None => CPointer<UInt8>()
        }
    }

    public func isClosed(): Bool {
        ptr.isNone()
    }

    // 幂等释放：已释放则忽略。UI 线程调用（cui 的 staged 释放路径）。
    public func close(): Unit {
        match (ptr) {
            case Some(p) =>
                if (vipsOwned) {
                    VipsApi.free(CPointer<Unit>(p))
                } else {
                    freeRgba(p)
                }
                ptr = None
            case None => ()
        }
    }

    // 一次性拷回仓颉数组：仅测试断言/兼容旧行为用，主链路不得调用（会产生整图数组）。
    public func copyPixels(): Array<UInt8> {
        let out = Array<UInt8>(size, repeat: 0u8)
        match (ptr) {
            case Some(p) =>
                unsafe {
                    let handle = acquireArrayRawData(out)
                    memcpy(handle.pointer, p, UIntNative(size))
                    releaseArrayRawData(handle)
                }
            case None => ()
        }
        out
    }
}

// 任意格式图片文件 → 原生 RGBA 内存。失败抛异常（信息带 vips 错误串）。
// 管线：imageNewFromFile（JPEG/WebP 且需缩小时按档位带 [shrink=N]/[scale=N] loader
// 选项重开，解码期 DCT/libwebp 缩放）→ （可选）vips_resize 缩到档位 → autorot（按 EXIF
// 方向转正）→ colourspace(sRGB) → castUchar → bands 归一到 4 波段 → writeToMemory → 拷进
// Array<UInt8>。
// maxDimension > 0 且原图最长边超出时按比例缩小到该上限（不放大）；磁盘缓存仍存
// 原始字节，缩小只发生在解码期，不同展示尺寸共用同一磁盘缓存条目。
// 仅在工作线程调用（vips 解码是 CPU 重活，UI 线程纪律见 model.startImageTask）。
// 系统解码器路径（OHOS）：直连 ImageSource；G8 起把 maxDimension 作为 desiredSize 交给
// 解码器（解码期缩放，省去全尺寸像素与一次仓颉双线性拷贝）。系统不支持/取不到源尺寸时
// decodeRgba 内部自动退回全尺寸，下面的双线性分支继续兜底（此时才真正执行缩放）。
private func tryDecodeWithSystem(path: String, maxDimension: Int32): ?NativeDecodedImage {
    if (!SystemImageDecoder.available()) {
        return None
    }
    match (SystemImageDecoder.decodeRgba(path, maxDimension: maxDimension)) {
        case Some(d) => Some(finishSystemDecoded(d, maxDimension))
        case None => None
    }
}

// 系统/libavif 解码结果 → NativeDecodedImage：后端没有"解码期缩档"（或老 API 缺符号）时，
// 在这里用仓颉双线性缩放兜底到 maxDimension（与 vips 路径同语义：等比、不放大）。
// 所有权：直接把 d.pixels 交给 NativeDecodedImage，缩放成功时先释放旧缓冲。
private func finishSystemDecoded(d: SystemDecoded, maxDimension: Int32): NativeDecodedImage {
    var w = d.width
    var h = d.height
    var ptr = d.pixels
    if (maxDimension > 0) {
        let longest = max(Int64(w), Int64(h))
        if (longest > Int64(maxDimension)) {
            let scale = Float64(maxDimension) / Float64(longest)
            let dw = max(Int32(1), Int32(Float64(w) * scale))
            let dh = max(Int32(1), Int32(Float64(h) * scale))
            let scaled = resizeRgbaBilinear(ptr, w, h, dw, dh)
            if (!scaled.isNull()) {
                freeRgba(ptr)
                ptr = scaled
                w = dw
                h = dh
            }
        }
    }
    let size = Int64(w) * Int64(h) * 4
    NativeDecodedImage(w, h, ptr, size, vipsOwned: false)
}

// libavif 直连回退（AVIF 系统解码器不支持的分支：4:4:4 / 12-bit）。
private func tryDecodeWithAvif(path: String, maxDimension: Int32): ?NativeDecodedImage {
    match (AvifBackend.decodeRgba(path)) {
        case Some(d) => Some(finishSystemDecoded(d, maxDimension))
        case None => None
    }
}

public func decodeFileToRgba(path: String, maxDimension!: Int32 = 0): NativeDecodedImage {
    // OHOS：优先直连系统解码器（不走 vips）；系统不支持的 AVIF 分支再走随包的 libavif。
    if (SystemImageDecoder.available()) {
        match (tryDecodeWithSystem(path, maxDimension)) {
            case Some(img) => return img
            case None => ()
        }
        let fmt = sniffImageFormat(path)
        if (fmt == SniffedImageFormat.Avif || fmt == SniffedImageFormat.Heif) {
            match (tryDecodeWithAvif(path, maxDimension)) {
                case Some(img) => return img
                case None => ()
            }
        }
        throw Exception("系统解码失败(format=${sniffedImageFormatName(fmt)}): " +
            SystemImageDecoder.lastError + " / libavif: " +
            (if (AvifBackend.available()) { AvifBackend.lastError } else { AvifBackend.unavailableReason() }))
    }
    ensureVips()
    let fmtName = sniffedImageFormatName(sniffImageFormat(path))
    var inImg: VipsImagePtr = CPointer<VipsImage>()
    try {
        let inC = unsafe { LibC.mallocCString(path) }
        inImg = VipsApi.imageNewFromFile(inC)
        unsafe { LibC.free(inC) }
        // OHOS 系统解码器错误串完整，桌面 vips 走这里；失败时带魔数嗅探结果，
        // UI/日志能直接看出是哪类格式落在不支持的后端（如 avif）。
        if (inImg.isNull()) {
            throw Exception("vips 解码失败(format=${fmtName}): ${VipsApi.takeErrorString()}")
        }
        inImg = applyShrinkOnLoad(path, inImg, maxDimension)
        vipsPipelineToRgba(inImg, maxDimension, fmtName)
    } finally {
        // VipsApi.unref 内部自带空指针判断；未走到的步骤保持空指针，自然跳过。
        VipsApi.unref(inImg)
    }
}

public func decodeBytesToRgba(bytes: Array<UInt8>, maxDimension!: Int32 = 0): NativeDecodedImage {
    // 内存字节（内嵌资源 = 顶栏/登录卡 logo、网络直收的字节）→ RGBA。
    // 全仓唯一的内存字节解码入口：任何 UI/框架层都不得自带解码器。
    //
    // 后端顺序（2026-11-18 真机"logo 仍空白"后调整）：
    //   设备：**先落临时文件走文件入口**——那是封面/阅读页长期验证过的通路；
    //         字节直连（OH_ImageSourceNative_CreateFromData）只作兜底。
    //         宁可多一次 4KB 临时文件写，也不要一条未在真机验证过的解码分支。
    //   桌面：vips 的内存缓冲入口（无 IO）优先，失败再落文件。
    if (bytes.size == 0) {
        throw Exception("解码失败(字节): 空缓冲")
    }
    let fmtName = sniffedImageFormatName(sniffImageFormatBytes(bytes))
    if (SystemImageDecoder.available()) {
        let fileError = try {
            return decodeViaTempFile(bytes, maxDimension)
        } catch (e: Exception) {
            e.message
        }
        try {
            match (SystemImageDecoder.decodeRgbaBytes(bytes, maxDimension: maxDimension)) {
                case Some(d) => return finishSystemDecoded(d, maxDimension)
                case None => throw Exception("系统字节解码失败: " + SystemImageDecoder.lastError)
            }
        } catch (e: Exception) {
            throw Exception("解码失败(字节, format=" + fmtName + "): 文件入口(" + fileError +
                ")；字节入口(" + e.message + ")")
        }
    }
    ensureVips()
    var bufferError = ""
    if (!VipsApi.supportsBufferDecode()) {
        bufferError = "后端缺少 vips_image_new_from_buffer" + VipsApi.unavailableReason()
    } else {
        // libvips 不拷贝缓冲区：把仓颉数组钉住（pin）到整条管线结束，之后才放手。
        let handle = unsafe { acquireArrayRawData(bytes) }
        try {
            let inImg = VipsApi.imageNewFromBuffer(CPointer<Unit>(handle.pointer), UIntNative(bytes.size))
            if (inImg.isNull()) {
                bufferError = "vips buffer 解码失败: " + VipsApi.takeErrorString()
            } else {
                try {
                    return vipsPipelineToRgba(inImg, maxDimension, fmtName)
                } finally {
                    VipsApi.unref(inImg)
                }
            }
        } catch (e: Exception) {
            bufferError = e.message
        } finally {
            unsafe { releaseArrayRawData(handle) }
        }
    }
    try {
        return decodeViaTempFile(bytes, maxDimension)
    } catch (e: Exception) {
        throw Exception("解码失败(字节, format=" + fmtName + "): 内存入口(" + bufferError +
            ")；临时文件回退也失败(" + e.message + ")")
    }
}

// 字节兜底通路：写临时文件 → decodeFileToRgba → 清理。仅内存入口失败时走。
private func decodeViaTempFile(bytes: Array<UInt8>, maxDimension: Int32): NativeDecodedImage {
    let dir = createDecodeTempDir()
    let path = "${dir}/bytes.img"
    try {
        File.writeTo(Path(path), bytes)
        decodeFileToRgba(path, maxDimension: maxDimension)
    } finally {
        try {
            remove(Path(path))
        } catch (_: Exception) {}
        try {
            remove(dir, recursive: true)
        } catch (_: Exception) {}
    }
}

// 临时目录基址：TMPDIR → HOME → 当前目录（设备上 HOME 可写，桌面两者都可用）。
private func createDecodeTempDir(): Path {
    let base = match (getVariable("TMPDIR")) {
        case Some(v) => if (v.size > 0) {
            Path(v)
        } else {
            decodeTempBase()
        }
        case None => decodeTempBase()
    }
    try {
        Directory.createTemp(base)
    } catch (_: Exception) {
        Directory.createTemp(Path("."))
    }
}

private func decodeTempBase(): Path {
    match (getVariable("HOME")) {
        case Some(h) => if (h.size > 0) { Path(h) } else { Path(".") }
        case None => Path(".")
    }
}

// 已打开的 vips 图像 → 紧凑 RGBA：resize 档位 → autorot（EXIF 方向）→ sRGB → uchar →
// 波段归一到 4（RGBA）→ 写内存。文件与字节两个入口共用。
// 所有权：`inImg` 仍归调用方（本函数不 unref 它），中间句柄在 finally 统一释放。
private func vipsPipelineToRgba(inImg: VipsImagePtr, maxDimension: Int32, formatName: String): NativeDecodedImage {
    var resizedImg: VipsImagePtr = CPointer<VipsImage>()
    var rotImg: VipsImagePtr = CPointer<VipsImage>()
    var iccImg: VipsImagePtr = CPointer<VipsImage>()
    var srgbImg: VipsImagePtr = CPointer<VipsImage>()
    var u8Img: VipsImagePtr = CPointer<VipsImage>()
    var normImg: VipsImagePtr = CPointer<VipsImage>()
    var mem = CPointer<Unit>()
    try {
        // 可选缩小解码：最长边超过 maxDimension 时按比例缩（封面/阅读页省内存与解码耗时）。
        var src = inImg
        if (maxDimension > 0) {
            let w0 = VipsApi.imageWidth(inImg)
            let h0 = VipsApi.imageHeight(inImg)
            if (w0 <= 0 || h0 <= 0) { throw Exception("vips 尺寸非法: ${w0}x${h0}") }
            let longest = max(Int64(w0), Int64(h0))
            if (longest > Int64(maxDimension)) {
                let scale = Float64(maxDimension) / Float64(longest)
                let resizeRc = VipsApi.resize(inImg, CPointer<VipsImagePtr>(inout resizedImg), scale)
                if (resizeRc != 0 || resizedImg.isNull()) {
                    throw Exception("vips resize 失败: ${VipsApi.takeErrorString()}")
                }
                src = resizedImg
            }
        }

        let rotRc = VipsApi.autorot(src, CPointer<VipsImagePtr>(inout rotImg))
        if (rotRc != 0 || rotImg.isNull()) { throw Exception("vips autorot 失败: ${VipsApi.takeErrorString()}") }

        // 内嵌 ICC profile 必须显式应用：解码器把带 profile 的图也标成 sRGB，
        // 下面的 colourspace 对它是空操作，XYB/AdobeRGB 之类会原样漏成 sRGB（发绿）。
        var base = rotImg
        if (VipsApi.hasIccProfile(rotImg)) {
            let iccRc = VipsApi.iccTransformToSrgb(rotImg, CPointer<VipsImagePtr>(inout iccImg))
            if (iccRc == 0 && !iccImg.isNull()) {
                base = iccImg
            } else {
                // profile 损坏不该让整页解码失败：丢弃错误，退回未变换像素。
                let _ = VipsApi.takeErrorString()
                VipsApi.unref(iccImg)
                iccImg = CPointer<VipsImage>()
            }
        }

        let csRc = VipsApi.colourspaceSRgb(base, CPointer<VipsImagePtr>(inout srgbImg))
        if (csRc != 0 || srgbImg.isNull()) { throw Exception("vips colourspace 失败: ${VipsApi.takeErrorString()}") }

        let castRc = VipsApi.castUChar(srgbImg, CPointer<VipsImagePtr>(inout u8Img))
        if (castRc != 0 || u8Img.isNull()) { throw Exception("vips cast_uchar 失败: ${VipsApi.takeErrorString()}") }

        // bands 归一到 RGBA 四波段。
        let bands = VipsApi.imageBands(u8Img)
        if (bands == 4) {
            normImg = u8Img
            u8Img = CPointer<VipsImage>() // 所有权移交 normImg，finally 不得重复 unref
        } else if (bands == 3) {
            let rc = VipsApi.bandjoinConstAlpha255(u8Img, CPointer<VipsImagePtr>(inout normImg))
            if (rc != 0 || normImg.isNull()) { throw Exception("vips 补 alpha 失败: ${VipsApi.takeErrorString()}") }
        } else if (bands == 1) {
            normImg = greyToRgba(u8Img)
        } else if (bands == 2) {
            normImg = greyAlphaToRgba(u8Img)
        } else if (bands > 4) {
            normImg = takeFirst4Bands(u8Img)
        } else {
            throw Exception("vips 波段数非法: ${bands}")
        }

        let w = VipsApi.imageWidth(normImg)
        let h = VipsApi.imageHeight(normImg)
        if (w <= 0 || h <= 0) { throw Exception("vips 尺寸非法: ${w}x${h}") }

        var size: UIntNative = 0
        mem = VipsApi.writeToMemory(normImg, CPointer<UIntNative>(inout size))
        if (mem.isNull() || size == 0) { throw Exception("vips 写内存失败: ${VipsApi.takeErrorString()}") }
        let n = Int64(size)
        let expected = Int64(w) * Int64(h) * 4
        if (n != expected) { throw Exception("vips RGBA 字节数不符: ${n} != ${expected} (format=${formatName})") }

        // 所有权移交给 NativeDecodedImage：mem 置空，finally 不再释放。
        let img = NativeDecodedImage(w, h, CPointer<UInt8>(mem), n)
        mem = CPointer<Unit>()
        return img
    } finally {
        VipsApi.unref(resizedImg)
        VipsApi.unref(rotImg)
        VipsApi.unref(iccImg)
        VipsApi.unref(srgbImg)
        VipsApi.unref(u8Img)
        VipsApi.unref(normImg)
        VipsApi.free(mem)
    }
}

// shrink-on-load（#7）：JPEG 走 DCT 缩放（loader 选项 shrink=2/4/8），WebP 走 libwebp
// 解码期缩放（scale=2/4/8），按目标档位选最大 2 幂因子先缩——避免全尺寸解码，
// JPEG/WebP 可获 4-8 倍解码加速；其余格式（PNG 等）loader 没有缩档选项，原样返回。
// vips 是惰性管线：上面的打开只读头部，带选项重开才真正决定解码分辨率。
// 所有权：被替换的旧句柄在这里 unref，调用方只需要管返回值。
private func applyShrinkOnLoad(path: String, src: VipsImagePtr, maxDimension: Int32): VipsImagePtr {
    if (maxDimension <= 0) {
        return src
    }
    let w0 = VipsApi.imageWidth(src)
    let h0 = VipsApi.imageHeight(src)
    if (w0 <= 0 || h0 <= 0) { throw Exception("vips 尺寸非法: ${w0}x${h0}") }
    let longest = max(Int64(w0), Int64(h0))
    if (longest <= Int64(maxDimension)) {
        return src
    }
    let (shrink, shrinkOpt) = shrinkOnLoadOption(path, longest, maxDimension)
    if (shrink <= 1) {
        return src
    }
    let optC = unsafe { LibC.mallocCString("${path}[${shrinkOpt}=${shrink}]") }
    let shrunk = VipsApi.imageNewFromFile(optC)
    unsafe { LibC.free(optC) }
    if (shrunk.isNull()) {
        // 重开失败会在 vips 错误缓冲区留下记录，清掉以免污染后续真实错误的文案。
        let _ = VipsApi.takeErrorString()
        return src
    }
    VipsApi.unref(src)
    shrunk
}

// backdrop 解码：加载文件 → vips_resize 缩到 targetWidth 像素宽（保持比例）→ vips_gaussblur
// 真高斯模糊 → 后续管线同 decodeFileToRgba。仅在工作线程调用。用于详情页 backdrop 模糊背景：
// 旧实现只缩到 ~48px 宽靠 SDL Linear 放大得到"模糊"，高对比内容（漫画线稿）会糊成脏块；
// 改为中间尺寸（~256px）+ sigma 高斯模糊，质感对齐原型 filter: blur(36px)。
// blurSigma 为高斯核 sigma（中间图像素单位），0 表示不模糊（回退旧行为的逃生口）。
public func decodeBackdrop(path: String, targetWidth: Int32, blurSigma!: Float64 = 8.0): NativeDecodedImage {
    // OHOS：系统解码 + 纯仓颉缩放/模糊（vips_resize / vips_gaussblur 的等价实现）。
    if (SystemImageDecoder.available()) {
        var decoded: ?SystemDecoded = SystemImageDecoder.decodeRgba(path)
        if (decoded.isNone()) {
            let fmt = sniffImageFormat(path)
            if (fmt == SniffedImageFormat.Avif || fmt == SniffedImageFormat.Heif) {
                decoded = AvifBackend.decodeRgba(path)
            }
        }
        match (decoded) {
            case Some(d) =>
                var w = d.width
                var h = d.height
                var ptr = d.pixels
                if (targetWidth > 0 && w != targetWidth) {
                    let scale = Float64(targetWidth) / Float64(w)
                    let dh = max(Int32(1), Int32(Float64(h) * scale))
                    let scaled = resizeRgbaBilinear(ptr, w, h, targetWidth, dh)
                    if (!scaled.isNull()) {
                        freeRgba(ptr)
                        ptr = scaled
                        w = targetWidth
                        h = dh
                    }
                }
                if (blurSigma > 0.0) {
                    let blurred = blurRgbaNative(ptr, w, h, blurSigma)
                    if (!blurred.isNull()) {
                        freeRgba(ptr)
                        ptr = blurred
                    }
                }
                let size = Int64(w) * Int64(h) * 4
                return NativeDecodedImage(w, h, ptr, size, vipsOwned: false)
            case None => ()
        }
        throw Exception("系统解码失败(format=${sniffedImageFormatName(sniffImageFormat(path))}): " +
            SystemImageDecoder.lastError)
    }
    ensureVips()
    var inImg: VipsImagePtr = CPointer<VipsImage>()
    var resizedImg: VipsImagePtr = CPointer<VipsImage>()
    var blurImg: VipsImagePtr = CPointer<VipsImage>()
    var rotImg: VipsImagePtr = CPointer<VipsImage>()
    var iccImg: VipsImagePtr = CPointer<VipsImage>()
    var srgbImg: VipsImagePtr = CPointer<VipsImage>()
    var u8Img: VipsImagePtr = CPointer<VipsImage>()
    var normImg: VipsImagePtr = CPointer<VipsImage>()
    var mem = CPointer<Unit>()
    try {
        // 1. 加载原始文件
        let inC = unsafe { LibC.mallocCString(path) }
        inImg = VipsApi.imageNewFromFile(inC)
        unsafe { LibC.free(inC) }
        // 系统解码器/桌面 libvips 的错误信息有限：失败时带上魔数嗅探结果，
        // UI/日志能直接看出是哪类格式落在不支持的后端（如 avif）。
        if (inImg.isNull()) {
            throw Exception("vips 解码失败(format=${sniffedImageFormatName(sniffImageFormat(path))}): ${VipsApi.takeErrorString()}")
        }

        // 2. 缩放到 targetWidth 宽（scale = target / originalWidth，保比例）
        let w = VipsApi.imageWidth(inImg)
        if (w <= 0) { throw Exception("vips 尺寸非法: ${w}") }
        let scale = Float64(targetWidth) / Float64(w)
        let resizeRc = VipsApi.resize(inImg, CPointer<VipsImagePtr>(inout resizedImg), scale)
        if (resizeRc != 0 || resizedImg.isNull()) {
            throw Exception("vips resize 失败: ${VipsApi.takeErrorString()}")
        }

        // 3. 真高斯模糊（sigma > 0 时）：在中间尺寸上模糊，放大后保持柔和。
        //    libblur 可用时在最后的 RGBA 缓冲上做（见第 5 步），这里只在回落时调 vips。
        let useNativeBlur = blurSigma > 0.0 && nativeBlurAvailable()
        var src = resizedImg
        if (blurSigma > 0.0 && !useNativeBlur) {
            let blurRc = VipsApi.gaussblur(resizedImg, CPointer<VipsImagePtr>(inout blurImg), blurSigma)
            if (blurRc != 0 || blurImg.isNull()) {
                throw Exception("vips gaussblur 失败: ${VipsApi.takeErrorString()}")
            }
            src = blurImg
        }

        // 4. autorot → colourspace → cast → normalize bands（同 decodeFileToRgba 管线）
        let rotRc = VipsApi.autorot(src, CPointer<VipsImagePtr>(inout rotImg))
        if (rotRc != 0 || rotImg.isNull()) { throw Exception("vips autorot 失败: ${VipsApi.takeErrorString()}") }

        // 内嵌 ICC profile 必须显式应用（与 vipsPipelineToRgba 同理）。
        var base = rotImg
        if (VipsApi.hasIccProfile(rotImg)) {
            let iccRc = VipsApi.iccTransformToSrgb(rotImg, CPointer<VipsImagePtr>(inout iccImg))
            if (iccRc == 0 && !iccImg.isNull()) {
                base = iccImg
            } else {
                let _ = VipsApi.takeErrorString()
                VipsApi.unref(iccImg)
                iccImg = CPointer<VipsImage>()
            }
        }

        let csRc = VipsApi.colourspaceSRgb(base, CPointer<VipsImagePtr>(inout srgbImg))
        if (csRc != 0 || srgbImg.isNull()) { throw Exception("vips colourspace 失败: ${VipsApi.takeErrorString()}") }

        let castRc = VipsApi.castUChar(srgbImg, CPointer<VipsImagePtr>(inout u8Img))
        if (castRc != 0 || u8Img.isNull()) { throw Exception("vips cast_uchar 失败: ${VipsApi.takeErrorString()}") }

        let bands = VipsApi.imageBands(u8Img)
        if (bands == 4) {
            normImg = u8Img
            u8Img = CPointer<VipsImage>()
        } else if (bands == 3) {
            let rc = VipsApi.bandjoinConstAlpha255(u8Img, CPointer<VipsImagePtr>(inout normImg))
            if (rc != 0 || normImg.isNull()) { throw Exception("vips 补 alpha 失败: ${VipsApi.takeErrorString()}") }
        } else if (bands == 1) {
            normImg = greyToRgba(u8Img)
        } else if (bands == 2) {
            normImg = greyAlphaToRgba(u8Img)
        } else if (bands > 4) {
            normImg = takeFirst4Bands(u8Img)
        } else {
            throw Exception("vips 波段数非法: ${bands}")
        }

        let bw = VipsApi.imageWidth(normImg)
        let bh = VipsApi.imageHeight(normImg)
        if (bw <= 0 || bh <= 0) { throw Exception("vips 尺寸非法: ${bw}x${bh}") }

        var size: UIntNative = 0
        mem = VipsApi.writeToMemory(normImg, CPointer<UIntNative>(inout size))
        if (mem.isNull() || size == 0) { throw Exception("vips 写内存失败: ${VipsApi.takeErrorString()}") }
        let n = Int64(size)
        let expected = Int64(bw) * Int64(bh) * 4
        if (n != expected) { throw Exception("vips RGBA 字节数不符: ${n} != ${expected}") }

        // 5. libblur 原地模糊（RGBA 紧凑缓冲，已完成方向/色彩空间/补 alpha）
        if (useNativeBlur) {
            let px = CPointer<UInt8>(mem)
            if (!nativeBlurInto(px, px, bw, bh, blurSigma)) {
                throw Exception("libblur 模糊失败")
            }
        }

        // 所有权移交给 NativeDecodedImage：mem 置空，finally 不再释放。
        let img = NativeDecodedImage(bw, bh, CPointer<UInt8>(mem), n)
        mem = CPointer<Unit>()
        return img
    } finally {
        VipsApi.unref(inImg)
        VipsApi.unref(resizedImg)
        VipsApi.unref(blurImg)
        VipsApi.unref(rotImg)
        VipsApi.unref(iccImg)
        VipsApi.unref(srgbImg)
        VipsApi.unref(u8Img)
        VipsApi.unref(normImg)
        VipsApi.free(mem)
    }
}

// 封面圆角（asset: key 专用）：直接修改原生 RGBA 内存的 alpha——把四角（半径≈7.2%
// 短边）以外的像素 alpha 清零、1px 羽化带按覆盖率衰减。纹理混合模式下透明角露出页面
// 底得到真圆角封面。在工作线程（解码后、返回前）调用，避免 UI dispatch() 遍历整张
// 封面像素；阅读页（page: key）不处理。
public func roundCoverAlphaNative(d: NativeDecodedImage): Unit {
    let w = Int64(d.width)
    let h = Int64(d.height)
    let r = Float64(min(w, h)) * 0.072
    if (r < 2.0) {
        return
    }
    let ri = Int64(r) + 1
    let ptr = d.pointer()
    if (ptr.isNull()) {
        return
    }
    for (cy in 0..ri) {
        for (cx in 0..ri) {
            // 角弧圆心在各角内侧 (r, r) 处；dist > r 的像素在圆角之外。
            let dist = sqrt((r - Float64(cx)) * (r - Float64(cx)) + (r - Float64(cy)) * (r - Float64(cy)))
            if (dist > r + 0.5) {
                setCornerAlphaNative(ptr, cx, cy, w, h, 0u8)
            } else if (dist > r - 0.5) {
                // 1px 羽化带：按覆盖率衰减 alpha，边缘无锯齿。
                let coverage = r + 0.5 - dist
                setCornerAlphaScaledNative(ptr, cx, cy, w, h, coverage)
            }
        }
    }
}

// 四角镜像像素的 alpha 置为给定值（原生指针直写）。
private func setCornerAlphaNative(ptr: CPointer<UInt8>, cx: Int64, cy: Int64, w: Int64, h: Int64, a: UInt8): Unit {
    let xs = [cx, w - 1 - cx]
    let ys = [cy, h - 1 - cy]
    for (y in ys) {
        for (x in xs) {
            unsafe { (ptr + (y * w + x) * 4 + 3).write(a) }
        }
    }
}

// 四角镜像像素的 alpha 按覆盖率缩放（羽化，原生指针直写）。
private func setCornerAlphaScaledNative(ptr: CPointer<UInt8>, cx: Int64, cy: Int64, w: Int64, h: Int64,
    coverage: Float64): Unit {
    let xs = [cx, w - 1 - cx]
    let ys = [cy, h - 1 - cy]
    for (y in ys) {
        for (x in xs) {
            let i = (y * w + x) * 4 + 3
            let cur = unsafe { (ptr + i).read() }
            unsafe { (ptr + i).write(UInt8(Float64(cur) * coverage)) }
        }
    }
}

// JPEG 魔数（FF D8 FF）嗅探：缓存条目是 .img 后缀（内容可为任意编码），不能按扩展名
// 判断 loader；只读前 3 字节，失败（文件不可读/过短）按非 JPEG 处理（走原 resize 路径）。
private func isJpegFile(path: String): Bool {
    try {
        let f = File(Path(path), OpenMode.Read)
        var head = Array<UInt8>(3, repeat: 0u8)
        let n = try {
            f.read(head)
        } finally {
            f.close()
        }
        return n >= 3 && head[0] == 0xFFu8 && head[1] == 0xD8u8 && head[2] == 0xFFu8
    } catch (_: Exception) {
        return false
    }
}

// WebP 魔数嗅探：RIFF 容器（"RIFF"...."WEBP"），需读前 12 字节；失败按非 WebP 处理。
private func isWebpFile(path: String): Bool {
    try {
        let f = File(Path(path), OpenMode.Read)
        var head = Array<UInt8>(12, repeat: 0u8)
        let n = try {
            f.read(head)
        } finally {
            f.close()
        }
        return n >= 12 && head[0] == 0x52u8 && head[1] == 0x49u8 && head[2] == 0x46u8 && head[3] == 0x46u8 &&
            head[8] == 0x57u8 && head[9] == 0x45u8 && head[10] == 0x42u8 && head[11] == 0x50u8
    } catch (_: Exception) {
        return false
    }
}

// shrink-on-load 档位与 loader 选项名：按目标档位选最大 2 幂因子（2/4/8），shrunk 最长边
// 不得低于 maxDimension，否则缩小过度、最终 resize 就得放大（糊）。JPEG 用 shrink=（DCT
// 缩放），WebP 用 scale=（libwebp 解码期缩放，取值同为 2 幂 2/4/8）；其余格式（PNG 等）
// 无此能力，恒返回 (1, "")（不启用 shrink-on-load）。
private func shrinkOnLoadOption(path: String, longest: Int64, maxDimension: Int32): (Int64, String) {
    let optName = if (isJpegFile(path)) {
        "shrink"
    } else if (isWebpFile(path)) {
        "scale"
    } else {
        return (1, "")
    }
    var shrink: Int64 = 1
    while (shrink < 8 && longest / (shrink * 2) >= Int64(maxDimension)) {
        shrink *= 2
    }
    (shrink, optName)
}

// 1 波段（灰度）→ RGBA：灰度通道三复制成 RGB，再补常数 alpha 255。
private func greyToRgba(img: VipsImagePtr): VipsImagePtr {
    var rgb: VipsImagePtr = CPointer<VipsImage>()
    var rgba: VipsImagePtr = CPointer<VipsImage>()
    let arr = unsafe { LibC.malloc<VipsImagePtr>(count: 3) }
    unsafe {
        (arr + 0).write(img)
        (arr + 1).write(img)
        (arr + 2).write(img)
    }
    let joinRc = VipsApi.bandjoin(arr, CPointer<VipsImagePtr>(inout rgb), 3)
    unsafe { LibC.free(arr) }
    if (joinRc != 0 || rgb.isNull()) { throw Exception("vips 灰度转 RGB 失败: ${VipsApi.takeErrorString()}") }
    let alphaRc = VipsApi.bandjoinConstAlpha255(rgb, CPointer<VipsImagePtr>(inout rgba))
    VipsApi.unref(rgb)
    if (alphaRc != 0 || rgba.isNull()) { throw Exception("vips 补 alpha 失败: ${VipsApi.takeErrorString()}") }
    return rgba
}

// 2 波段（灰度+alpha）→ RGBA：灰度三复制 + 保留原 alpha（同服务端 normalizeToRgbaU8）。
private func greyAlphaToRgba(img: VipsImagePtr): VipsImagePtr {
    var grey: VipsImagePtr = CPointer<VipsImage>()
    var alpha: VipsImagePtr = CPointer<VipsImage>()
    var rgba: VipsImagePtr = CPointer<VipsImage>()
    try {
        let greyRc = VipsApi.extractBand(img, CPointer<VipsImagePtr>(inout grey), 0)
        if (greyRc != 0 || grey.isNull()) { throw Exception("vips 抽灰度波段失败: ${VipsApi.takeErrorString()}") }
        let alphaRc = VipsApi.extractBand(img, CPointer<VipsImagePtr>(inout alpha), 1)
        if (alphaRc != 0 || alpha.isNull()) { throw Exception("vips 抽 alpha 波段失败: ${VipsApi.takeErrorString()}") }
        let arr = unsafe { LibC.malloc<VipsImagePtr>(count: 4) }
        unsafe {
            (arr + 0).write(grey)
            (arr + 1).write(grey)
            (arr + 2).write(grey)
            (arr + 3).write(alpha)
        }
        let joinRc = VipsApi.bandjoin(arr, CPointer<VipsImagePtr>(inout rgba), 4)
        unsafe { LibC.free(arr) }
        if (joinRc != 0 || rgba.isNull()) { throw Exception("vips 灰度+alpha 转 RGBA 失败: ${VipsApi.takeErrorString()}") }
        return rgba
    } finally {
        VipsApi.unref(grey)
        VipsApi.unref(alpha)
    }
}

// >4 波段（如带附加通道的 TIFF）→ 取前 4 个波段拼成 RGBA。
private func takeFirst4Bands(img: VipsImagePtr): VipsImagePtr {
    let extracted = Array<VipsImagePtr>(4, repeat: CPointer<VipsImage>())
    var rgba: VipsImagePtr = CPointer<VipsImage>()
    try {
        for (i in 0..4) {
            var b: VipsImagePtr = CPointer<VipsImage>()
            let rc = VipsApi.extractBand(img, CPointer<VipsImagePtr>(inout b), Int32(i))
            if (rc != 0 || b.isNull()) { throw Exception("vips 抽第 ${i} 波段失败: ${VipsApi.takeErrorString()}") }
            extracted[i] = b
        }
        let arr = unsafe { LibC.malloc<VipsImagePtr>(count: 4) }
        unsafe {
            for (i in 0..4) {
                (arr + i).write(extracted[i])
            }
        }
        let joinRc = VipsApi.bandjoin(arr, CPointer<VipsImagePtr>(inout rgba), 4)
        unsafe { LibC.free(arr) }
        if (joinRc != 0 || rgba.isNull()) { throw Exception("vips 前 4 波段拼接失败: ${VipsApi.takeErrorString()}") }
        return rgba
    } finally {
        for (b in extracted) {
            VipsApi.unref(b)
        }
    }
}
