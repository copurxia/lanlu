package lanlu.infrastructure.archivehandler

import std.fs.*
import std.process.*
import std.collection.*
import std.convert.*
import std.sync.*
import std.time.*
import stdx.crypto.digest.*
import stdx.encoding.hex.*
import lanlu.contexts.archive.domain.ArchiveTypes
import lanlu.shared.utils.{ArchiveUtils, DirectoryScanner}
import lanlu.shared.utils.FileUtils

private class PdfPageCountCacheEntry {
    public let fingerprint: String
    public let count: Int32

    public init(fingerprint: String, count: Int32) {
        this.fingerprint = fingerprint
        this.count = count
    }
}

/**
 * PDF文件类型处理器
 *
 * 优化要点：
 * - 页数缓存：避免每次 /files、?page 解析都重新启动 Ghostscript 统计页数；
 * - 页面渲染磁盘缓存：按（路径哈希 + mtime + size）缓存已渲染页面，重复请求直接流式读文件；
 * - 原子临时文件 + 按页串行：消除固定 temp_pdf_page_N.jpg 的并发覆盖竞争；
 * - getEntryReader 返回可 seek 的 FileEntryReader，支持 Range 与断点播放。
 */
public class PdfHandler <: ArchiveHandler {
    private static let pageCountCacheMaxEntries: Int64 = 128
    private static let pageCountCacheMutex: Mutex = Mutex()
    private static let pageCountCache: HashMap<String, PdfPageCountCacheEntry> = HashMap<String, PdfPageCountCacheEntry>()
    private static let renderLockCount: Int64 = 64
    private static let renderLocks: Array<Mutex> = Array<Mutex>(renderLockCount, {
        i => if (i >= 0) { Mutex() } else { Mutex() }
    })
    private static let cacheRoot = "./data/cache/archive/pdf"

    public func getType(): String {
        return ArchiveTypes.PDF
    }

    public func listEntries(archivePath: String): Array<String> {
        let pageCount = getPdfPageCount(archivePath)
        var entries = ArrayList<String>()
        for (i in 1..pageCount + 1) {
            entries.add("page_${i}.jpg")
        }
        return entries.toArray()
    }

    public func extractEntryToStream(archivePath: String, entryName: String): (Int64, Array<UInt8>, Array<UInt8>) {
        try {
            let pageNumber = extractPageNumber(entryName)
            if (pageNumber < 1) {
                let errorMsg = "Invalid page number in: ${entryName}"
                return (1i64, Array<UInt8>(), errorMsg.toArray())
            }

            match (ensurePageCached(archivePath, pageNumber)) {
                case Some(cachePath) =>
                    let data = File.readFrom(Path(cachePath))
                    let uint8Data = Array<UInt8>(data.size, { i => UInt8(data[i]) })
                    return (0i64, uint8Data, Array<UInt8>())
                case None =>
                    let errorMsg = "Failed to extract PDF page ${pageNumber}"
                    return (1i64, Array<UInt8>(), errorMsg.toArray())
            }
        } catch (e: Exception) {
            let errorMsg = "Exception extracting PDF: ${e.message}"
            return (1i64, Array<UInt8>(), errorMsg.toArray())
        }
    }

    public func extractEntryToFile(archivePath: String, entryName: String, outputPath: String): Bool {
        let pageNumber = extractPageNumber(entryName)
        if (pageNumber < 1) {
            return false
        }
        match (ensurePageCached(archivePath, pageNumber)) {
            case Some(cachePath) =>
                return copyFileStreaming(cachePath, outputPath)
            case None =>
                return false
        }
    }

    public func getEntryReader(archivePath: String, entryName: String): (Int64, Option<EntryReader>, String) {
        let pageNumber = extractPageNumber(entryName)
        if (pageNumber < 1) {
            return (1i64, None, "Invalid page number in: ${entryName}")
        }
        match (ensurePageCached(archivePath, pageNumber)) {
            case Some(cachePath) =>
                try {
                    let reader = FileEntryReader(cachePath)
                    return (0i64, Some(reader), "")
                } catch (e: Exception) {
                    return (1i64, None, "Failed to open cached PDF page: ${e.message}")
                }
            case None =>
                return (1i64, None, "Failed to extract PDF page ${pageNumber}")
        }
    }

    public func getMediaCount(archivePath: String): Int32 {
        return getPdfPageCount(archivePath)
    }

    public func getFirstCoverEntry(_: String): (String, String) {
        return ("page_1.jpg", "")
    }

    public func canHandle(filePath: String): Bool {
        if (DirectoryScanner.isDirectory(filePath)) {
            return false
        }
        let ext = ArchiveUtils.getFileExtension(filePath).toAsciiLower()
        return ext == "pdf"
    }

    public func getCoverImage(archivePath: String): (Int64, Array<UInt8>, Array<UInt8>) {
        // 提取第一页作为封面
        return extractEntryToStream(archivePath, "page_1.jpg")
    }

    public func listEntriesWithTitle(archivePath: String): Array<(String, String)> {
        let entries = listEntries(archivePath)
        var result = ArrayList<(String, String)>()
        for (entry in entries) {
            result.add((entry, ""))
        }
        return result.toArray()
    }

    private func getPdfPageCount(pdfPath: String): Int32 {
        let fp = buildFingerprint(pdfPath)
        pageCountCacheMutex.lock()
        let cached = pageCountCache.get(pdfPath)
        pageCountCacheMutex.unlock()
        match (cached) {
            case Some(entry) =>
                if (entry.fingerprint == fp) {
                    return entry.count
                }
            case None => ()
        }

        let count = queryPdfPageCount(pdfPath)
        pageCountCacheMutex.lock()
        try {
            if (!pageCountCache.contains(pdfPath) && pageCountCache.size >= pageCountCacheMaxEntries) {
                pageCountCache.clear()
            }
            pageCountCache[pdfPath] = PdfPageCountCacheEntry(fp, count)
        } finally {
            pageCountCacheMutex.unlock()
        }
        return count
    }

    private func queryPdfPageCount(pdfPath: String): Int32 {
        try {
            let process = launch("gs", "-q", "-dNOSAFER", "-sDEVICE=nullpage", "-c",
                "(${pdfPath}) (r) file runpdfbegin pdfpagecount = quit",
                stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
            let (exitCode, stdout, _) = process.waitOutput()

            if (exitCode == 0 && stdout.size > 0) {
                let output = String.fromUtf8(stdout)
                let trimmed = output.trimAscii()
                return try { Int32.parse(trimmed) } catch (_: Exception) { 0i32 }
            }
            return 0i32
        } catch (_: Exception) {
            return 0i32
        }
    }

    private func ensurePageCached(pdfPath: String, pageNumber: Int32): Option<String> {
        if (pageNumber < 1) {
            return None
        }
        let fp = buildFingerprint(pdfPath)
        let cacheDir = buildPageCacheDir(pdfPath, fp)
        let finalPath = "${cacheDir}/page_${pageNumber}.jpg"
        if (isNonEmptyFile(finalPath)) {
            return Some(finalPath)
        }

        let lock = getRenderMutex(finalPath)
        lock.lock()
        try {
            if (isNonEmptyFile(finalPath)) {
                return Some(finalPath)
            }
            if (!DirectoryScanner.directoryExists(cacheDir)) {
                Directory.create(Path(cacheDir), recursive: true)
            }
            let tmpPath = "${finalPath}.tmp.jpg"
            try {
                if (exists(Path(tmpPath))) {
                    remove(Path(tmpPath))
                }
            } catch (_: Exception) {}
            if (!extractPdfPageToPath(pdfPath, pageNumber, tmpPath)) {
                try { if (exists(Path(tmpPath))) { remove(Path(tmpPath)) } } catch (_: Exception) {}
                return None
            }
            if (!isNonEmptyFile(tmpPath)) {
                return None
            }
            try {
                rename(Path(tmpPath), to: Path(finalPath))
            } catch (_: Exception) {
                try { if (exists(Path(tmpPath))) { remove(Path(tmpPath)) } } catch (_: Exception) {}
                if (!isNonEmptyFile(finalPath)) {
                    return None
                }
            }
            return Some(finalPath)
        } finally {
            lock.unlock()
        }
    }

    private func buildPageCacheDir(pdfPath: String, fingerprint: String): String {
        var sha1 = SHA1()
        sha1.write(pdfPath.toArray())
        let hash = toHexString(sha1.finish())
        return "${cacheRoot}/${hash}/${fingerprint}"
    }

    private func buildFingerprint(pdfPath: String): String {
        try {
            let info = FileInfo(Path(pdfPath))
            let mtime = info.lastModificationTime.toUnixTimeStamp().toMilliseconds()
            return "${mtime}_${info.size}"
        } catch (_: Exception) {
            return "0_0"
        }
    }

    private func isNonEmptyFile(path: String): Bool {
        try {
            return DirectoryScanner.fileExists(path) && FileInfo(Path(path)).size > 0
        } catch (_: Exception) {
            return false
        }
    }

    private func getRenderMutex(key: String): Mutex {
        let hash = key.hashCode()
        let positiveHash = if (hash < 0) { -hash } else { hash }
        return renderLocks[positiveHash % renderLocks.size]
    }

    private func copyFileStreaming(sourcePath: String, outputPath: String): Bool {
        try {
            if (FileUtils.resolvePath(sourcePath) == FileUtils.resolvePath(outputPath)) {
                return true
            }
            let outputDir = FileUtils.getParentDirectory(outputPath)
            if (outputDir.size > 0 && !DirectoryScanner.directoryExists(outputDir)) {
                Directory.create(Path(outputDir), recursive: true)
            }
            let source = File(Path(sourcePath), Read)
            let dest = File(Path(outputPath), Write)
            try {
                let buffer = Array<Byte>(131072, repeat: 0)
                while (true) {
                    let n = source.read(buffer)
                    if (n <= 0) {
                        break
                    }
                    dest.write(buffer[0..n])
                }
            } finally {
                try { source.close() } catch (_: Exception) {}
                try { dest.close() } catch (_: Exception) {}
            }
            return true
        } catch (_: Exception) {
            return false
        }
    }

    private func extractPdfPage(pdfPath: String, pageNumber: Int32, outputPath: String): Bool {
        return extractPdfPageToPath(pdfPath, pageNumber, outputPath)
    }

    private func extractPdfPageToPath(pdfPath: String, pageNumber: Int32, outputPath: String): Bool {
        try {
            let outputDir = FileUtils.getParentDirectory(outputPath)
            // If outputPath has no parent (e.g. "out.jpg"), keep it in the current directory.
            if (outputDir.size > 0 && !DirectoryScanner.directoryExists(outputDir)) {
                Directory.create(Path(outputDir), recursive: true)
            }

            let process = launch("gs", "-dNOPAUSE", "-dFirstPage=${pageNumber}",
                "-dLastPage=${pageNumber}", "-sDEVICE=jpeg", "-r200", "-o", outputPath, pdfPath,
                stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
            let (exitCode, _, _) = process.waitOutput()
            return exitCode == 0
        } catch (_: Exception) {
            return false
        }
    }

    private func extractPageNumber(entryName: String): Int32 {
        if (entryName.startsWith("page_")) {
            let withoutPrefix = entryName[5..]
            let dotIndex = withoutPrefix.indexOf(".")
            match (dotIndex) {
                case Some(idx) =>
                    if (idx > 0) {
                        let numberStr = withoutPrefix[0..idx]
                        return try { Int32.parse(numberStr) } catch (_: Exception) { -1i32 }
                    }
                case None => ()
            }
        }
        return -1i32
    }
}
