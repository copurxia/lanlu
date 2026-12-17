package lanlu.infrastructure.archiveindex

import std.collection.*
import std.fs.*
import std.io.SeekPosition
import std.sort.*
import std.time.*
import stdx.log.*
import lanlu.shared.utils.*

foreign func memcpy(dest: CPointer<Unit>, src: CPointer<Unit>, n: UIntNative): CPointer<Unit>

public class ZipPackageIndexBuilder {
    private static let logger = getLogger("zip_package_index_builder")
    private static let eocdSignature: UInt32 = 0x06054b50u32
    private static let zip64EocdSignature: UInt32 = 0x06064b50u32
    private static let zip64LocatorSignature: UInt32 = 0x07064b50u32
    private static let centralDirectorySignature: UInt32 = 0x02014b50u32
    private static let localHeaderSignature: UInt32 = 0x04034b50u32
    private static let zip64ExtraId: UInt16 = 0x0001u16
    private static let eocdSearchWindow: Int64 = 65535 + 22 + 1024

    public static func canHandle(actualPath: String): Bool {
        let ext = ArchiveUtils.getFileExtension(actualPath).toAsciiLower()
        return ext == "zip" || ext == "cbz" || ext == "epub"
    }

    public static func build(
        actualPath: String,
        fingerprint: ArchivePackageFingerprint,
        cacheVersion: Int32,
        includeNonMedia!: Bool = false
    ): Option<ArchivePackageIndex> {
        try {
            let file = File(Path(actualPath), Read)
            try {
                let fileSize = file.info.size
                if (fileSize < 22) {
                    return None
                }

                let eocdPos = findEndOfCentralDirectory(file, fileSize)
                if (eocdPos < 0) {
                    return None
                }

                let eocd = readExactly(file, eocdPos, 22)
                if (eocd.size < 22 || readUInt32LE(eocd, 0) != eocdSignature) {
                    return None
                }

                var diskNo = Int64(readUInt16LE(eocd, 4))
                var cdStartDisk = Int64(readUInt16LE(eocd, 6))
                var entriesOnDisk = Int64(readUInt16LE(eocd, 8))
                var totalEntries = Int64(readUInt16LE(eocd, 10))
                var centralDirectorySize = Int64(readUInt32LE(eocd, 12))
                var centralDirectoryOffset = Int64(readUInt32LE(eocd, 16))

                let needsZip64 = totalEntries == 0xFFFFi64 || entriesOnDisk == 0xFFFFi64 ||
                                 centralDirectoryOffset == 0xFFFFFFFFi64 || centralDirectorySize == 0xFFFFFFFFi64
                if (needsZip64) {
                    if (eocdPos < 20) {
                        return None
                    }
                    let locator = readExactly(file, eocdPos - 20, 20)
                    if (locator.size < 20 || readUInt32LE(locator, 0) != zip64LocatorSignature) {
                        logger.warn("zip64 locator missing", ("path", actualPath))
                        return None
                    }
                    let locatorDisk = Int64(readUInt32LE(locator, 4))
                    let zip64EocdOffset = readInt64LE(locator, 8)
                    let totalDisks = Int64(readUInt32LE(locator, 16))
                    if (locatorDisk != 0 || totalDisks > 1 || zip64EocdOffset < 0 || zip64EocdOffset + 56 > fileSize) {
                        logger.warn("multi-disk or invalid zip64 archive is unsupported", ("path", actualPath))
                        return None
                    }
                    let zip64Eocd = readExactly(file, zip64EocdOffset, 56)
                    if (zip64Eocd.size < 56 || readUInt32LE(zip64Eocd, 0) != zip64EocdSignature) {
                        logger.warn("invalid zip64 eocd", ("path", actualPath))
                        return None
                    }
                    diskNo = Int64(readUInt32LE(zip64Eocd, 16))
                    cdStartDisk = Int64(readUInt32LE(zip64Eocd, 20))
                    entriesOnDisk = readInt64LE(zip64Eocd, 24)
                    totalEntries = readInt64LE(zip64Eocd, 32)
                    centralDirectorySize = readInt64LE(zip64Eocd, 40)
                    centralDirectoryOffset = readInt64LE(zip64Eocd, 48)
                }

                if (diskNo != 0 || cdStartDisk != 0 || entriesOnDisk != totalEntries) {
                    logger.warn("multi-disk zip is unsupported", ("path", actualPath))
                    return None
                }
                if (entriesOnDisk < 0 || totalEntries < 0 || centralDirectoryOffset < 0 || centralDirectorySize < 0 ||
                    centralDirectoryOffset + centralDirectorySize > fileSize) {
                    return None
                }

                let centralDirectory = readExactly(file, centralDirectoryOffset, centralDirectorySize)
                let records = parseCentralDirectory(file, centralDirectory, includeNonMedia)

                sort<ArchivePackageEntryRecord>(records, by: { a, b =>
                    NaturalSort.naturalCompare(a.name, b.name)
                })

                for (i in 0..records.size) {
                    records[i].orderIndex = Int32(i)
                }

                let index = ArchivePackageIndex()
                index.actualPath = actualPath
                index.archiveType = "archive"
                index.fingerprint = fingerprint
                index.fingerprint.cacheVersion = cacheVersion
                index.createdAtMs = DateTime.now().toUnixTimeStamp().toMilliseconds()
                index.entries = records.toArray()
                return Some(index)
            } finally {
                file.close()
            }
        } catch (e: Exception) {
            logger.warn("failed to build zip package index", ("path", actualPath), ("error", e.message))
            return None
        }
    }

    private static func parseCentralDirectory(file: File, centralDirectory: Array<Byte>, includeNonMedia: Bool): ArrayList<ArchivePackageEntryRecord> {
        let records = ArrayList<ArchivePackageEntryRecord>()
        var offset: Int64 = 0
        while (offset + 46 <= Int64(centralDirectory.size)) {
            if (readUInt32LE(centralDirectory, offset) != centralDirectorySignature) {
                break
            }

            let flags = readUInt16LE(centralDirectory, offset + 8)
            let compressionMethod = Int32(readUInt16LE(centralDirectory, offset + 10))
            let crc32 = Int64(readUInt32LE(centralDirectory, offset + 16))
            var compressedSize = Int64(readUInt32LE(centralDirectory, offset + 20))
            var uncompressedSize = Int64(readUInt32LE(centralDirectory, offset + 24))
            let fileNameLen = Int64(readUInt16LE(centralDirectory, offset + 28))
            let extraLen = Int64(readUInt16LE(centralDirectory, offset + 30))
            let commentLen = Int64(readUInt16LE(centralDirectory, offset + 32))
            var localHeaderOffset = Int64(readUInt32LE(centralDirectory, offset + 42))

            let headerEnd = offset + 46 + fileNameLen + extraLen + commentLen
            if (headerEnd > Int64(centralDirectory.size)) {
                break
            }

            if (compressedSize == 0xFFFFFFFFi64 || uncompressedSize == 0xFFFFFFFFi64 || localHeaderOffset == 0xFFFFFFFFi64) {
                let resolved = resolveZip64Extra(
                    centralDirectory,
                    offset + 46 + fileNameLen,
                    extraLen,
                    uncompressedSize,
                    compressedSize,
                    localHeaderOffset
                )
                uncompressedSize = resolved[0]
                compressedSize = resolved[1]
                localHeaderOffset = resolved[2]
            }

            let nameBytes = sliceBytes(centralDirectory, offset + 46, fileNameLen)
            let name = decodeZipName(nameBytes, (flags & 0x0800u16) != 0u16)
            let includeEntry = if (includeNonMedia) {
                name.size > 0 && !name.endsWith("/")
            } else {
                name.size > 0 && !name.endsWith("/") && ArchiveUtils.isMediaFile(name)
            }
            if (includeEntry) {
                let record = ArchivePackageEntryRecord()
                record.name = name
                record.title = ""
                record.kind = detectKind(name)
                record.localHeaderOffset = localHeaderOffset
                // 数据偏移延迟到真正打开条目时再读 30 字节本地头计算：
                // 索引构建不再对每个条目做随机读，大归档冷启动明显更快。
                record.dataOffset = -1
                record.compressedSize = compressedSize
                record.uncompressedSize = uncompressedSize
                record.compressionMethod = compressionMethod
                record.crc32 = crc32
                record.isEncrypted = (flags & 0x0001u16) != 0u16
                records.add(record)
            }

            offset = headerEnd
        }
        return records
    }

    private static func resolveZip64Extra(
        data: Array<Byte>,
        extraStart: Int64,
        extraLen: Int64,
        uncompressedIn: Int64,
        compressedIn: Int64,
        localOffsetIn: Int64
    ): (Int64, Int64, Int64) {
        var uncompressed = uncompressedIn
        var compressed = compressedIn
        var localOffset = localOffsetIn
        let end = extraStart + extraLen
        var pos = extraStart
        while (pos + 4 <= end) {
            let id = readUInt16LE(data, pos)
            let size = Int64(readUInt16LE(data, pos + 2))
            let dataStart = pos + 4
            if (dataStart + size > end) {
                break
            }
            if (id == zip64ExtraId) {
                var p = dataStart
                let pEnd = dataStart + size
                if (uncompressed == 0xFFFFFFFFi64 && p + 8 <= pEnd) {
                    uncompressed = readInt64LE(data, p)
                    p += 8
                }
                if (compressed == 0xFFFFFFFFi64 && p + 8 <= pEnd) {
                    compressed = readInt64LE(data, p)
                    p += 8
                }
                if (localOffset == 0xFFFFFFFFi64 && p + 8 <= pEnd) {
                    localOffset = readInt64LE(data, p)
                    p += 8
                }
            }
            pos = dataStart + size
        }
        return (uncompressed, compressed, localOffset)
    }

    private static func findEndOfCentralDirectory(file: File, fileSize: Int64): Int64 {
        let searchWindow = if (fileSize < eocdSearchWindow) { fileSize } else { eocdSearchWindow }
        let start = fileSize - searchWindow
        let tail = readExactly(file, start, searchWindow)
        var pos = Int64(tail.size) - 22
        while (pos >= 0) {
            if (readUInt32LE(tail, pos) == eocdSignature) {
                return start + pos
            }
            pos--
        }
        return -1
    }

    private static func readExactly(file: File, offset: Int64, length: Int64): Array<Byte> {
        if (length <= 0) {
            return []
        }
        let out = Array<Byte>(length, repeat: 0)
        file.seek(SeekPosition.Begin(offset))
        if (length <= 65536) {
            let bytesRead = file.read(out)
            if (bytesRead <= 0) {
                return []
            }
            if (bytesRead == length) {
                return out
            }
            return out.slice(0, bytesRead)
        }

        let tmpSize: Int64 = 65536
        let tmp = Array<Byte>(tmpSize, repeat: 0)
        var totalRead: Int64 = 0
        let outHandle = unsafe { acquireArrayRawData(out) }
        try {
            while (totalRead < length) {
                let remaining = length - totalRead
                let want = if (remaining < tmpSize) { remaining } else { tmpSize }
                let target = if (want == tmpSize) { tmp } else { Array<Byte>(want, repeat: 0) }
                let bytesRead = file.read(target)
                if (bytesRead <= 0) {
                    break
                }
                let targetHandle = unsafe { acquireArrayRawData(target) }
                try {
                    unsafe {
                        memcpy(
                            CPointer<Unit>(CPointer<UInt8>(outHandle.pointer) + totalRead),
                            CPointer<Unit>(targetHandle.pointer),
                            UIntNative(bytesRead)
                        )
                    }
                } finally {
                    unsafe { releaseArrayRawData(targetHandle) }
                }
                totalRead += bytesRead
            }
        } finally {
            unsafe { releaseArrayRawData(outHandle) }
        }
        if (totalRead == length) {
            return out
        }
        return out.slice(0, totalRead)
    }

    private static func sliceBytes(data: Array<Byte>, start: Int64, length: Int64): Array<Byte> {
        if (length <= 0) {
            return []
        }
        return data.slice(start, length)
    }

    private static func readUInt16LE(data: Array<Byte>, offset: Int64): UInt16 {
        let b0 = UInt16(UInt8(data[offset]))
        let b1 = UInt16(UInt8(data[offset + 1]))
        return b0 | (b1 << 8)
    }

    private static func readUInt32LE(data: Array<Byte>, offset: Int64): UInt32 {
        let b0 = UInt32(UInt8(data[offset]))
        let b1 = UInt32(UInt8(data[offset + 1]))
        let b2 = UInt32(UInt8(data[offset + 2]))
        let b3 = UInt32(UInt8(data[offset + 3]))
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    private static func readInt64LE(data: Array<Byte>, offset: Int64): Int64 {
        let low = UInt64(readUInt32LE(data, offset))
        let high = UInt64(readUInt32LE(data, offset + 4))
        if ((high & 0x80000000u64) != 0u64) {
            return -1
        }
        return Int64((high << 32) | low)
    }

    private static func decodeZipName(bytes: Array<Byte>, preferUtf8: Bool): String {
        if (bytes.size == 0) {
            return ""
        }
        if (preferUtf8) {
            try {
                return String.fromUtf8(Array<UInt8>(bytes.size, { i => UInt8(bytes[i]) }))
            } catch (_: Exception) {}
        }
        try {
            return String.fromUtf8(Array<UInt8>(bytes.size, { i => UInt8(bytes[i]) }))
        } catch (_: Exception) {
            var out = ""
            for (b in bytes) {
                out += Rune(UInt32(UInt8(b))).toString()
            }
            return out
        }
    }

    private static func detectKind(entryName: String): String {
        if (ArchiveUtils.isImageFile(entryName)) {
            return "image"
        }
        if (ArchiveUtils.isVideoFile(entryName)) {
            return "video"
        }
        if (ArchiveUtils.isAudioFile(entryName)) {
            return "audio"
        }
        let lower = entryName.toAsciiLower()
        if (lower.endsWith(".xhtml") || lower.endsWith(".html") || lower.endsWith(".htm")) {
            return "html"
        }
        return "unknown"
    }
}
