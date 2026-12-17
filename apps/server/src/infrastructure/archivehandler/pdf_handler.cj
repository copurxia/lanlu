package lanlu.infrastructure.archivehandler

import std.fs.*
import std.process.*
import std.collection.*
import std.convert.*
import std.sync.*
import std.time.*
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
 * 设计要点：
 * - 不在服务端缓存渲染后的页面：客户端已做页面缓存，服务端每次按需渲染；
 * - 页数元数据缓存：避免每次 /files、?page 解析都重新启动 Ghostscript 统计页数；
 * - 每次请求使用唯一临时文件渲染，读取后立即删除，不保留服务端页面缓存；
 * - getEntryReader 返回 MemoryEntryReader，支持 Range/HEAD 与流式响应。
 */
public class PdfHandler <: ArchiveHandler {
    private static let pageCountCacheMaxEntries: Int64 = 128
    private static let pageCountCacheMutex: Mutex = Mutex()
    private static let pageCountCache: HashMap<String, PdfPageCountCacheEntry> = HashMap<String, PdfPageCountCacheEntry>()
    private static let tempFileMutex: Mutex = Mutex()
    private static var tempFileCounter: Int64 = 0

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

            match (renderPageBytes(archivePath, pageNumber)) {
                case Some(data) =>
                    return (0i64, data, Array<UInt8>())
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
        match (renderPageBytes(archivePath, pageNumber)) {
            case Some(data) =>
                return writeAllBytes(outputPath, data)
            case None =>
                return false
        }
    }

    public func getEntryReader(archivePath: String, entryName: String): (Int64, Option<EntryReader>, String) {
        let pageNumber = extractPageNumber(entryName)
        if (pageNumber < 1) {
            return (1i64, None, "Invalid page number in: ${entryName}")
        }
        match (renderPageBytes(archivePath, pageNumber)) {
            case Some(data) =>
                let reader = MemoryEntryReader(data)
                return (0i64, Some(reader), "")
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

    private func nextTempFilePath(pageNumber: Int32): String {
        tempFileMutex.lock()
        tempFileCounter += 1
        let seq = tempFileCounter
        tempFileMutex.unlock()
        let stamp = DateTime.now().toUnixTimeStamp().toMilliseconds()
        return "./data/cache/tmp/pdf/page_${pageNumber}_${stamp}_${seq}.jpg"
    }

    private func renderPageBytes(pdfPath: String, pageNumber: Int32): ?Array<UInt8> {
        if (pageNumber < 1) {
            return None
        }
        let tmpPath = nextTempFilePath(pageNumber)
        var result: ?Array<UInt8> = None
        try {
            let outputDir = FileUtils.getParentDirectory(tmpPath)
            if (outputDir.size > 0 && !DirectoryScanner.directoryExists(outputDir)) {
                Directory.create(Path(outputDir), recursive: true)
            }
            // 每次请求独立临时路径，读取后立即删除；不使用 stdout 管道避免并发阻塞。
            let process = launch("gs", "-q", "-dNOPAUSE", "-dBATCH",
                "-dFirstPage=${pageNumber}", "-dLastPage=${pageNumber}",
                "-sDEVICE=jpeg", "-r200", "-o", tmpPath, pdfPath,
                stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
            let (exitCode, _, _) = process.waitOutput()
            if (exitCode == 0 && DirectoryScanner.fileExists(tmpPath)) {
                let data = File.readFrom(Path(tmpPath))
                if (data.size > 0) {
                    result = Some(Array<UInt8>(data.size, { i => UInt8(data[i]) }))
                }
            }
        } catch (_: Exception) {
            result = None
        }
        try {
            if (exists(Path(tmpPath))) {
                remove(Path(tmpPath))
            }
        } catch (_: Exception) {}
        result
    }

    private func writeAllBytes(outputPath: String, data: Array<UInt8>): Bool {
        try {
            let outputDir = FileUtils.getParentDirectory(outputPath)
            if (outputDir.size > 0 && !DirectoryScanner.directoryExists(outputDir)) {
                Directory.create(Path(outputDir), recursive: true)
            }
            let dest = File(Path(outputPath), Write)
            try {
                var offset: Int64 = 0
                let total = Int64(data.size)
                while (offset < total) {
                    let remaining = total - offset
                    let chunk = if (remaining > 131072) { 131072 } else { remaining }
                    dest.write(data[offset..offset + chunk])
                    offset += chunk
                }
            } finally {
                try { dest.close() } catch (_: Exception) {}
            }
            return true
        } catch (_: Exception) {
            return false
        }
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
