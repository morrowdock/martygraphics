// SPDX-License-Identifier: Apache-2.0
// Swift standard library only: no `import`, so the decoder builds without Foundation (portability step 2, seam 1).

/// UTF-8 JSON text to `MGJSON`, with the result of `JSONSerialization.jsonObject(with:)` followed by `MGJSON(any:)` on
/// macOS 27.2.1 (`docs/PORTABILITY-STEP2-JSON.md`). nil where that path gives nil: the system parser refuses the text,
/// or the conversion refuses a value it keeps (a non-finite number, or a container nested deeper than `maxDepth`).
///
/// Entry points still run their own checks first and in the same order: the raw-byte bound, UTF-8 only
/// (`MGJSON.dataRefusal`), the nesting pre-scan, and for scenes the repeated-key scan. This decoder refuses the same text
/// again on its own (invalid UTF-8, nesting over `maxDepth`), so it never fails open when called alone.
enum MGJSONDecode {
    /// The deepest nesting of arrays and objects it accepts: `MGLimits.depth`.
    static let maxDepth = 64

    static func value(_ bytes: [UInt8], fragments: Bool = false) -> MGJSON? {
        bytes.withUnsafeBufferPointer { value($0, fragments: fragments) }
    }

    static func value(_ bytes: UnsafeBufferPointer<UInt8>, fragments: Bool) -> MGJSON? {
        var reader = MGJSONReader(bytes: bytes)
        guard let (json, kept) = try? reader.document(fragments: fragments), kept else { return nil }
        return json
    }
}

/// The text is not JSON that the system parser accepts.
struct MGJSONRefusal: Error {}

/// One pass over the bytes. Each value comes back with `kept`: false when `MGJSON(any:)` would refuse it (a non-finite
/// number). The system parser keeps the first value of a repeated key and drops the others before that conversion
/// runs, so a dropped value's `kept` does not count.
struct MGJSONReader {
    let bytes: UnsafeBufferPointer<UInt8>
    var at = 0

    init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    /// One leading UTF-8 byte order mark, whitespace, one value, whitespace. Without `fragments` the value must be an
    /// array or an object.
    mutating func document(fragments: Bool) throws -> (MGJSON, Bool) {
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { at = 3 }
        skipSpace()
        guard at < bytes.count else { throw MGJSONRefusal() }
        let first = bytes[at]
        if !fragments, first != UInt8(ascii: "["), first != UInt8(ascii: "{") { throw MGJSONRefusal() }
        let result = try value(level: 0)
        skipSpace()
        guard at == bytes.count else { throw MGJSONRefusal() }
        return result
    }

    private var current: UInt8? { at < bytes.count ? bytes[at] : nil }

    /// JSON whitespace only: space, tab, line feed, carriage return.
    private mutating func skipSpace() {
        while let b = current, b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { at += 1 }
    }

    private mutating func expect(_ b: UInt8) throws {
        guard current == b else { throw MGJSONRefusal() }
        at += 1
    }

    private mutating func value(level: Int) throws -> (MGJSON, Bool) {
        guard let b = current else { throw MGJSONRefusal() }
        switch b {
        case UInt8(ascii: "{"): return try object(level: level)
        case UInt8(ascii: "["): return try array(level: level)
        case UInt8(ascii: "\""): return (.string(try string()), true)
        case UInt8(ascii: "t"): try literal("true"); return (.bool(true), true)
        case UInt8(ascii: "f"): try literal("false"); return (.bool(false), true)
        case UInt8(ascii: "n"): try literal("null"); return (.null, true)
        default: return try number()
        }
    }

    private mutating func literal(_ word: StaticString) throws {
        let n = word.utf8CodeUnitCount
        guard bytes.count - at >= n else { throw MGJSONRefusal() }
        for k in 0..<n where bytes[at + k] != word.utf8Start[k] { throw MGJSONRefusal() }
        at += n
    }

    /// `[`, values separated by commas, `]`. One comma after the last value is allowed, as the system parser allows it.
    private mutating func array(level: Int) throws -> (MGJSON, Bool) {
        guard level < MGJSONDecode.maxDepth else { throw MGJSONRefusal() }
        at += 1
        var out: [MGJSON] = []
        var kept = true
        skipSpace()
        if current == UInt8(ascii: "]") { at += 1; return (.array(out), true) }
        while true {
            let (item, good) = try value(level: level + 1)
            out.append(item)
            kept = kept && good
            if try closes(UInt8(ascii: "]")) { return (.array(out), kept) }
        }
    }

    /// `{`, `"key": value` pairs separated by commas, `}`; one comma after the last pair is allowed. A repeated key
    /// keeps its first value. Keys compare as Swift strings (see `docs/PORTABILITY-STEP2-JSON.md` for keys that are
    /// canonically equivalent but not the same scalars).
    private mutating func object(level: Int) throws -> (MGJSON, Bool) {
        guard level < MGJSONDecode.maxDepth else { throw MGJSONRefusal() }
        at += 1
        var out: [String: MGJSON] = [:]
        var kept = true
        skipSpace()
        if current == UInt8(ascii: "}") { at += 1; return (.object(out), true) }
        while true {
            guard current == UInt8(ascii: "\"") else { throw MGJSONRefusal() }
            let key = try string()
            skipSpace()
            try expect(UInt8(ascii: ":"))
            skipSpace()
            let (item, good) = try value(level: level + 1)
            if out[key] == nil {
                out[key] = item
                kept = kept && good
            }
            if try closes(UInt8(ascii: "}")) { return (.object(out), kept) }
        }
    }

    /// After a member: true at the closing bracket (also after one trailing comma), false after a comma that a member
    /// follows.
    private mutating func closes(_ close: UInt8) throws -> Bool {
        skipSpace()
        if current == close { at += 1; return true }
        try expect(UInt8(ascii: ","))
        skipSpace()
        if current == close { at += 1; return true }
        return false
    }
}

// MARK: strings

extension MGJSONReader {
    /// A string's scalars. Raw bytes below U+0020 are refused, escapes are decoded, and one U+FEFF at the start of the
    /// decoded text is dropped (the system parser builds its strings as CoreFoundation does, which treats it as a byte
    /// order mark): `"﻿a"` and a raw U+FEFF before `a` both give `a`.
    fileprivate mutating func string() throws -> String {
        at += 1
        var out: [UInt8] = []
        while true {
            guard let b = current else { throw MGJSONRefusal() }
            if b == UInt8(ascii: "\"") { at += 1; break }
            if b < 0x20 { throw MGJSONRefusal() }
            if b == UInt8(ascii: "\\") { try escape(into: &out); continue }
            if b < 0x80 { out.append(b); at += 1; continue }
            try copyScalar(into: &out)
        }
        let start = out.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        return String(decoding: out[start...], as: UTF8.self)
    }

    private mutating func escape(into out: inout [UInt8]) throws {
        guard at + 1 < bytes.count else { throw MGJSONRefusal() }
        let c = bytes[at + 1]
        at += 2
        switch c {
        case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(c)
        case UInt8(ascii: "b"): out.append(0x08)
        case UInt8(ascii: "f"): out.append(0x0C)
        case UInt8(ascii: "n"): out.append(0x0A)
        case UInt8(ascii: "r"): out.append(0x0D)
        case UInt8(ascii: "t"): out.append(0x09)
        case UInt8(ascii: "u"):
            let scalar = try unicodeEscape()
            UTF8.encode(scalar) { out.append($0) }
        default: throw MGJSONRefusal()
        }
    }

    /// `\uXXXX` after the `u`; a high surrogate must be followed by `\u` and a low surrogate. A lone surrogate is refused.
    private mutating func unicodeEscape() throws -> Unicode.Scalar {
        let unit = try hex4()
        if (0xDC00...0xDFFF).contains(unit) { throw MGJSONRefusal() }
        guard (0xD800...0xDBFF).contains(unit) else { return Unicode.Scalar(unit)! }
        guard at + 1 < bytes.count, bytes[at] == UInt8(ascii: "\\"), bytes[at + 1] == UInt8(ascii: "u") else {
            throw MGJSONRefusal()
        }
        at += 2
        let low = try hex4()
        guard (0xDC00...0xDFFF).contains(low) else { throw MGJSONRefusal() }
        let value: UInt32 = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
        return Unicode.Scalar(value)!
    }

    private mutating func hex4() throws -> UInt32 {
        guard bytes.count - at >= 4 else { throw MGJSONRefusal() }
        var v: UInt32 = 0
        for _ in 0..<4 {
            let b = bytes[at]
            let d: UInt32
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): d = UInt32(b) - 48
            case UInt8(ascii: "a")...UInt8(ascii: "f"): d = UInt32(b) - 87
            case UInt8(ascii: "A")...UInt8(ascii: "F"): d = UInt32(b) - 55
            default: throw MGJSONRefusal()
            }
            v = v * 16 + d
            at += 1
        }
        return v
    }

    /// One well-formed UTF-8 sequence of two to four bytes (no overlong form, no surrogate, nothing past U+10FFFF).
    private mutating func copyScalar(into out: inout [UInt8]) throws {
        let lead = bytes[at]
        let (count, low, high): (Int, UInt8, UInt8)
        switch lead {
        case 0xC2...0xDF: (count, low, high) = (2, 0x80, 0xBF)
        case 0xE0: (count, low, high) = (3, 0xA0, 0xBF)
        case 0xE1...0xEC, 0xEE...0xEF: (count, low, high) = (3, 0x80, 0xBF)
        case 0xED: (count, low, high) = (3, 0x80, 0x9F)
        case 0xF0: (count, low, high) = (4, 0x90, 0xBF)
        case 0xF1...0xF3: (count, low, high) = (4, 0x80, 0xBF)
        case 0xF4: (count, low, high) = (4, 0x80, 0x8F)
        default: throw MGJSONRefusal()
        }
        guard bytes.count - at >= count else { throw MGJSONRefusal() }
        for k in 1..<count {
            let b = bytes[at + k]
            let (lo, hi): (UInt8, UInt8) = k == 1 ? (low, high) : (0x80, 0xBF)
            guard b >= lo, b <= hi else { throw MGJSONRefusal() }
        }
        out.append(contentsOf: bytes[at..<(at + count)])
        at += count
    }
}

// MARK: numbers

extension MGJSONReader {
    /// A number token in JSON grammar (`-`, `0` or a digit run without a leading zero, an optional fraction and an
    /// optional exponent), then its value by `MGJSONNumber`.
    fileprivate mutating func number() throws -> (MGJSON, Bool) {
        let start = at
        var token = MGJSONNumber.Token()
        if current == UInt8(ascii: "-") { token.negative = true; at += 1 }
        token.intDigits = digitRun()
        guard token.intDigits > 0 else { throw MGJSONRefusal() }
        if token.intDigits > 1, bytes[at - token.intDigits] == UInt8(ascii: "0") { throw MGJSONRefusal() }
        token.intIsZero = token.intDigits == 1 && bytes[at - 1] == UInt8(ascii: "0")
        if current == UInt8(ascii: ".") {
            at += 1
            token.fracDigits = digitRun()
            guard token.fracDigits > 0 else { throw MGJSONRefusal() }
        }
        if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
            at += 1
            let signed = current == UInt8(ascii: "+") || current == UInt8(ascii: "-")
            if signed { at += 1 }
            let digits = digitRun()
            guard digits > 0 else { throw MGJSONRefusal() }
            token.exponentChars = digits + (signed ? 1 : 0)
        }
        let text = UnsafeBufferPointer(rebasing: bytes[start..<at])
        let d = try MGJSONNumber.value(text, token)
        return (.number(d), d.isFinite)
    }

    private mutating func digitRun() -> Int {
        let start = at
        while let b = current, b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") { at += 1 }
        return at - start
    }
}

/// The value the system parser and `MGJSON.number(of:)` give a number token (macOS 27.2.1, see
/// `docs/PORTABILITY-STEP2-JSON.md`):
///
/// 1. An exponent written with more than four characters after `e` (sign included) is refused: `1e0001` is read,
///    `1e+0001` and `1e-1000` are not.
/// 2. An integer (no fraction, no exponent) that fits `Int64`, else a non-negative one that fits `UInt64`, is exact; past
///    ±2^53 its `Double` moves one step away from zero when the conversion rounded toward zero.
/// 3. Otherwise a token with more than 17 digits (not counting the `0` of `0.`) is read as a Foundation `Decimal`
///    (`MGJSONDecimal`): its `Double` is not correctly rounded. A `Decimal` that does not exist (overflow, underflow) is
///    refused.
/// 4. Otherwise the correctly rounded `Double`. +∞ and NaN are refused; −∞ is kept (and `MGJSON` then refuses it).
/// 5. A value from 3 or 4 that is exactly ±2^53 moves one step away from zero.
enum MGJSONNumber {
    struct Token {
        var negative = false
        var intDigits = 0
        var intIsZero = false
        var fracDigits = 0
        var exponentChars = 0
        var isInteger: Bool { fracDigits == 0 && exponentChars == 0 }
    }

    /// 2^53: from here on a `Double` no longer holds every integer.
    static let exactLimit = 9_007_199_254_740_992.0

    static func value(_ text: UnsafeBufferPointer<UInt8>, _ token: Token) throws -> Double {
        guard token.exponentChars <= 4 else { throw MGJSONRefusal() }
        if token.isInteger, let d = integer(text, negative: token.negative) { return d }
        let digits = token.intDigits + token.fracDigits - (token.intIsZero ? 1 : 0)
        let d: Double
        if digits > 17 {
            guard let decimal = MGJSONDecimal(text) else { throw MGJSONRefusal() }
            d = decimal.doubleValue
        } else {
            guard let parsed = Double(String(decoding: text, as: UTF8.self)), !parsed.isNaN, parsed != .infinity else {
                throw MGJSONRefusal()
            }
            d = parsed
        }
        return Swift.abs(d) == exactLimit ? (d > 0 ? d.nextUp : d.nextDown) : d
    }

    /// The value of an integer token that fits `Int64` (or `UInt64` when not negative), else nil.
    static func integer(_ text: UnsafeBufferPointer<UInt8>, negative: Bool) -> Double? {
        var magnitude: UInt64 = 0
        for b in text.dropFirst(negative ? 1 : 0) {
            let (m, o1) = magnitude.multipliedReportingOverflow(by: 10)
            let (s, o2) = m.addingReportingOverflow(UInt64(b - UInt8(ascii: "0")))
            if o1 || o2 { return nil }
            magnitude = s
        }
        if negative {
            guard magnitude <= UInt64(Int64.max) + 1 else { return nil }
            return signed(magnitude == UInt64(Int64.max) + 1 ? Int64.min : -Int64(magnitude))
        }
        return magnitude <= UInt64(Int64.max) ? signed(Int64(magnitude)) : unsigned(magnitude)
    }

    /// `MGJSON.number(of:)` for an `Int64`.
    static func signed(_ v: Int64) -> Double {
        let d = Double(v)
        guard Swift.abs(d) >= exactLimit, d < 9_223_372_036_854_775_808.0 else { return d }
        guard Int64(d).magnitude < v.magnitude else { return d }
        return v > 0 ? d.nextUp : d.nextDown
    }

    /// `MGJSON.number(of:)` for a `UInt64` above `Int64.max`.
    static func unsigned(_ u: UInt64) -> Double {
        let d = Double(u)
        if d < 18_446_744_073_709_551_616.0, UInt64(d) < u { return d.nextUp }
        return d
    }
}
