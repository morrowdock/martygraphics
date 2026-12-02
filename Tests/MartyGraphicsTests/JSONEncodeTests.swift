// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@testable import MartyGraphics

/// Portability step 2, seam 2: `MGJSONEncode` against the shared fixtures and (Apple only) the `JSONSerialization`
/// encode that `MGJSON.canonicalData` used before step 2. See docs/PORTABILITY-STEP2-ENCODE.md.
final class JSONEncodeTests: XCTestCase {
    private struct Case {
        let name: String
        let value: MGJSON
        let bytes: [UInt8]?
        let count: Int?
        /// Foundation's bytes where its key order differs (keys outside `MGJSONKeyOrder.isExact`).
        let foundation: [UInt8]?
        /// Foundation's comparator is not transitive on these keys: its order is not defined, only its size.
        let unstable: Bool
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    private static func fixtures() throws -> [Case] {
        let url = root.appendingPathComponent("docs/fixtures/semantics/json-encode/cases.json")
        let doc = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(doc["format"] as? String, "mg-json-encode/1")
        return (doc["cases"] as? [[String: Any]] ?? []).map { item in
            let hex: [UInt8]? = (item["hex"] as? String).map { h in
                let a: [Character] = Array(h)
                return stride(from: 0, to: a.count, by: 2).map { UInt8(String(a[$0..<($0 + 2)]), radix: 16)! }
            }
            return Case(name: item["name"] as? String ?? "?", value: node(item["value"]),
                        bytes: hex ?? (item["text"] as? String).map { Array($0.utf8) }, count: item["count"] as? Int,
                        foundation: (item["foundation"] as? String).map { Array($0.utf8) },
                        unstable: item["foundationUnstable"] as? Bool ?? false)
        }
    }

    /// A fixture text or key: a string, or `{"scalars": "feff.61"}`.
    private static func text(_ item: Any?) -> String {
        if let s = item as? String { return s }
        var out = ""
        for p in ((item as? [String: Any])?["scalars"] as? String ?? "").split(separator: ".") {
            out.unicodeScalars.append(Unicode.Scalar(UInt32(p, radix: 16)!)!)
        }
        return out
    }

    /// A fixture value node (tools/json_encode.py).
    private static func node(_ item: Any?) -> MGJSON {
        let a = item as? [Any] ?? []
        switch a.first as? String ?? "" {
        case "t": return .bool(true)
        case "f": return .bool(false)
        case "d": return .number(Double(bitPattern: UInt64(a[1] as? String ?? "", radix: 16)!))
        case "s": return .string(text(a[1]))
        case "a": return .array((a[1] as? [Any] ?? []).map(node))
        case "o":
            var o: [String: MGJSON] = [:]
            for m in a[1] as? [[Any]] ?? [] { o[text(m[0])] = node(m[1]) }
            return .object(o)
        case "nest":
            var v = node(a[3])
            for _ in 0..<(a[2] as? Int ?? 0) { v = (a[1] as? String) == "a" ? .array([v]) : .object(["k": v]) }
            return v
        default: return .null
        }
    }

    private static func exactKeys(_ value: MGJSON) -> Bool {
        switch value {
        case .array(let a): return a.allSatisfy(exactKeys)
        case .object(let o): return MGJSONKeyOrder.isExact(Array(o.keys)) && o.values.allSatisfy(exactKeys)
        default: return true
        }
    }

    /// True when some object's keys are where Foundation's comparator can stop being transitive: a run of 20 or more
    /// digits, or two keys that first differ in the zero padding of a number.
    private static func unstable(_ value: MGJSON) -> Bool {
        switch value {
        case .array(let a): return a.contains(where: unstable)
        case .object(let o):
            let keys = Array(o.keys)
            return keys.contains { $0.unicodeScalars.split { !(48...57).contains($0.value) }.contains { $0.count >= 20 } }
                || MGJSONKeyOrder.hasPaddingPair(keys) || o.values.contains(where: unstable)
        default: return false
        }
    }

    func testSharedFixtures() throws {
        let cases = try Self.fixtures()
        XCTAssertGreaterThanOrEqual(cases.count, 100)
        for c in cases {
            let got = MGJSONEncode.bytes(c.value)
            XCTAssertEqual(got, c.bytes, c.name)
            XCTAssertEqual(MGJSONEncode.count(c.value), c.count, c.name)
            XCTAssertEqual(c.bytes?.count, c.count, c.name)
            // A recorded Foundation text only for keys outside the exact domain, with another order and the same size.
            if c.foundation != nil || c.unstable { XCTAssertFalse(Self.exactKeys(c.value), c.name) }
            if let foundation = c.foundation {
                XCTAssertNotEqual(foundation, c.bytes, c.name)
                XCTAssertEqual(foundation.count, c.count, c.name)
            }
        }
    }

    func testLimitsAgreeWithThePackage() {
        XCTAssertEqual(MGJSONEncode.maxDepth, MGLimits.depth)
    }

    /// The encoder refuses what `canonicalData` refuses, by itself, and counts without sorting.
    func testFailsClosedAndCountsWithoutTheSort() {
        var deep: MGJSON = .null
        for _ in 0..<MGLimits.depth { deep = .array([deep]) }
        XCTAssertEqual(MGJSONEncode.count(deep), 2 * MGLimits.depth + 4)
        XCTAssertNil(MGJSONEncode.bytes(.array([deep])))
        XCTAssertNil(MGJSONEncode.count(.object(["k": deep])))
        for bad in [Double.nan, .infinity, -.infinity] {
            XCTAssertNil(MGJSONEncode.bytes(.object(["a": .array([.number(bad)])])))
            XCTAssertNil(MGJSONEncode.count(.number(bad)))
        }
        let keys: [String] = ["b", "B", "a10", "a9", " ", "_", "\u{E9}", "z"]
        var o: [String: MGJSON] = [:]
        for k in keys { o[k] = .string(k) }
        XCTAssertEqual(MGJSONEncode.count(.object(o)), MGJSONEncode.bytes(.object(o))?.count)
        XCTAssertEqual(MGJSONKeyOrder.sorted(keys), [" ", "_", "a9", "a10", "b", "B", "z", "\u{E9}"])
    }

    /// The order is total for any keys: antisymmetric, transitive, no ties between different keys. Foundation's own
    /// comparator is not (`0A` < `00a` < `0a` DEL < `0A`, and with runs of 20 or more digits).
    func testKeyOrderIsTotal() {
        var sweep = EncodeSweep(state: 0x4B45_594F_5244_4552)
        for n in 0..<20_000 {
            let a = sweep.asciiKey(), b = sweep.variant(a), c = sweep.below(2) == 0 ? sweep.variant(b) : sweep.key(near: [a])
            let s: [[UInt32]] = [a, b, c].map { $0.unicodeScalars.map(\.value) }
            let ab = MGJSONKeyOrder.compare(s[0], s[1]), bc = MGJSONKeyOrder.compare(s[1], s[2])
            let ac = MGJSONKeyOrder.compare(s[0], s[2])
            XCTAssertEqual(ab, -MGJSONKeyOrder.compare(s[1], s[0]), "\(n)")
            XCTAssertEqual(ab == 0, a == b, "\(n)")
            if ab < 0 && bc < 0 { XCTAssertLessThan(ac, 0, "\(n)") }
            if ab > 0 && bc > 0 { XCTAssertGreaterThan(ac, 0, "\(n)") }
        }
    }

    /// Key sets where Foundation's comparator is not transitive: the order is the same for every input order.
    func testNonTransitiveFoundationSetsSortTheSameWay() {
        let sets: [([String], [String])] = [
            (["0A", "00a", "0a\u{7F}"], ["00a", "0a\u{7F}", "0A"]),
            (["81m883876672569352707544632", "81m88387667256935270754463", "81m\u{7F}88387667256935270754463"],
             ["81m88387667256935270754463", "81m\u{7F}88387667256935270754463", "81m883876672569352707544632"]),
            (["18446744073709551616", "0", "1", "18446744073709551617"],
             ["0", "1", "18446744073709551616", "18446744073709551617"]),
        ]
        for (keys, want) in sets {
            XCTAssertFalse(MGJSONKeyOrder.isExact(keys), "\(keys)")
            for p in [keys, keys.reversed(), Array(keys.dropFirst()) + [keys[0]], [keys[1], keys[0]] + keys.dropFirst(2)] {
                XCTAssertEqual(MGJSONKeyOrder.sorted(p), want, "\(p)")
            }
        }
        XCTAssertTrue(MGJSONKeyOrder.hasPaddingPair(["a1", "a01"]))
        XCTAssertFalse(MGJSONKeyOrder.hasPaddingPair(["wheel01", "wheel02", "wheel10"]))
        XCTAssertTrue(MGJSONKeyOrder.isExact(["wheel01", "wheel02", "wheel10", "x0", "x9", "Title", "title"]))
    }

    #if canImport(Darwin)
    private static let collation = Locale(identifier: "")

    /// The comparator `JSONSerialization` sorts keys with (`.sortedKeys`).
    private static func foundationLess(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.numeric, .caseInsensitive, .forcedOrdering], range: a.startIndex..<a.endIndex,
                  locale: collation) == .orderedAscending
    }

    /// The `JSONSerialization` encode of `MGJSON.canonicalData` before step 2, after the same checks.
    private static func foundation(_ value: MGJSON) -> [UInt8]? {
        guard value.isEncodable, !value.nestsTooDeep else { return nil }
        return (try? JSONSerialization.data(withJSONObject: value.any,
                                            options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])).map { [UInt8]($0) }
    }

    func testFixturesMatchFoundation() throws {
        for c in try Self.fixtures() {
            autoreleasepool {
                let old = Self.foundation(c.value)
                XCTAssertEqual(c.value.canonicalByteCount, c.count ?? Int.max, c.name)
                guard !c.unstable else { XCTAssertEqual(old?.count, c.count, c.name); return }
                XCTAssertEqual(old, c.foundation ?? c.bytes, c.name)
                XCTAssertEqual(MGJSONEncode.bytes(c.value, keyOrder: { $0.sorted(by: Self.foundationLess) }), old, c.name)
            }
        }
    }

    private struct Tally {
        var values = 0, refused = 0, exact = 0, outside = 0, orderDiffers = 0, untestable = 0, pairs = 0, objects = 0
    }

    private static func objectCount(_ value: MGJSON) -> Int {
        switch value {
        case .array(let a): return a.reduce(0) { $0 + objectCount($1) }
        case .object(let o): return (o.count > 1 ? 1 : 0) + o.values.reduce(0) { $0 + objectCount($1) }
        default: return 0
        }
    }

    /// One sweep value: the old bytes against the encoder, `canonicalData` and `canonicalByteCount`.
    private static func compare(_ value: MGJSON, _ tally: inout Tally, _ n: Int) {
        tally.values += 1
        let got = MGJSONEncode.bytes(value), old = foundation(value)
        XCTAssertEqual(MGJSONEncode.count(value), got?.count, "\(n)")
        XCTAssertEqual(value.canonicalByteCount, got?.count ?? Int.max, "\(n)")
        guard let got, let old else {
            XCTAssertNil(got, "\(n)"); XCTAssertNil(old, "\(n)"); tally.refused += 1
            return
        }
        XCTAssertEqual(got.count, old.count, "\(n)")
        if exactKeys(value) {
            tally.exact += 1
            tally.objects += objectCount(value)
            XCTAssertEqual(got, old, "\(n)")
            XCTAssertEqual([UInt8](value.canonicalData), got, "\(n)")
        } else {
            tally.outside += 1
            if got != old { tally.orderDiffers += 1 }
        }
        if MGJSONEncode.bytes(value, keyOrder: { $0.sorted(by: foundationLess) }) != old {
            if unstable(value) { tally.untestable += 1 } else { XCTFail("\(n): bytes with Foundation's order") }
        }
    }

    /// `MG_ENCODE_SWEEP` seeded values (default 20,000), whole objects against Foundation, and up to twice as many
    /// ASCII key pairs in the domain against Foundation's comparator.
    func testSeededSweepMatchesFoundation() {
        let count = Int(ProcessInfo.processInfo.environment["MG_ENCODE_SWEEP"] ?? "") ?? 20_000
        var sweep = EncodeSweep(state: 0x4D47_454E_434F_4445)
        var tally = Tally()
        for n in 0..<count {
            autoreleasepool {
                Self.compare(sweep.value(), &tally, n)
                for _ in 0..<2 {
                    let a = sweep.asciiKey(), b = sweep.below(2) == 0 ? sweep.variant(a) : sweep.asciiKey()
                    guard a != b, MGJSONKeyOrder.isExact([a, b]) else { continue }
                    tally.pairs += 1
                    let ours = MGJSONKeyOrder.compare(a.unicodeScalars.map(\.value), b.unicodeScalars.map(\.value))
                    XCTAssertEqual(ours < 0, Self.foundationLess(a, b), "\(n): \(a.debugDescription) \(b.debugDescription)")
                }
            }
        }
        print("JSONEncodeTests sweep: \(tally.values) values, \(tally.refused) refused, \(tally.exact) with every key exact, "
              + "\(tally.objects) objects with 2+ members in them, \(tally.outside) with a key outside (order differs in "
              + "\(tally.orderDiffers), sizes equal), \(tally.untestable) where Foundation's comparator may not be transitive; "
              + "\(tally.pairs) key pairs in the domain")
        XCTAssertEqual(tally.values, count)
    }
    #endif
}

// BEGIN SWEEP GENERATOR
/// Seeded random `MGJSON` values and keys (SplitMix64). The same text is in `JSONEncodeTests` and the standalone check.
struct EncodeSweep {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }

    mutating func pick(_ s: String) -> String {
        let a: [Character] = Array(s)
        return String(a[below(a.count)])
    }

    /// A finite or non-finite double, mostly finite: bit patterns, integers, short decimals, 17-digit ties, edges.
    mutating func number() -> Double {
        switch below(12) {
        case 0: return Double(bitPattern: next())
        case 1: return Double(Int64(bitPattern: next()) >> Int64(below(64)))
        case 2: return Double(below(1_000_000)) / pow10(below(12))
        case 3: return Double(below(100_000)) * pow10(below(60)) / pow10(below(60))
        case 4:
            let k: Int = 2 + below(24)
            return Double(next() % (1 << 53) | 1) / Double(sign: .plus, exponent: k, significand: 1)
        case 5: return [0.0, -0.0, 1e17, 1e-4, 1e-5, 1e16, .leastNonzeroMagnitude, .leastNormalMagnitude, .greatestFiniteMagnitude][below(9)]
        case 6:
            let edge: Double = [1e17, 1e-4, 1e21, 9007199254740992, 1e-5, 0.1][below(6)]
            return below(2) == 0 ? edge.nextUp : edge.nextDown
        case 7: return below(50) == 0 ? [Double.nan, .infinity, -.infinity][below(3)] : Double(below(1000)) - 500
        case 8: return below(2) == 0 ? -Double(bitPattern: next() >> 2) : Double(bitPattern: next() >> 2)
        default: return Double(below(2_000_000)) / 1000 - 1000
        }
    }

    private func pow10(_ k: Int) -> Double {
        var p: Double = 1
        for _ in 0..<k { p *= 10 }
        return p
    }

    /// A scalar for text: ASCII, controls, escapes, Latin-1, separators, U+FEFF, BMP, non-BMP, combining marks.
    mutating func scalar() -> Unicode.Scalar {
        switch below(10) {
        case 0, 1, 2: return Unicode.Scalar(UInt8(32 + below(95)))
        case 3: return Unicode.Scalar(UInt8(below(32)))
        case 4: return ["\"", "\\", "/", "\u{7F}", "\u{2028}", "\u{2029}", "\u{FEFF}", "\u{85}", "\u{A0}", "\u{301}"][below(10)]
        case 5: return Unicode.Scalar(UInt8(128 + below(128)))
        case 6: return Unicode.Scalar(UInt32(0xE000 + below(0x2000)))!
        case 7: return Unicode.Scalar(UInt32(0x10000 + below(0x100000)))!
        default:
            let v: UInt32 = UInt32(below(0xD800))
            return Unicode.Scalar(v)!
        }
    }

    mutating func text() -> String {
        var s: String = ""
        for _ in 0..<below(below(4) == 0 ? 40 : 8) { s.unicodeScalars.append(scalar()) }
        return s
    }

    /// An ASCII key in the exact domain: identifier pieces, digit runs (leading zeros, up to 25 digits), punctuation,
    /// white space and controls; sometimes long (up to 64).
    mutating func asciiKey() -> String {
        var s: String = ""
        let pieces: Int = below(8) == 0 ? 12 + below(30) : below(5)
        for _ in 0..<pieces {
            switch below(10) {
            case 0, 1, 2: s += pick("aAbBeEiIqQzZtTxX")
            case 3, 4:
                if below(3) == 0 { s += String(repeating: "0", count: below(4)) }
                for _ in 0..<(below(4) == 0 ? 1 + below(25) : 1 + below(3)) { s += pick("0123456789") }
            case 5, 6: s += pick(" _-.,:;!?'\"()[]{}@*/\\&#%`^+<=>|~$")
            case 7: s += String(Unicode.Scalar(UInt8([0, 1, 8, 9, 10, 11, 12, 13, 14, 27, 31, 127][below(12)])))
            default: s += String(Unicode.Scalar(UInt8(below(128))))
            }
        }
        while s.utf16.count > 64 { s.removeLast() }
        return s
    }

    /// A near copy of `key`: one case flip, leading zero, control, deletion or replacement.
    mutating func variant(_ key: String) -> String {
        var u: [Unicode.Scalar] = Array(key.unicodeScalars)
        let i: Int = u.isEmpty ? 0 : below(u.count)
        switch below(6) {
        case 0:
            if !u.isEmpty, (65...90).contains(u[i].value) || (97...122).contains(u[i].value) {
                u[i] = Unicode.Scalar(u[i].value ^ 32)!
            }
        case 1: u.insert("0", at: i)
        case 2: u.insert(Unicode.Scalar(UInt8([1, 9, 31, 127][below(4)])), at: i)
        case 3: if !u.isEmpty { u.remove(at: i) }
        case 4: if !u.isEmpty { u[i] = Array(pick("0123456789aAzZ_-. ").unicodeScalars)[0] }
        default: u.append(Array(pick("0123456789aA_").unicodeScalars)[0])
        }
        var s: String = ""
        s.unicodeScalars.append(contentsOf: u)
        while s.utf16.count > 64 { s.removeLast() }
        return s
    }

    /// A key: mostly in the exact domain; sometimes non-ASCII or longer than 64.
    mutating func key(near others: [String]) -> String {
        switch below(20) {
        case 0: return text()
        case 1: return String(repeating: pick("aA0_"), count: 60 + below(10)) + asciiKey()
        case 2, 3, 4, 5, 6: return others.isEmpty ? asciiKey() : variant(others[below(others.count)])
        default: return asciiKey()
        }
    }

    /// A value; containers get rarer with depth. Every 500th value is a chain of 60 to 66 levels.
    mutating func value(level: Int = 0) -> MGJSON {
        if level == 0 && below(500) == 0 {
            var v: MGJSON = .number(number())
            for _ in 0..<(60 + below(7)) { v = below(2) == 0 ? .array([v]) : .object([asciiKey(): v]) }
            return v
        }
        let roll: Int = below(10)
        if level < 6 && roll < (level == 0 ? 8 : 3) {
            if below(2) == 0 {
                return .array((0..<below(6)).map { _ in value(level: level + 1) })
            }
            var o: [String: MGJSON] = [:]
            var keys: [String] = []
            for _ in 0..<below(9) {
                let k: String = key(near: keys)
                keys.append(k)
                o[k] = value(level: level + 1)
            }
            return .object(o)
        }
        switch below(8) {
        case 0: return .null
        case 1: return .bool(below(2) == 0)
        case 2, 3, 4: return .number(number())
        default: return .string(text())
        }
    }
}
// END SWEEP GENERATOR
