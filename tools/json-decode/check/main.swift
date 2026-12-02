// SPDX-License-Identifier: Apache-2.0
// Checks `MGJSONDecode` without the MartyGraphics package, so it also runs on Linux:
//
//     swiftc -O Sources/MartyGraphics/MGJSONDecode.swift Sources/MartyGraphics/MGJSONDecimal.swift \
//         tools/json-decode/check/main.swift -o json-decode-check
//     ./json-decode-check . [count]
//
// The first argument is the repository root; `count` (default 1,000,000) is the number of seeded inputs, each decoded
// with and without fragments. Every shared fixture (docs/fixtures/semantics/json-decode/cases.json) must match. On Apple
// platforms every fixture and every sweep input is also decoded by `JSONSerialization` followed by a copy of
// `MGJSON(any:)`, and any difference on an input that the entry points pass to a decoder (UTF-8, no NUL byte, nesting at
// most 64) fails. Elsewhere the sweep checks that the decoder is total and deterministic. It exits 1 on any failure. The
// XCTest `JSONDecodeTests` does the same inside the package with the real `MGJSON(any:)`.
import Foundation

/// The package's `MGJSON` cases, for this check only: the decoder builds them.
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

/// The fixture form of a value: `N`, `T`, `F`, `D<bits>`, `S<code points>`, `A[...]`, `O{key:value,...}`.
func dump(_ value: MGJSON?) -> String? {
    guard let value else { return nil }
    switch value {
    case .null: return "N"
    case .bool(let b): return b ? "T" : "F"
    case .number(let d): return "D" + String(d.bitPattern, radix: 16)
    case .string(let s): return "S" + scalars(s)
    case .array(let a): return "A[" + a.map { dump($0)! }.joined(separator: ",") + "]"
    case .object(let o):
        let keys = o.keys.sorted { $0.unicodeScalars.map(\.value).lexicographicallyPrecedes($1.unicodeScalars.map(\.value)) }
        return "O{" + keys.map { "S" + scalars($0) + ":" + dump(o[$0])! }.joined(separator: ",") + "}"
    }
}

func scalars(_ s: String) -> String { s.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ".") }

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

/// What the entry points pass to a decoder: UTF-8 with no NUL byte (`MGJSON.utf8Nesting`) and nesting at most 64.
func inDomain(_ bytes: [UInt8]) -> Bool {
    guard !bytes.contains(0), Array(String(decoding: bytes, as: UTF8.self).utf8) == bytes else { return false }
    var depth = 0, deepest = 0, inString = false, escape = false
    for b in bytes {
        if inString {
            if escape { escape = false } else if b == 0x5C { escape = true } else if b == 0x22 { inString = false }
            continue
        }
        switch b {
        case 0x22: inString = true
        case 0x7B, 0x5B: depth += 1; deepest = max(deepest, depth)
        case 0x7D, 0x5D: depth -= 1
        default: break
        }
    }
    return deepest <= 64
}

#if canImport(Darwin)
/// `JSONSerialization` followed by a copy of `MGJSON(any:)` and `MGJSON.number(of:)` (Sources/MartyGraphics/MGModel.swift).
func foundation(_ bytes: [UInt8], fragments: Bool) -> MGJSON? {
    let options: JSONSerialization.ReadingOptions = fragments ? [.fragmentsAllowed] : []
    guard let object = try? JSONSerialization.jsonObject(with: Data(bytes), options: options) else { return nil }
    return convert(object, level: 0)
}

func convert(_ value: Any?, level: Int) -> MGJSON? {
    switch value {
    case nil, is NSNull: return .null
    case let n as NSNumber:
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
        let d = number(of: n)
        return d.isFinite ? .number(d) : nil
    case let s as String: return .string(s)
    case let a as [Any]:
        guard level < 64 else { return nil }
        var out: [MGJSON] = []
        for v in a {
            guard let j = convert(v, level: level + 1) else { return nil }
            out.append(j)
        }
        return .array(out)
    case let o as [String: Any]:
        guard level < 64 else { return nil }
        var out: [String: MGJSON] = [:]
        for (k, v) in o {
            guard let j = convert(v, level: level + 1) else { return nil }
            out[k] = j
        }
        return .object(out)
    default: return nil
    }
}

func number(of n: NSNumber) -> Double {
    let d = n.doubleValue
    guard d.isFinite, abs(d) >= 9_007_199_254_740_992.0 else { return d }
    if CFNumberIsFloatType(n) { return abs(d) == 9_007_199_254_740_992.0 ? (d > 0 ? d.nextUp : d.nextDown) : d }
    if n.compare(NSNumber(value: Int64.max)) == .orderedDescending {
        let u = n.uint64Value
        if d < 18_446_744_073_709_551_616.0, UInt64(d) < u { return d.nextUp }
        return d
    }
    let v = n.int64Value
    if d >= 9_223_372_036_854_775_808.0 || d < -9_223_372_036_854_775_808.0 { return d }
    let back = Int64(d)
    if back.magnitude < v.magnitude { return v > 0 ? d.nextUp : d.nextDown }
    return d
}
#endif

// BEGIN SWEEP GENERATOR (tools/tests/test_json_decode.py checks that this block is the same in both files)
/// Seeded JSON inputs for the decode sweep (SplitMix64). The same seed gives the same bytes on every host.
struct JSONSweep {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
    mutating func pick<T>(_ list: [T]) -> T { list[below(list.count)] }

    mutating func digits(_ count: Int, leadingNonZero: Bool) -> String {
        var s = ""
        for k in 0..<count {
            let d: Int = leadingNonZero && k == 0 ? 1 + below(9) : below(10)
            s += String(d)
        }
        return s
    }

    static let integerAnchors: [String] = [
        "9007199254740992", "9223372036854775807", "9223372036854775808", "18446744073709551615",
        "18446744073709551616", "340282366920938463463374607431768211455", "99999999999999999",
        "999999999999999999", "100000000000000000", "4503599627370496",
    ]

    /// An integer near an anchor, a JSON-valid or invalid number token, or the text of a random double.
    mutating func number() -> String {
        let sign = chance(30) ? "-" : ""
        switch below(9) {
        case 0:
            let anchor: String = pick(Self.integerAnchors)
            let last: Int = Int(String(anchor.last!))!
            let digit: Int = min(9, max(0, last + below(7) - 3))
            return sign + String(anchor.dropLast()) + String(digit)
        case 1:
            return sign + (chance(20) ? "0" : digits(1 + below(45), leadingNonZero: true))
        case 2, 3:
            let intCount: Int = 1 + below(chance(50) ? 20 : 45)
            let int: String = chance(40) ? "0" : digits(intCount, leadingNonZero: true)
            let zeros = String(repeating: "0", count: chance(20) ? below(140) : below(4))
            let fracCount: Int = 1 + below(chance(50) ? 20 : 45)
            var s: String = sign + int + "." + zeros
            s += digits(fracCount, leadingNonZero: false)
            return s + exponent()
        case 4:
            let int: String = digits(1 + below(19), leadingNonZero: true)
            return sign + int + exponent(force: true)
        case 5:
            let d = Double(bitPattern: next())
            guard d.isFinite else { return "1e400" }
            let upper = chance(50)
            return String(d.description.map { c -> Character in upper && c == "e" ? "E" : c })
        case 6:
            let scale: Double = pow2(below(120) - 60)
            let d: Double = Double(below(1 << 20)) * scale
            return sign + d.description
        case 7:
            return pick(["01", "-01", "00", "1.", ".5", "+1", "-", "1e", "1e+", "0x10", "1.e5", "-.5", "Infinity", "NaN",
                         "1_000", "--1", "1ee2", "1e2.5", "0.", "-0", "-0.0", "0e0", "-0.000000000000000000"])
        default:
            let k: Int = 16 + below(4)
            let int: String = chance(50) ? "0" : digits(1, leadingNonZero: true)
            let frac: String = digits(int == "0" ? k : k - 1, leadingNonZero: false)
            return sign + int + "." + frac
        }
    }

    mutating func pow2(_ e: Int) -> Double {
        var d = 1.0
        for _ in 0..<abs(e) { d = e < 0 ? d / 2 : d * 2 }
        return d
    }

    /// Nothing, or `e`/`E`, an optional sign and one to six digits (four characters is the largest that is read).
    mutating func exponent(force: Bool = false) -> String {
        guard force || chance(50) else { return "" }
        let sign = pick(["", "", "+", "-", "-"])
        let count = 1 + below(chance(80) ? 3 : 6)
        var body = ""
        for k in 0..<count {
            let d: Int = k == 0 && chance(70) ? 1 + below(9) : below(10)
            body += String(d)
        }
        return pick(["e", "E"]) + sign + body
    }

    static let keys: [String] = ["a", "b", "k", "v", "title", "items", "", "é", "中", "😀", "\u{FEFF}a", "a\u{FEFF}", "\\u0061", "\\ufeffb"]
    static let pieces: [String] = [
        "a", "Z", " ", "0", "é", "中", "😀", "\u{2028}", "\u{FEFF}", "\u{7F}", "\\\"", "\\\\", "\\/", "\\b", "\\f", "\\n",
        "\\r", "\\t", "\\u0041", "\\u00e9", "\\uFEFF", "\\ufeff", "\\u0000", "\\ud83d\\ude00", "\\uDBFF\\uDFFF",
    ]
    static let badPieces: [String] = ["\\ud800", "\\udc00", "\\ud800\\u0041", "\\a", "\\x41", "\\u12", "\t", "\n", "\u{1}"]

    /// A string's text between its quotes; rarely one that the parser refuses.
    mutating func stringBody() -> String {
        var s = chance(15) ? pick(["\u{FEFF}", "\\ufeff", "\u{FEFF}\u{FEFF}"]) : ""
        for _ in 0..<below(6) { s += chance(3) ? pick(Self.badPieces) : pick(Self.pieces) }
        return s
    }

    mutating func space() -> String {
        guard chance(30) else { return "" }
        return chance(97) ? pick([" ", "\n", "\t", "\r\n", "  "]) : pick(["\u{0C}", "\u{A0}", "\u{FEFF}"])
    }

    /// A value up to `depth` levels deep.
    mutating func value(_ depth: Int) -> String {
        let kind = depth <= 0 ? 2 + below(4) : below(6)
        switch kind {
        case 0: return array(depth - 1)
        case 1: return object(depth - 1)
        case 2: return "\"" + stringBody() + "\""
        case 3: return number()
        case 4: return pick(["true", "false", "null"])
        default: return chance(50) ? number() : "\"" + stringBody() + "\""
        }
    }

    mutating func separator() -> String { space() + (chance(2) ? pick([",,", ""]) : ",") + space() }

    mutating func array(_ depth: Int) -> String {
        let n = below(5)
        var parts: [String] = []
        for _ in 0..<n { parts.append(value(depth)) }
        var s = "[" + space()
        for (k, p) in parts.enumerated() {
            if k > 0 { s += separator() }
            s += p
        }
        if n > 0, chance(10) { s += "," + space() }
        return s + space() + "]"
    }

    mutating func object(_ depth: Int) -> String {
        let n = below(5)
        var keys: [String] = []
        for _ in 0..<n { keys.append(chance(25) && !keys.isEmpty ? pick(keys) : pick(Self.keys)) }
        var s = "{" + space()
        for (k, key) in keys.enumerated() {
            let v: String = chance(5) ? pick(["-1e400", "1e400", "-1e-400"]) : value(depth)
            if k > 0 { s += separator() }
            s += "\"" + key + "\""
            s += space() + ":"
            s += space() + v
        }
        if n > 0, chance(10) { s += "," + space() }
        return s + space() + "}"
    }

    /// One input: a document, a deep chain, a number on its own or in an array, or a mutated document.
    mutating func input() -> [UInt8] {
        var text: String
        switch below(10) {
        case 0, 1, 2: text = chance(50) ? object(1 + below(4)) : array(1 + below(4))
        case 3: text = "[" + number() + "]"
        case 4: text = number()
        case 5: text = value(2)
        case 6:
            let n: Int = 60 + below(8)
            let inner: String = chance(50) ? "{}" : "1"
            text = String(repeating: "[", count: n) + inner + String(repeating: "]", count: n)
        default: text = object(2)
        }
        if chance(5) { text = pick(["\u{FEFF}", "\u{FEFF}\u{FEFF}", " \u{FEFF}"]) + text }
        var bytes = Array(text.utf8)
        if chance(25) { mutate(&bytes) }
        return bytes
    }

    static let alphabet: [UInt8] = Array("{}[],:\"\\ -+.eE0123456789tfnulx".utf8) + [0xEF, 0xBB, 0xBF, 0xC3, 0x00]

    mutating func mutate(_ bytes: inout [UInt8]) {
        for _ in 0..<(1 + below(3)) {
            let at = bytes.isEmpty ? 0 : below(bytes.count + 1)
            switch below(4) {
            case 0: bytes.insert(pick(Self.alphabet), at: at)
            case 1: if at < bytes.count { bytes.remove(at: at) }
            case 2: if at < bytes.count { bytes[at] = pick(Self.alphabet) }
            default: bytes = Array(bytes.prefix(at))
            }
        }
    }
}
// END SWEEP GENERATOR

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let count: Int = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 1_000_000
let fixtureURL = root.appendingPathComponent("docs/fixtures/semantics/json-decode/cases.json")
let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any] ?? [:]
let cases = doc["cases"] as? [[String: Any]] ?? []
check(doc["format"] as? String == "mg-json-decode/1", "fixture format")
check(cases.count >= 250, "fixture count \(cases.count)")
var foundationChecks = 0
for item in cases {
    let name = item["name"] as? String ?? "?"
    let bytes: [UInt8] = (item["utf8"] as? String).map { Array($0.utf8) } ?? hexBytes(item["hex"] as? String ?? "")
    let fragments = item["fragments"] as? Bool ?? false
    let want = item["value"] as? String
    let got = dump(MGJSONDecode.value(bytes, fragments: fragments))
    check(got == want, "fixture \(name): \(got ?? "nil") != \(want ?? "nil")")
    #if canImport(Darwin)
    if inDomain(bytes) {
        let old = dump(foundation(bytes, fragments: fragments))
        let oldWant = (item["foundation"] as? String) ?? want   // a recorded difference keeps the old result
        check(old == oldWant, "fixture \(name) vs JSONSerialization: \(old ?? "nil") != \(oldWant ?? "nil")")
        foundationChecks += 1
    }
    #endif
}
print("fixtures: \(cases.count), compared with JSONSerialization: \(foundationChecks)")

var sweep = JSONSweep(seed: 0x4D47_4A53_4F4E_4445)
var accepted = 0, refused = 0, outside = 0, outsideDifferent = 0, compared = 0
let started = ContinuousClock.now
for _ in 0..<count {
    let bytes = sweep.input()
    let domain = inDomain(bytes)
    if !domain { outside += 1 }
    for fragments in [false, true] {
        let new = dump(MGJSONDecode.value(bytes, fragments: fragments))
        if new == nil { refused += 1 } else { accepted += 1 }
        check(dump(MGJSONDecode.value(bytes, fragments: fragments)) == new, "not deterministic: \(bytes)")
        #if canImport(Darwin)
        let old = autoreleasepool { dump(foundation(bytes, fragments: fragments)) }
        if domain {
            compared += 1
            let text = String(decoding: bytes.prefix(300), as: UTF8.self).debugDescription
            check(old == new, "fragments=\(fragments) input=\(text) old=\(old ?? "nil") new=\(new ?? "nil")")
        } else if old != new {
            outsideDifferent += 1
            if outsideDifferent <= 5 { print("outside the domain, different:", bytes.prefix(80), old ?? "nil", new ?? "nil") }
        }
        #endif
    }
}
let seconds = (ContinuousClock.now - started).components.seconds
print("sweep: \(count) inputs, \(accepted + refused) decodes (\(accepted) accepted, \(refused) refused), "
      + "\(outside) inputs outside the entry points' domain, \(seconds) s")
#if canImport(Darwin)
print("compared with JSONSerialization: \(compared) decodes; outside the domain and different: \(outsideDifferent)")
#endif
print(failures == 0 ? "OK" : "FAILURES: \(failures)")
exit(failures == 0 ? 0 : 1)
