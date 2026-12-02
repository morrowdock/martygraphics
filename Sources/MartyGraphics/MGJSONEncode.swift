// SPDX-License-Identifier: Apache-2.0

/// Canonical JSON text of an `MGJSON` value without Foundation (portability step 2, seam 2,
/// docs/PORTABILITY-STEP2-ENCODE.md). It writes the bytes that `JSONSerialization.data(withJSONObject:options:)` with
/// `[.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]` writes for `MGJSON.any` on macOS 27.2.1:
///
/// - no white space; `null`, `true`, `false`;
/// - numbers as C `printf("%.17g")` (`0.1` is `0.10000000000000001`, `1e+17`, `-0`);
/// - strings with `"` and `\` escaped, U+0008, U+0009, U+000A, U+000C and U+000D as `\b \t \n \f \r`, the other code
///   points below U+0020 as `\u00xx` (lowercase), and every other code point as its UTF-8 bytes (`/`, DEL, U+2028 too);
/// - object members in `MGJSONKeyOrder`, a total order that equals Foundation's inside `MGJSONKeyOrder.isExact`.
///
/// `bytes` and `count` refuse (nil) a non-finite number and nesting deeper than `maxDepth`, as `MGJSON.canonicalData`
/// does, and never recurse deeper than `maxDepth` levels. The file uses the standard library only.
enum MGJSONEncode {
    /// `MGLimits.depth`: the most arrays and objects on one path. `JSONEncodeTests` checks that they agree.
    static let maxDepth: Int = 64

    /// The canonical bytes, or nil for a non-finite number or nesting deeper than `maxDepth`. `keyOrder` puts each
    /// object's keys in order; the tests pass Foundation's comparator to check everything but the order.
    static func bytes(_ value: MGJSON, keyOrder: ([String]) -> [String] = MGJSONKeyOrder.sorted) -> [UInt8]? {
        var out: [UInt8] = []
        return write(value, level: 0, order: keyOrder, into: &out) ? out : nil
    }

    /// `bytes(value)?.count`. Member order does not change the size, so this skips the key sort.
    static func count(_ value: MGJSON) -> Int? {
        var out: [UInt8] = []
        return write(value, level: 0, order: { $0 }, into: &out) ? out.count : nil
    }

    private static func write(_ value: MGJSON, level: Int, order: ([String]) -> [String], into out: inout [UInt8]) -> Bool {
        switch value {
        case .null: out.append(contentsOf: [110, 117, 108, 108])
        case .bool(let b): out.append(contentsOf: b ? [116, 114, 117, 101] : [102, 97, 108, 115, 101])
        case .number(let d):
            guard d.isFinite else { return false }
            out.append(contentsOf: number(d).utf8)
        case .string(let s): string(s, into: &out)
        case .array(let items):
            guard level < maxDepth else { return false }
            out.append(91)
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(44) }
                guard write(item, level: level + 1, order: order, into: &out) else { return false }
            }
            out.append(93)
        case .object(let members):
            guard level < maxDepth else { return false }
            let keys: [String] = order(Array(members.keys))
            out.append(123)
            for (i, key) in keys.enumerated() {
                if i > 0 { out.append(44) }
                string(key, into: &out)
                out.append(58)
                guard let item = members[key], write(item, level: level + 1, order: order, into: &out) else { return false }
            }
            out.append(125)
        }
        return true
    }

    /// C `printf("%.17g")` of a finite double: the exact binary value rounded once to 17 significant digits, half to
    /// even; the `e±XX` form when the decimal exponent is below -4 or at least 17; trailing fraction zeros removed. An
    /// exact tie at 17 digits always keeps a 2 or a 7 as its last digit, so Apple's `%g` tie quirk
    /// (docs/PORTABILITY-STEP2-NUMBERS.md) cannot occur here.
    static func number(_ d: Double) -> String {
        if d == 0 { return d.sign == .minus ? "-0" : "0" }
        if d.magnitude < 1e17, d == d.rounded(.towardZero) { return String(Int64(d)) }
        let r: MGNumberFormat.Digits = MGNumberFormat.exact(d.magnitude).rounded(keeping: 17)
        let x: Int = r.point - 1
        let body: String = x < -4 || x >= 17
            ? r.scientificText(decimals: 16, marker: 101)
            : r.fixedText(decimals: 16 - x)
        return (d.sign == .minus ? "-" : "") + trimmed(body)
    }

    /// Removes trailing zeros after a decimal point, then the point itself; keeps an `e±XX` suffix.
    private static func trimmed(_ text: String) -> String {
        let e: String.Index = text.firstIndex(of: "e") ?? text.endIndex
        var body: Substring = text[..<e]
        if body.contains(".") {
            while body.hasSuffix("0") { body.removeLast() }
            if body.hasSuffix(".") { body.removeLast() }
        }
        return String(body) + String(text[e...])
    }

    /// A JSON string: quotes, the escapes listed on the type, UTF-8 for everything else.
    static func string(_ s: String, into out: inout [UInt8]) {
        let hex: [UInt8] = Array("0123456789abcdef".utf8)
        out.append(34)
        for b in s.utf8 {
            switch b {
            case 34: out.append(contentsOf: [92, 34])
            case 92: out.append(contentsOf: [92, 92])
            case 8: out.append(contentsOf: [92, 98])
            case 9: out.append(contentsOf: [92, 116])
            case 10: out.append(contentsOf: [92, 110])
            case 12: out.append(contentsOf: [92, 102])
            case 13: out.append(contentsOf: [92, 114])
            case 0..<32: out.append(contentsOf: [92, 117, 48, 48, hex[Int(b >> 4)], hex[Int(b & 15)]])
            default: out.append(b)
            }
        }
        out.append(34)
    }
}

/// The key order: a total order that equals `JSONSerialization`'s `.sortedKeys` order on macOS 27.2.1 inside the exact
/// domain (`isExact(_:)` for one object's keys).
///
/// Foundation sorts with `compare(_:options: [.numeric, .caseInsensitive, .forcedOrdering], range:, locale:)`, which
/// runs CoreFoundation's `CFStringCompareWithOptionsAndLocale` (swift-corelibs-foundation `CFString.c` and
/// `CFStringUtilities.c`, Apache-2.0; checked against 416,384 measured pairs). It scans both keys, compares two runs of
/// ASCII digits by value (a `UInt64` that wraps), and at the first other difference hands the rest of both keys to ICU
/// root collation. When two digit runs have the same value but not the same length (`1` and `01`) it records "shorter
/// first", folds case from then on and goes on scanning. That comparator is not transitive: `0A` < `00a` < `0a` DEL
/// < `0A`, and with runs of 20 or more digits too. A sort needs a strict weak order, so this file does not copy it.
///
/// This order compares one key for each string, ICU root style, which is a total order:
///
/// 1. primary weights: ASCII white space, punctuation and symbols in the ICU root order, then numbers by value (leading
///    zeros ignored), then letters (case ignored), then other code points by value; ASCII controls other than
///    U+0009...U+000D are ignorable;
/// 2. then case, lower before upper, in order;
/// 3. then code points.
///
/// When no two keys of an object meet, at their first difference, two digit runs of equal value and different lengths,
/// Foundation never records anything, and its result is this order (the scan's prefix is equal, so ICU on the rest
/// decides as ICU on the whole key would). `isExact(_:)` checks that and the other limits of the domain: ASCII, at most
/// 64 UTF-16 units (CoreFoundation compares longer keys in pieces), no run of more than 19 digits. Outside the domain
/// this order may differ from Foundation's, which there may be non-transitive and change between processes. The size of
/// the encoded value never depends on the order.
enum MGJSONKeyOrder {
    /// The keys in order. The order is total, so the result never depends on dictionary order.
    static func sorted(_ keys: [String]) -> [String] {
        let scalars: [[UInt32]] = keys.map { $0.unicodeScalars.map(\.value) }
        let weights: [[Element]] = scalars.map { elements($0[...]) }
        var order: [Int] = Array(keys.indices)
        order.sort { compare(weights[$0], scalars[$0], weights[$1], scalars[$1]) < 0 }
        return order.map { keys[$0] }
    }

    /// -1, 0 or 1; 0 only for equal code points.
    static func compare(_ a: [UInt32], _ b: [UInt32]) -> Int { compare(elements(a[...]), a, elements(b[...]), b) }

    /// True when Foundation's order of these keys (the members of one object) is this order: every key is ASCII, at
    /// most 64 UTF-16 units and has no run of more than 19 digits, and no two keys first differ in the zero padding of a
    /// number (`x1` and `x01`).
    static func isExact(_ keys: [String]) -> Bool { keys.allSatisfy(isExact) && !hasPaddingPair(keys) }

    /// True when two of the keys first differ in the zero padding of a number (`x1` and `x01`): there Foundation
    /// records "shorter first" and its comparator can stop being transitive.
    static func hasPaddingPair(_ keys: [String]) -> Bool {
        let tokens: [[Token]] = keys.map { self.tokens($0.unicodeScalars.map(\.value)) }
        for i in tokens.indices {
            for j in tokens.indices where j > i && paddingFirst(tokens[i], tokens[j]) { return true }
        }
        return false
    }

    /// The limits for one key: ASCII, at most 64 UTF-16 units, no run of more than 19 digits.
    static func isExact(_ key: String) -> Bool {
        guard key.utf16.count <= 64 else { return false }
        var run: Int = 0
        for b in key.utf8 {
            guard b < 128 else { return false }
            run = b >= 48 && b <= 57 ? run + 1 : 0
            if run > 19 { return false }
        }
        return true
    }

    /// A character, or a run of digits with its value (leading zeros dropped).
    private struct Token: Equatable {
        var scalars: ArraySlice<UInt32>
        var value: ArraySlice<UInt32>?
    }

    private static func tokens(_ s: [UInt32]) -> [Token] {
        var out: [Token] = []
        var k: Int = 0
        while k < s.count {
            guard isDigit(s[k]) else { out.append(Token(scalars: s[k...k], value: nil)); k += 1; continue }
            var end: Int = k
            while end < s.count && isDigit(s[end]) { end += 1 }
            var first: Int = k
            while first < end && s[first] == 48 { first += 1 }
            out.append(Token(scalars: s[k..<end], value: s[first..<end]))
            k = end
        }
        return out
    }

    /// True when the first token that differs is a pair of digit runs with the same value.
    private static func paddingFirst(_ a: [Token], _ b: [Token]) -> Bool {
        for (x, y) in zip(a, b) where !x.scalars.elementsEqual(y.scalars) {
            guard let vx = x.value, let vy = y.value else { return false }
            return vx.elementsEqual(vy)
        }
        return false
    }

    private static func isDigit(_ c: UInt32) -> Bool { c >= 48 && c <= 57 }

    /// One primary weight: `group` 0 white space and punctuation, 1 a number, 2 a letter, 3 other (non-ASCII).
    private struct Element {
        var group: UInt8
        var weight: UInt32
        var digits: ArraySlice<UInt32>
        var upper: Bool
    }

    /// ICU root order of ASCII white space, punctuation and symbols (from the probe; the letters and digits follow).
    private static let symbols: [UInt32] = Array("\t\n\u{0B}\u{0C}\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$".unicodeScalars.map(\.value))

    private static let symbolRank: [UInt32: UInt32] = {
        var rank: [UInt32: UInt32] = [:]
        for (i, c) in symbols.enumerated() { rank[c] = UInt32(i) }
        return rank
    }()

    private static func elements(_ s: ArraySlice<UInt32>) -> [Element] {
        var out: [Element] = []
        var k: Int = s.startIndex
        while k < s.endIndex {
            let c: UInt32 = s[k]
            if isDigit(c) {
                var end: Int = k
                while end < s.endIndex && isDigit(s[end]) { end += 1 }
                var first: Int = k
                while first < end && s[first] == 48 { first += 1 }
                out.append(Element(group: 1, weight: 0, digits: s[first..<end], upper: false))
                k = end
                continue
            }
            if let rank = symbolRank[c] {
                out.append(Element(group: 0, weight: rank, digits: [], upper: false))
            } else if (65...90).contains(c) || (97...122).contains(c) {
                out.append(Element(group: 2, weight: c | 32, digits: [], upper: c <= 90))
            } else if c >= 128 {
                out.append(Element(group: 3, weight: c, digits: [], upper: false))
            }
            k += 1   // the remaining ASCII controls are ignorable
        }
        return out
    }

    private static func primary(_ x: Element, _ y: Element) -> Int {
        if x.group != y.group { return x.group < y.group ? -1 : 1 }
        if x.group == 1 {
            if x.digits.count != y.digits.count { return x.digits.count < y.digits.count ? -1 : 1 }
            return x.digits.elementsEqual(y.digits) ? 0 : (x.digits.lexicographicallyPrecedes(y.digits) ? -1 : 1)
        }
        return x.weight == y.weight ? 0 : (x.weight < y.weight ? -1 : 1)
    }

    /// Primary weights, then case (lower first), then code points.
    private static func compare(_ ea: [Element], _ a: [UInt32], _ eb: [Element], _ b: [UInt32]) -> Int {
        for (x, y) in zip(ea, eb) {
            let p: Int = primary(x, y)
            if p != 0 { return p }
        }
        if ea.count != eb.count { return ea.count < eb.count ? -1 : 1 }
        for (x, y) in zip(ea, eb) where x.upper != y.upper { return x.upper ? 1 : -1 }
        if a == b { return 0 }
        return a.lexicographicallyPrecedes(b) ? -1 : 1
    }
}
