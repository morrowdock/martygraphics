// SPDX-License-Identifier: Apache-2.0
// Checks `MGJSONEncode` without the MartyGraphics package, so it also runs on Linux:
//
//     swiftc -O Sources/MartyGraphics/MGJSONEncode.swift Sources/MartyGraphics/MGNumberFormat.swift \
//         tools/json-encode/check/main.swift -o json-encode-check
//     ./json-encode-check . [count]
//
// The first argument is the repository root; `count` (default 1,000,000) is the number of seeded values. Every shared
// fixture (docs/fixtures/semantics/json-encode/cases.json) must match, and `count(value)` must equal the size of
// `bytes(value)`. On Apple platforms each fixture and each sweep value is also written by `JSONSerialization` from a copy
// of `MGJSON.any`, as `MGJSON.canonicalData` did before step 2: with Foundation's key comparator the bytes must be equal for every
// value; with `MGJSONKeyOrder` they must be equal when every key is in the exact domain, and the size always. The sweep
// also compares `MGJSONKeyOrder.compare` with Foundation's comparator on `2 × count` ASCII key pairs. Elsewhere the
// sweep checks that the key order is antisymmetric and transitive. It exits 1 on any failure. The XCTest
// `JSONEncodeTests` does the same inside the package with the real `MGJSON.canonicalData`.
import Foundation

/// The package's `MGJSON` cases, for this check only.
indirect enum MGJSON: Equatable {
    case null, bool(Bool), number(Double), string(String), array([MGJSON]), object([String: MGJSON])
}

var failures = 0
func check(_ ok: Bool, _ message: @autoclosure () -> String) {
    if !ok {
        failures += 1
        if failures <= 50 { print("FAIL", message()) }
    }
}

func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

func hexBytes(_ h: String) -> [UInt8] {
    var out: [UInt8] = []
    var i = h.startIndex
    while i < h.endIndex {
        let j = h.index(i, offsetBy: 2)
        out.append(UInt8(h[i..<j], radix: 16)!)
        i = j
    }
    return out
}

/// A fixture text or key: a string, or `{"scalars": "feff.61"}`.
func fixtureText(_ item: Any?) -> String {
    if let s = item as? String { return s }
    let parts = ((item as? [String: Any])?["scalars"] as? String ?? "").split(separator: ".")
    var out = ""
    for p in parts { out.unicodeScalars.append(Unicode.Scalar(UInt32(p, radix: 16)!)!) }
    return out
}

/// A fixture value node (see tools/json_encode.py).
func node(_ item: Any?) -> MGJSON {
    let a = item as? [Any] ?? []
    switch a.first as? String ?? "" {
    case "t": return .bool(true)
    case "f": return .bool(false)
    case "d": return .number(Double(bitPattern: UInt64(a[1] as? String ?? "", radix: 16)!))
    case "s": return .string(fixtureText(a[1]))
    case "a": return .array((a[1] as? [Any] ?? []).map(node))
    case "o":
        var o: [String: MGJSON] = [:]
        for m in a[1] as? [[Any]] ?? [] { o[fixtureText(m[0])] = node(m[1]) }
        return .object(o)
    case "nest":
        var v = node(a[3])
        for _ in 0..<(a[2] as? Int ?? 0) { v = (a[1] as? String) == "a" ? .array([v]) : .object(["k": v]) }
        return v
    default: return .null
    }
}

/// What `MGJSON.canonicalData` encodes: finite numbers and nesting at most 64 (`MGJSON.measure`), without recursion.
func encodable(_ value: MGJSON) -> Bool {
    var stack: [(MGJSON, Int)] = [(value, 0)]
    while let (v, level) = stack.popLast() {
        switch v {
        case .number(let d): if !d.isFinite { return false }
        case .array(let a): if level >= 64 { return false }; for x in a { stack.append((x, level + 1)) }
        case .object(let o): if level >= 64 { return false }; for x in o.values { stack.append((x, level + 1)) }
        default: break
        }
    }
    return true
}

/// True when the keys of every object in the value are in `MGJSONKeyOrder`'s exact domain (`isExact(_:)`).
func exactKeys(_ value: MGJSON) -> Bool {
    switch value {
    case .array(let a): return a.allSatisfy(exactKeys)
    case .object(let o): return MGJSONKeyOrder.isExact(Array(o.keys)) && o.values.allSatisfy(exactKeys)
    default: return true
    }
}

/// Objects with two or more members in the value.
func objectCount(_ value: MGJSON) -> Int {
    switch value {
    case .array(let a): return a.reduce(0) { $0 + objectCount($1) }
    case .object(let o): return (o.count > 1 ? 1 : 0) + o.values.reduce(0) { $0 + objectCount($1) }
    default: return 0
    }
}

/// True when some object's keys are where Foundation's comparator can stop being transitive: a run of 20 or more digits,
/// or two keys that first differ in the zero padding of a number. Its order there depends on its sort and input order.
func unstable(_ value: MGJSON) -> Bool {
    switch value {
    case .array(let a): return a.contains(where: unstable)
    case .object(let o):
        let keys = Array(o.keys)
        return keys.contains { $0.unicodeScalars.split { !(48...57).contains($0.value) }.contains { $0.count >= 20 } }
            || MGJSONKeyOrder.hasPaddingPair(keys) || o.values.contains(where: unstable)
    default: return false
    }
}

#if canImport(Darwin)
let collation = Locale(identifier: "")
/// The comparator `JSONSerialization` sorts keys with (`.sortedKeys`).
func foundationLess(_ a: String, _ b: String) -> Bool {
    a.compare(b, options: [.numeric, .caseInsensitive, .forcedOrdering], range: a.startIndex..<a.endIndex,
              locale: collation) == .orderedAscending
}
func foundationOrder(_ keys: [String]) -> [String] { keys.sorted(by: foundationLess) }

/// A copy of `MGJSON.any` (Sources/MartyGraphics/MGModel.swift).
func any(_ v: MGJSON) -> Any {
    switch v {
    case .null: return NSNull()
    case .bool(let b): return b
    case .number(let d): return d
    case .string(let s): return s
    case .array(let a): return a.map(any)
    case .object(let o): return o.mapValues(any)
    }
}

/// The old `canonicalData` bytes: `JSONSerialization` on `any`, after the same checks.
func foundation(_ v: MGJSON) -> [UInt8]? {
    guard encodable(v) else { return nil }
    return autoreleasepool {
        (try? JSONSerialization.data(withJSONObject: any(v), options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]))
            .map { [UInt8]($0) }
    }
}
#endif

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

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let count: Int = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 1_000_000

// Fixtures.
let data = try Data(contentsOf: root.appendingPathComponent("docs/fixtures/semantics/json-encode/cases.json"))
let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
let cases = doc["cases"] as? [[String: Any]] ?? []
check(doc["format"] as? String == "mg-json-encode/1", "fixture format")
check(cases.count >= 100, "fixture count \(cases.count)")
var fixtureForeign = 0
for item in cases {
    let name = item["name"] as? String ?? "?"
    let value = node(item["value"])
    let want: [UInt8]? = (item["hex"] as? String).map(hexBytes) ?? (item["text"] as? String).map { Array($0.utf8) }
    let got = MGJSONEncode.bytes(value)
    check(got == want, "fixture \(name): \(got.map(hex) ?? "nil") != \(want.map(hex) ?? "nil")")
    check(MGJSONEncode.count(value) == got?.count, "fixture \(name): count")
    check((item["count"] as? Int) == want?.count, "fixture \(name): count field")
    #if canImport(Darwin)
    let old = foundation(value)
    if item["foundationUnstable"] as? Bool == true {
        // Foundation's comparator is not transitive on these keys: only the size is defined.
        check(old?.count == want?.count, "fixture \(name): JSONSerialization size")
        fixtureForeign += 1
        continue
    }
    let expected: [UInt8]? = (item["foundation"] as? String).map { Array($0.utf8) } ?? want
    check(old == expected, "fixture \(name): JSONSerialization \(old.map(hex) ?? "nil") != \(expected.map(hex) ?? "nil")")
    check(MGJSONEncode.bytes(value, keyOrder: foundationOrder) == old, "fixture \(name): Foundation key order")
    if item["foundation"] != nil { fixtureForeign += 1 }
    #endif
}
print("fixtures \(cases.count), with a Foundation order difference \(fixtureForeign)")

// Sweep.
var sweep = EncodeSweep(state: 0x4D47_454E_434F_4445)
var values = 0, refused = 0, exact = 0, outside = 0, orderDiffers = 0, untestable = 0, pairs = 0, exactPairs = 0
var exactObjects = 0
let start = Date()
for n in 0..<count {
    let value = sweep.value()
    values += 1
    let got = MGJSONEncode.bytes(value)
    let size = MGJSONEncode.count(value)
    check(size == got?.count, "sweep \(n): count \(String(describing: size)) != \(String(describing: got?.count))")
    check((got != nil) == encodable(value), "sweep \(n): refusal")
    guard let got else { refused += 1; continue }
    check(MGJSONEncode.bytes(value) == got, "sweep \(n): not deterministic")
    let inDomain = exactKeys(value)
    if inDomain { exact += 1; exactObjects += objectCount(value) } else { outside += 1 }
    #if canImport(Darwin)
    guard let old = foundation(value) else { check(false, "sweep \(n): JSONSerialization refused"); continue }
    check(old.count == got.count, "sweep \(n): size \(old.count) != \(got.count)")
    if inDomain { check(got == old, "sweep \(n): \(hex(got)) != \(hex(old))") } else if got != old { orderDiffers += 1 }
    // Everything but the order: equal with Foundation's comparator, unless that comparator is not transitive.
    if MGJSONEncode.bytes(value, keyOrder: foundationOrder) != old {
        if unstable(value) { untestable += 1 } else { check(false, "sweep \(n): bytes with Foundation's order: \(hex(old))") }
    }
    #endif
    // Key triples: antisymmetric and transitive for any keys (anywhere); against Foundation's comparator in the domain.
    for _ in 0..<2 {
        let a = sweep.asciiKey()
        let b = sweep.below(2) == 0 ? sweep.variant(a) : sweep.asciiKey()
        let c = sweep.variant(b)
        let sa = a.unicodeScalars.map(\.value), sb = b.unicodeScalars.map(\.value), sc = c.unicodeScalars.map(\.value)
        let ab = MGJSONKeyOrder.compare(sa, sb), bc = MGJSONKeyOrder.compare(sb, sc), ac = MGJSONKeyOrder.compare(sa, sc)
        pairs += 1
        check(ab == -MGJSONKeyOrder.compare(sb, sa), "pair \(n): antisymmetry \(a.debugDescription) \(b.debugDescription)")
        check(!(ab < 0 && bc < 0) || ac < 0, "pair \(n): transitivity \(a.debugDescription) \(b.debugDescription) \(c.debugDescription)")
        check(!(ab > 0 && bc > 0) || ac > 0, "pair \(n): transitivity \(a.debugDescription) \(b.debugDescription) \(c.debugDescription)")
        check((ab == 0) == (a == b), "pair \(n): ties \(a.debugDescription) \(b.debugDescription)")
        guard a != b, MGJSONKeyOrder.isExact([a, b]) else { continue }
        exactPairs += 1
        #if canImport(Darwin)
        check((ab < 0) == foundationLess(a, b), "pair \(n): \(a.debugDescription) vs \(b.debugDescription) ours \(ab)")
        #endif
    }
}
let seconds = Date().timeIntervalSince(start)
print("sweep \(values) values: \(refused) refused, \(exact) with every key exact, \(outside) with a key outside; "
      + "\(exactObjects) objects with 2+ members in the exact values; order differs from Foundation in \(orderDiffers) "
      + "(sizes equal); \(untestable) where Foundation's comparator may not be transitive, not compared with its order; "
      + "\(pairs) key triples (\(exactPairs) pairs in the domain); \(String(format: "%.1f", seconds)) s")
print(failures == 0 ? "PASS" : "FAIL \(failures)")
exit(failures == 0 ? 0 : 1)
