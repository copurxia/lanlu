package postgresql_driver

import std.collection.*
import std.convert.*

/**
 * 参数绑定与列读取的统一值载体。
 * - 文本协议(resultFormat=0)下，所有值经 toText 序列化为 libpq 接受的文本。
 * - PGArray 用于写侧数组绑定(配合 $n::text[] 等 cast)。
 */
public enum PGValue {
    | PGInt64(Int64)
    | PGInt32(Int32)
    | PGFloat64(Float64)
    | PGBool(Bool)
    | PGText(String)
    | PGBytes(Array<UInt8>)
    | PGArray(Array<PGValue>)   // 一维(嵌套 PGArray 表多维)
    | PGJson(String)            // JSONB 文本
    | PGNull
}

/**
 * 将 PGValue 序列化为 libpq text 协议文本(用于 PQexecParams 绑定)。
 * PGNull 对应 paramValues 项为 NULL 指针(在调用层处理，此处不调用)。
 */
public func pgValueToText(v: PGValue): String {
    match (v) {
        case PGInt64(x) => x.toString()
        case PGInt32(x) => x.toString()
        case PGFloat64(x) => x.toString()
        case PGBool(b) => if (b) { "true" } else { "false" }
        case PGText(s) => s
        case PGJson(s) => s
        case PGBytes(b) => "\\x" + bytesToHex(b)   // BYTEA 文本输入格式
        case PGNull => ""
        case PGArray(elems) => formatPgArray(elems)
    }
}

// ===== PG 数组文本格式 =====
// {e1,e2,...};NULL 不加引号;数值/布尔直接字面量;字符串按需加双引号转义;空数组 {}。

public func formatPgArray(elems: Array<PGValue>): String {
    let out = ArrayList<UInt8>()
    out.add(123u8) // '{'
    for (i in 0..elems.size) {
        if (i > 0) {
            out.add(44u8) // ','
        }
        appendPgArrayElem(out, elems[i])
    }
    out.add(125u8) // '}'
    String.fromUtf8(out.toArray())
}

func appendPgArrayElem(out: ArrayList<UInt8>, e: PGValue): Unit {
    match (e) {
        case PGNull =>
            out.add(78u8); out.add(85u8); out.add(76u8); out.add(76u8) // "NULL"
        case PGInt64(x) =>
            for (c in x.toString().toArray()) { out.add(c) }
        case PGInt32(x) =>
            for (c in x.toString().toArray()) { out.add(c) }
        case PGFloat64(x) =>
            for (c in x.toString().toArray()) { out.add(c) }
        case PGBool(b) =>
            let s = if (b) { "true" } else { "false" }
            for (c in s.toArray()) { out.add(c) }
        case PGText(s) =>
            appendQuotedPgArrayElem(out, s)
        case PGJson(s) =>
            appendQuotedPgArrayElem(out, s)
        case PGBytes(b) =>
            appendQuotedPgArrayElem(out, "\\x" + bytesToHex(b))
        case PGArray(nested) =>
            let inner = formatPgArray(nested)
            for (c in inner.toArray()) { out.add(c) }
    }
}

// 字符串元素：含分隔符(逗号/花括号/双引号/反斜杠/空白)或为空串/NULL 文本时加双引号包裹，
// 内部双引号转 \"、反斜杠转 \\；否则原样追加。
func appendQuotedPgArrayElem(out: ArrayList<UInt8>, s: String): Unit {
    var needQuote = s.size == 0
    if (!needQuote) {
        for (b in s) {
            if (b == 44u8 || b == 123u8 || b == 125u8 || b == 34u8 || b == 92u8 || b == 32u8 || b == 9u8) {
                needQuote = true
                break
            }
        }
    }
    if (!needQuote && (s == "NULL" || s == "null")) {
        needQuote = true
    }
    if (needQuote) {
        out.add(34u8) // '"'
        for (b in s) {
            if (b == 34u8 || b == 92u8) {
                out.add(92u8) // '\'
            }
            out.add(b)
        }
        out.add(34u8) // '"'
    } else {
        for (b in s) {
            out.add(b)
        }
    }
}

// 字节数组 -> 小写十六进制串(无分隔)。
public func bytesToHex(b: Array<UInt8>): String {
    let digits = "0123456789abcdef".toArray()
    let out = Array<UInt8>(b.size * 2, { _ => 0u8 })
    var j = 0
    for (x in b) {
        out[j] = digits[Int64(x >> 4)]
        out[j + 1] = digits[Int64(x & 15u8)]
        j += 2
    }
    String.fromUtf8(out)
}

// 字节转 UInt8。
public func byteToHex(b: UInt8): String {
    let digits = "0123456789abcdef".toArray()
    let out = Array<UInt8>(2, { _ => 0u8 })
    out[0] = digits[Int64(b >> 4)]
    out[1] = digits[Int64(b & 15u8)]
    String.fromUtf8(out)
}

// ===== PG 数组文本解析(读侧)=====
// 解析 {e1,e2,NULL,...} 为字符串列表(去引号、反转义)。调用方按列类型再做标量解析。
public func parsePgArrayText(s: String): Array<String> {
    let n = s.size
    if (n < 2) {
        return Array<String>()
    }
    if (s[0] != 123u8 || s[n - 1] != 125u8) {
        return Array<String>()
    }
    // 直接在原串索引区间 [1, n-1) 上解析，避免先拷贝出 inner 数组。
    let innerLen = n - 2
    let tokens = ArrayList<String>()
    var cur = ArrayList<UInt8>()
    var inQ = false
    var i = 0
    while (i < innerLen) {
        let b = s[i + 1]
        if (b == 34u8 && !inQ) {
            inQ = true
            i += 1
            continue
        }
        if (b == 34u8 && inQ) {
            // 检查转义双引号 \"(在数组内双引号以 \" 表示)
            if (i + 1 < innerLen && s[i + 2] == 34u8) {
                cur.add(34u8)
                i += 2
                continue
            }
            inQ = false
            i += 1
            continue
        }
        if (b == 92u8 && inQ && i + 1 < innerLen) {
            // 反斜杠转义：\" -> "，\\ -> \
            cur.add(s[i + 2])
            i += 2
            continue
        }
        if (b == 44u8 && !inQ) {
            tokens.add(String.fromUtf8(cur.toArray()))
            cur = ArrayList<UInt8>()
            i += 1
            continue
        }
        cur.add(b)
        i += 1
    }
    tokens.add(String.fromUtf8(cur.toArray()))
    // 未加引号的 NULL(任意大小写)统一为空串标记？保留原值，由调用方判定。
    return tokens.toArray()
}

/**
 * 解析 PG text 协议 BYTEA 输出格式 \xHEX 为字节数组。
 * 非 \x 前缀(传统转义格式)按尽力解析；此实现仅处理 hex 格式(PG 9.0+ 默认)。
 */
public func parseByteaHex(s: String): Array<UInt8> {
    if (s.size >= 2 && s[0] == 92u8 && s[1] == 120u8) {
        // \x 前缀：按 hex 长度预分配，直接按字节索引，避免额外拷贝
        let n = (s.size - 2) / 2
        let out = Array<UInt8>(n, { _ => 0u8 })
        var i = 0
        while (i < n) {
            let hi = hexVal(s[2 + i * 2])
            let lo = hexVal(s[2 + i * 2 + 1])
            out[i] = hi * 16u8 + lo
            i += 1
        }
        return out
    }
    // 非 hex 格式：返回原始字节(降级)
    return s.toArray()
}

func hexVal(c: UInt8): UInt8 {
    if (c >= 48u8 && c <= 57u8) { return c - 48u8 }          // '0'-'9'
    if (c >= 97u8 && c <= 102u8) { return c - 97u8 + 10u8 }  // 'a'-'f'
    if (c >= 65u8 && c <= 70u8) { return c - 65u8 + 10u8 }   // 'A'-'F'
    return 0u8
}
