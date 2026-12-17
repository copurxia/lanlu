package lanlu.infrastructure.archivehandler

import std.fs.*
import std.io.*
import stdx.compress.zlib.*
import lanlu.infrastructure.archiveindex.ArchivePackageEntryRecord

foreign func memcpy(dest: CPointer<Unit>, src: CPointer<Unit>, n: UIntNative): CPointer<Unit>

class LimitedFileInputStream <: InputStream & Resource {
    private var file: File
    private let startOffset: Int64
    private let length: Int64
    private var consumed: Int64 = 0
    private var closed: Bool = false

    public init(path: String, offset: Int64, length: Int64) {
        this.file = File(Path(path), Read)
        this.startOffset = if (offset > 0) { offset } else { 0 }
        this.length = if (length > 0) { length } else { 0 }
        this.file.seek(SeekPosition.Begin(this.startOffset))
    }

    public func read(buffer: Array<Byte>): Int64 {
        if (closed || consumed >= length) {
            return 0
        }

        let remaining = length - consumed
        if (remaining >= Int64(buffer.size)) {
            let readLen = file.read(buffer)
            if (readLen > 0) {
                consumed += readLen
            }
            return readLen
        }

        let temp = Array<Byte>(remaining, repeat: 0)
        let readLen = file.read(temp)
        if (readLen > 0) {
            let dstHandle = unsafe { acquireArrayRawData(buffer) }
            let srcHandle = unsafe { acquireArrayRawData(temp) }
            try {
                unsafe {
                    memcpy(
                        CPointer<Unit>(dstHandle.pointer),
                        CPointer<Unit>(srcHandle.pointer),
                        UIntNative(readLen)
                    )
                }
            } finally {
                unsafe {
                    releaseArrayRawData(srcHandle)
                    releaseArrayRawData(dstHandle)
                }
            }
            consumed += readLen
        }
        return readLen
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        file.close()
    }

    public func seek(offset: Int64): Bool {
        if (closed || offset < 0 || offset > length) {
            return false
        }
        try {
            file.seek(SeekPosition.Begin(startOffset + offset))
            consumed = offset
            return true
        } catch (_: Exception) {
            return false
        }
    }

    public func isClosed(): Bool {
        return closed
    }
}

class ZipStoredEntryReader <: EntryReader {
    private let rawStream: LimitedFileInputStream
    private let size: Int64

    public init(rawStream: LimitedFileInputStream, size: Int64) {
        this.rawStream = rawStream
        this.size = size
    }

    public func getSize(): Int64 {
        return size
    }

    public func read(buffer: Array<Byte>): Int64 {
        return rawStream.read(buffer)
    }

    public func close(): Unit {
        rawStream.close()
    }

    public func seek(offset: Int64): Bool {
        return rawStream.seek(offset)
    }
}

class ZipDeflateEntryReader <: EntryReader {
    private let rawStream: LimitedFileInputStream
    private let inflater: DecompressInputStream
    private let size: Int64
    private var closed: Bool = false

    public init(rawStream: LimitedFileInputStream, inflater: DecompressInputStream, size: Int64) {
        this.rawStream = rawStream
        this.inflater = inflater
        this.size = size
    }

    public func getSize(): Int64 {
        return size
    }

    public func read(buffer: Array<Byte>): Int64 {
        if (closed) {
            return 0
        }
        return inflater.read(buffer)
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        try { inflater.close() } catch (_: Exception) {}
        rawStream.close()
    }

    public func seek(_: Int64): Bool {
        return false
    }
}

public class ZipIndexedEntryReaderFactory {
    private static let localHeaderSignature: UInt32 = 0x04034b50u32

    public static func open(actualPath: String, entry: ArchivePackageEntryRecord): Option<EntryReader> {
        if (entry.compressedSize < 0 || entry.uncompressedSize < 0 || entry.isEncrypted) {
            return None
        }

        var dataOffset = entry.dataOffset
        if (dataOffset < 0) {
            if (entry.localHeaderOffset < 0) {
                return None
            }
            dataOffset = resolveDataOffset(actualPath, entry.localHeaderOffset)
            if (dataOffset < 0) {
                return None
            }
        }

        if (entry.compressionMethod == 0) {
            let stream = LimitedFileInputStream(actualPath, dataOffset, entry.compressedSize)
            return Some(ZipStoredEntryReader(stream, entry.uncompressedSize))
        }

        if (entry.compressionMethod == 8) {
            try {
                let stream = LimitedFileInputStream(actualPath, dataOffset, entry.compressedSize)
                let inflater = DecompressInputStream(stream, wrap: DeflateFormat, bufLen: 65536)
                return Some(ZipDeflateEntryReader(stream, inflater, entry.uncompressedSize))
            } catch (_: Exception) {
                return None
            }
        }

        return None
    }

    private static func resolveDataOffset(actualPath: String, localHeaderOffset: Int64): Int64 {
        try {
            let file = File(Path(actualPath), Read)
            try {
                file.seek(SeekPosition.Begin(localHeaderOffset))
                let header = Array<Byte>(30, repeat: 0)
                let n = file.read(header)
                if (n < 30 || readUInt32LE(header, 0) != localHeaderSignature) {
                    return -1
                }
                let nameLen = Int64(readUInt16LE(header, 26))
                let extraLen = Int64(readUInt16LE(header, 28))
                return localHeaderOffset + 30 + nameLen + extraLen
            } finally {
                file.close()
            }
        } catch (_: Exception) {
            return -1
        }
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
}
