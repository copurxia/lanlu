package lanlu.infrastructure.archivehandler

import std.fs.*
import std.collection.*
import std.sync.*
import std.time.*
import archive_ffi.Archive
import epub.Epub
import lanlu.contexts.archive.domain.ArchiveTypes
import lanlu.infrastructure.archiveindex.*
import lanlu.shared.utils.DirectoryScanner
import lanlu.shared.utils.FileUtils

private class EpubResourceInfo {
    public let href: String
    public let mediaType: String

    public init(href: String, mediaType: String) {
        this.href = href
        this.mediaType = mediaType
    }
}

private class EpubCatalog {
    public var fingerprint: String = ""
    public var htmlHrefs: Array<String> = []
    public var entriesWithTitle: Array<(String, String)> = []
    public var resources: Array<EpubResourceInfo> = []
    public var hrefToEntryPath: HashMap<String, String> = HashMap<String, String>()
    public var coverEntryPath: String = ""
    public var firstImageEntryPath: String = ""
}

/**
 * EPUB文件类型处理器
 *
 * 优化要点：
 * - 目录/元数据按（路径、mtime、size）缓存，避免每请求重新解析 OPF/nav 和全部 XHTML；
 * - 条目读取复用 ZIP 中央目录索引，按需流式解压（不再整本/整资源常驻内存）；
 * - 封面/资源同样走缓存目录与索引读取。
 */
public class EpubHandler <: ArchiveHandler {
    private static let cacheMaxEntries: Int64 = 128
    private static let cacheMutex: Mutex = Mutex()
    private static let catalogCache: HashMap<String, EpubCatalog> = HashMap<String, EpubCatalog>()
    private static let buildLockCount: Int64 = 32
    private static let buildLocks: Array<Mutex> = Array<Mutex>(buildLockCount, {
        i => if (i >= 0) { Mutex() } else { Mutex() }
    })

    public func getType(): String {
        return ArchiveTypes.EPUB
    }

    /**
     * 列出EPUB中的XHTML文件作为"页面"
     */
    public func listEntries(archivePath: String): Array<String> {
        match (getCatalog(archivePath)) {
            case Some(catalog) => return catalog.htmlHrefs
            case None => return Array<String>()
        }
    }

    public func extractEntryToStream(archivePath: String, entryName: String): (Int64, Array<UInt8>, Array<UInt8>) {
        try {
            if (entryName.size == 0) {
                return (1i64, Array<UInt8>(), "Empty entry name".toArray())
            }
            let entryPath = resolveEntryPath(archivePath, entryName)
            match (openEntryReader(archivePath, entryPath)) {
                case Some(reader) =>
                    let data = readAllBytes(reader)
                    return (0i64, data, Array<UInt8>())
                case None =>
                    return (1i64, Array<UInt8>(), "Entry not found".toArray())
            }
        } catch (e: Exception) {
            return (1i64, Array<UInt8>(), e.message.toArray())
        }
    }

    public func getEntryReader(archivePath: String, entryName: String): (Int64, Option<EntryReader>, String) {
        try {
            if (entryName.size == 0) {
                return (1i64, None, "Empty entry name")
            }

            let entryPath = resolveEntryPath(archivePath, entryName)
            match (openEntryReader(archivePath, entryPath)) {
                case Some(reader) => return (0i64, Some(reader), "")
                case None =>
                    // 兼容直接传入 ZIP 内路径（而非 manifest href）的调用方
                    if (entryPath != entryName) {
                        match (openEntryReader(archivePath, entryName)) {
                            case Some(reader2) => return (0i64, Some(reader2), "")
                            case None => ()
                        }
                    }
                    return (1i64, None, "Entry not found")
            }
        } catch (e: Exception) {
            return (1i64, None, e.message)
        }
    }

    public func extractEntryToFile(archivePath: String, entryName: String, outputPath: String): Bool {
        try {
            if (entryName.size == 0) {
                return false
            }
            let entryPath = resolveEntryPath(archivePath, entryName)
            match (openEntryReader(archivePath, entryPath)) {
                case Some(reader) =>
                    let outputDir = FileUtils.getParentDirectory(outputPath)
                    if (outputDir.size > 0 && !DirectoryScanner.directoryExists(outputDir)) {
                        Directory.create(Path(outputDir), recursive: true)
                    }
                    let file = File(Path(outputPath), Write)
                    try {
                        let buffer = Array<Byte>(131072, repeat: 0)
                        while (true) {
                            let n = reader.read(buffer)
                            if (n <= 0) {
                                break
                            }
                            file.write(buffer[0..n])
                        }
                    } finally {
                        try { reader.close() } catch (_: Exception) {}
                        try { file.close() } catch (_: Exception) {}
                    }
                    return true
                case None =>
                    return false
            }
        } catch (_: Exception) {
            return false
        }
    }

    public func getMediaCount(archivePath: String): Int32 {
        let entries = listEntries(archivePath)
        return Int32(entries.size)
    }

    public func getFirstCoverEntry(archivePath: String): (String, String) {
        match (getCatalog(archivePath)) {
            case Some(catalog) =>
                for (item in catalog.resources) {
                    if (isImageMediaType(item.mediaType)) {
                        return (item.href, "")
                    }
                }
                return ("", "")
            case None => return ("", "")
        }
    }

    public func canHandle(filePath: String): Bool {
        if (DirectoryScanner.isDirectory(filePath)) {
            return false
        }
        let ext = DirectoryScanner.getFileExtension(filePath).toAsciiLower()
        return ext == "epub"
    }

    /**
     * 获取封面图片数据
     * 优先使用 EPUB 元数据中定义的封面，否则返回第一张图片
     */
    public func getCoverImage(archivePath: String): (Int64, Array<UInt8>, Array<UInt8>) {
        try {
            match (getCatalog(archivePath)) {
                case Some(catalog) =>
                    var targetPath = catalog.coverEntryPath
                    if (targetPath.size == 0) {
                        targetPath = catalog.firstImageEntryPath
                    }
                    if (targetPath.size == 0) {
                        return (1i64, Array<UInt8>(), "No cover image found".toArray())
                    }
                    match (openEntryReader(archivePath, targetPath)) {
                        case Some(reader) =>
                            let data = readAllBytes(reader)
                            return (0i64, data, Array<UInt8>())
                        case None =>
                            return (1i64, Array<UInt8>(), "Failed to extract image".toArray())
                    }
                case None =>
                    return (1i64, Array<UInt8>(), "No cover image found".toArray())
            }
        } catch (e: Exception) {
            return (1i64, Array<UInt8>(), e.message.toArray())
        }
    }

    private func isImageMediaType(mediaType: String): Bool {
        return mediaType.startsWith("image/")
    }

    /**
     * 检查文件是否为HTML/XHTML格式
     */
    private func isHtmlFile(filePath: String): Bool {
        let lowerPath = filePath.toAsciiLower()
        return lowerPath.endsWith(".xhtml") ||
               lowerPath.endsWith(".html") ||
               lowerPath.endsWith(".htm")
    }

    public func listEntriesWithTitle(archivePath: String): Array<(String, String)> {
        match (getCatalog(archivePath)) {
            case Some(catalog) => return catalog.entriesWithTitle
            case None => return Array<(String, String)>()
        }
    }

    private func getCatalog(archivePath: String): Option<EpubCatalog> {
        if (!DirectoryScanner.fileExists(archivePath)) {
            return None
        }
        let fp = buildFingerprint(archivePath)
        cacheMutex.lock()
        let cached = catalogCache.get(archivePath)
        cacheMutex.unlock()
        match (cached) {
            case Some(catalog) =>
                if (catalog.fingerprint == fp) {
                    return Some(catalog)
                }
            case None => ()
        }

        let lock = getBuildMutex(archivePath)
        lock.lock()
        try {
            cacheMutex.lock()
            let rechecked = catalogCache.get(archivePath)
            cacheMutex.unlock()
            match (rechecked) {
                case Some(catalog) =>
                    if (catalog.fingerprint == fp) {
                        return Some(catalog)
                    }
                case None => ()
            }

            let catalog = buildCatalog(archivePath, fp)
            cacheMutex.lock()
            try {
                if (!catalogCache.contains(archivePath) && catalogCache.size >= cacheMaxEntries) {
                    catalogCache.clear()
                }
                catalogCache[archivePath] = catalog
            } finally {
                cacheMutex.unlock()
            }
            return Some(catalog)
        } catch (_: Exception) {
            return None
        } finally {
            lock.unlock()
        }
    }

    private func buildCatalog(archivePath: String, fp: String): EpubCatalog {
        let catalog = EpubCatalog()
        catalog.fingerprint = fp
        let epub = Epub.openMetadata(archivePath)
        try {
            let htmlHrefs = ArrayList<String>()
            let entries = ArrayList<(String, String)>()
            for (file in epub.allFiles) {
                htmlHrefs.add(file.href)
                catalog.hrefToEntryPath[file.href] = epub.resolveEntryPath(file.href)
                if (isHtmlFile(file.href)) {
                    let title = match (file.title) {
                        case Some(t) => t
                        case None => ""
                    }
                    entries.add((file.href, title))
                }
            }
            catalog.htmlHrefs = htmlHrefs.toArray()
            catalog.entriesWithTitle = entries.toArray()

            let resources = ArrayList<EpubResourceInfo>()
            for (item in epub.getResourceList()) {
                resources.add(EpubResourceInfo(item.href, item.mediaType))
                catalog.hrefToEntryPath[item.href] = epub.resolveEntryPath(item.href)
            }
            catalog.resources = resources.toArray()
            catalog.coverEntryPath = match (epub.getCoverEntryPath()) {
                case Some(path) => path
                case None => ""
            }
            catalog.firstImageEntryPath = match (epub.getFirstImageEntryPath()) {
                case Some(path) => path
                case None => ""
            }
        } finally {
            epub.close()
        }
        return catalog
    }

    private func resolveEntryPath(archivePath: String, entryName: String): String {
        let normalized = entryName.trimAscii()
        match (getCatalog(archivePath)) {
            case Some(catalog) =>
                match (catalog.hrefToEntryPath.get(normalized)) {
                    case Some(path) => return path
                    case None => return normalized
                }
            case None => return normalized
        }
    }

    private func openEntryReader(archivePath: String, entryPath: String): Option<EntryReader> {
        if (entryPath.size == 0) {
            return None
        }
        // 复用 ZIP 索引（EPUB 索引包含非媒体条目），正常路径直接流式读取。
        match (ArchivePackageIndexStore.getOrBuild(ArchiveTypes.EPUB, archivePath, { path => fallbackEntries(path) })) {
            case Some(index) =>
                match (index.findEntry(entryPath)) {
                    case Some(entry) =>
                        match (ZipIndexedEntryReaderFactory.open(archivePath, entry)) {
                            case Some(reader) => return Some(reader)
                            case None => ()
                        }
                    case None => ()
                }
            case None => ()
        }
        // 回退：libarchive 整条提取
        try {
            let data = Archive.extractEntry(archivePath, entryPath)
            if (data.size == 0) {
                return None
            }
            return Some(MemoryEntryReader(data))
        } catch (_: Exception) {
            return None
        }
    }

    private func fallbackEntries(archivePath: String): Array<(String, String)> {
        match (getCatalog(archivePath)) {
            case Some(catalog) => return catalog.entriesWithTitle
            case None => return Array<(String, String)>()
        }
    }

    private func readAllBytes(reader: EntryReader): Array<UInt8> {
        let out = ArrayList<UInt8>()
        let buffer = Array<Byte>(131072, repeat: 0)
        try {
            while (true) {
                let n = reader.read(buffer)
                if (n <= 0) {
                    break
                }
                out.add(all: buffer.slice(0, n))
            }
        } finally {
            try { reader.close() } catch (_: Exception) {}
        }
        return out.toArray()
    }

    private func buildFingerprint(archivePath: String): String {
        try {
            let info = FileInfo(Path(archivePath))
            let mtime = info.lastModificationTime.toUnixTimeStamp().toMilliseconds()
            return "${mtime}_${info.size}"
        } catch (_: Exception) {
            return "0_0"
        }
    }

    private func getBuildMutex(key: String): Mutex {
        let hash = key.hashCode()
        let positiveHash = if (hash < 0) { -hash } else { hash }
        return buildLocks[positiveHash % buildLocks.size]
    }
}
