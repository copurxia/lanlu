package lanlu.infrastructure.kv

import std.io.{ByteBuffer, readToEnd}
import std.time.*
import stdx.encoding.json.stream.*

public class KvTtlRecord {
    public var value: String = ""
    public var createdAt: Int64 = 0
    public var ttlSeconds: Int64 = 0

    public init() {}

    public init(value: String, ttlSeconds: Int64) {
        this.value = value
        this.createdAt = KvTtlRecordClock.nowSeconds()
        this.ttlSeconds = ttlSeconds
    }
}

public class KvTtlRecordCodec {
    public static func encode(record: KvTtlRecord): String {
        let out = ByteBuffer()
        let w = JsonWriter(out)
        w.startObject()
        w.writeName("value").writeValue(record.value)
        w.writeName("created_at").writeValue(record.createdAt)
        w.writeName("ttl_seconds").writeValue(record.ttlSeconds)
        w.endObject()
        w.flush()
        return String.fromUtf8(readToEnd(out))
    }

    public static func decode(payload: String): Option<KvTtlRecord> {
        if (payload.size == 0) {
            return None
        }

        // 直接用原字节构造 reader：省掉 trimAscii 与 rawData 两次整份拷贝。
        try {
            return decodeFrom(payload.toArray())
        } catch (_: Exception) {
            // 兼容带首尾空白的历史记录。
            let trimmed = payload.trimAscii()
            if (trimmed.size == 0) {
                return None
            }
            try {
                return decodeFrom(trimmed.toArray())
            } catch (_: Exception) {
                return None
            }
        }
    }

    private static func decodeFrom(bytes: Array<UInt8>): Option<KvTtlRecord> {
        let buf = ByteBuffer(bytes)
        let reader = JsonReader(buf)
        if (reader.peek() != Some(BeginObject)) {
            return None
        }

        let record = KvTtlRecord()
        reader.startObject()
        while (reader.peek() != EndObject) {
            let name = reader.readName()
            match (name) {
                case "value" => record.value = reader.readValue<String>()
                case "created_at" => record.createdAt = reader.readValue<Int64>()
                case "ttl_seconds" => record.ttlSeconds = reader.readValue<Int64>()
                case _ => reader.skip()
            }
        }
        reader.endObject()
        return Some(record)
    }
}

public class KvTtlRecords {
    public static func encode(value: String, ttlSeconds: Int64): String {
        return KvTtlRecordCodec.encode(KvTtlRecord(value, ttlSeconds))
    }

    public static func isExpired(record: KvTtlRecord): Bool {
        return record.ttlSeconds > 0 && (KvTtlRecordClock.nowSeconds() - record.createdAt) > record.ttlSeconds
    }
}

/**
 * 二进制 TTL 记录：给大 value（如整段 JSON 响应体）用的无转义封装。
 *
 * 为什么需要：JSON 包装会把 value 当字符串转义存储。实测 1.16MB value 下
 * JSON 包装的读路径（fromUtf8 + decode）分配 7.9MB / 16ms，写路径（encode）
 * 分配 6.6MB / 7ms——转义与反转义各自都要整份拷贝。二进制头只多 20 字节，
 * 读写各只需一次整份拷贝。
 *
 * 布局：magic(4B = "CJT1") + createdAt(Int64 小端) + ttlSeconds(Int64 小端) + payload。
 * magic 用于与既有 JSON 记录区分：读到非 magic 记录时调用方应回退 JSON 解码。
 */
public class KvTtlBytesRecord {
    public var value: Array<UInt8> = []
    public var createdAt: Int64 = 0
    public var ttlSeconds: Int64 = 0

    public init() {}
}

public class KvTtlBytesCodec {
    private static let headerSize: Int64 = 20

    public static func encode(value: Array<UInt8>, createdAt: Int64, ttlSeconds: Int64): Array<UInt8> {
        let out = Array<UInt8>(headerSize + value.size, repeat: 0)
        out[0] = 0x43 // C
        out[1] = 0x4A // J
        out[2] = 0x54 // T
        out[3] = 0x31 // 1
        for (i in 0..8) {
            out[4 + i] = UInt8((createdAt >> (8 * i)) & 0xFF)
            out[12 + i] = UInt8((ttlSeconds >> (8 * i)) & 0xFF)
        }
        for (i in 0..value.size) {
            out[headerSize + i] = value[i]
        }
        return out
    }

    /** 用当前时间作为 createdAt 编码。 */
    public static func encodeNow(value: Array<UInt8>, ttlSeconds: Int64): Array<UInt8> {
        return encode(value, KvTtlRecordClock.nowSeconds(), ttlSeconds)
    }

    public static func isBinary(payload: Array<UInt8>): Bool {
        return payload.size >= headerSize && payload[0] == 0x43 && payload[1] == 0x4A &&
            payload[2] == 0x54 && payload[3] == 0x31
    }

    public static func decode(payload: Array<UInt8>): Option<KvTtlBytesRecord> {
        if (!isBinary(payload)) {
            return None
        }
        var createdAt: Int64 = 0
        var ttlSeconds: Int64 = 0
        for (i in 0..8) {
            createdAt |= Int64(payload[4 + i]) << (8 * i)
            ttlSeconds |= Int64(payload[12 + i]) << (8 * i)
        }
        let record = KvTtlBytesRecord()
        record.createdAt = createdAt
        record.ttlSeconds = ttlSeconds
        record.value = payload[headerSize..payload.size]
        return Some(record)
    }

    public static func isExpired(record: KvTtlBytesRecord): Bool {
        return record.ttlSeconds > 0 && (KvTtlRecordClock.nowSeconds() - record.createdAt) > record.ttlSeconds
    }
}

private class KvTtlRecordClock {
    public static func nowSeconds(): Int64 {
        return DateTime.now().toUnixTimeStamp().toSeconds()
    }
}
