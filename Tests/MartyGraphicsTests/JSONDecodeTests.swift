// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@testable import MartyGraphics

/// Portability step 2, seam 1: `MGJSONDecode` against the shared fixtures, the scene entry point, and (Apple only) the
/// `JSONSerialization` path it replaces. See docs/PORTABILITY-STEP2-JSON.md.
final class JSONDecodeTests: XCTestCase {
    private struct Fixtures: Decodable {
        struct Case: Decodable {
            let name: String
            let utf8: String?
            let hex: String?
            let fragments: Bool
            let value: String?
            /// The old path's result where it differs from the decoder's (a recorded difference).
            let foundation: String?
        }
        struct Scene: Decodable {
            struct Difference: Decodable {
                let swiftReason: String?
                let why: String
            }
            let name: String
            let utf8: String
            let reason: String?
            let expectedDifference: Difference?
        }
        let format: String
        let cases: [Case]
        let scenes: [Scene]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    private static func fixtures() throws -> Fixtures {
        let url = root.appendingPathComponent("docs/fixtures/semantics/json-decode/cases.json")
        return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
    }

    private static func bytes(_ c: Fixtures.Case) -> [UInt8] {
        if let text = c.utf8 { return Array(text.utf8) }
        let hex = Array(c.hex ?? "")
        return stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0..<($0 + 2)]), radix: 16)! }
    }

    /// The fixture form of a value (`tools/json_decode.py` `dump`); nil for a refusal.
    static func dump(_ value: MGJSON?) -> String? {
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

    private static func scalars(_ s: String) -> String {
        s.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ".")
    }

    /// What the entry points pass to a decoder: `MGJSON.dataRefusal` gives nil at the largest depth, 64.
    private static func inDomain(_ bytes: [UInt8]) -> Bool {
        MGJSON.dataRefusal(Data(bytes), json: "json", depth: "depth") == nil
    }

    private static func reason(_ r: Result<MGScene, MGError>) -> String? {
        if case .failure(let e) = r { return e.reason }
        return nil
    }

    func testSharedFixtures() throws {
        let doc = try Self.fixtures()
        XCTAssertEqual(doc.format, "mg-json-decode/1")
        XCTAssertGreaterThanOrEqual(doc.cases.count, 250)
        for c in doc.cases {
            let input = Self.bytes(c)
            XCTAssertEqual(Self.dump(MGJSONDecode.value(input, fragments: c.fragments)), c.value, c.name)
            XCTAssertEqual(Self.dump(MGJSON.decode(Data(input), fragments: c.fragments)), c.value, c.name)
        }
    }

    func testSceneFixtures() throws {
        for scene in try Self.fixtures().scenes {
            let expected = scene.expectedDifference.map { $0.swiftReason } ?? scene.reason
            XCTAssertEqual(Self.reason(MGParser.scene(data: Data(scene.utf8.utf8))), expected, scene.name)
        }
    }

    func testLimitsAgreeWithThePackage() {
        XCTAssertEqual(MGJSONDecode.maxDepth, MGLimits.depth)
        XCTAssertEqual(MGJSONNumber.exactLimit, MGSolidLimitDetail.exactLimit)
    }

    /// The decoder refuses on its own what the entry points refuse before it: invalid UTF-8, a NUL byte, and nesting past
    /// 64 (also far past it, without recursing that deep).
    func testFailsClosedWithoutTheEntryChecks() {
        let refused: [[UInt8]] = [
            [0x5B, 0x22, 0xC3, 0x22, 0x5D], [0x5B, 0xC3, 0xA9, 0x5D], [0x5B, 0x31, 0x00, 0x5D], [0x7B, 0x00, 0x7D],
            Array(String(repeating: "[", count: 65).utf8) + Array(String(repeating: "]", count: 65).utf8),
            Array(String(repeating: "[", count: 100_000).utf8),
            Array("[\"\\ud800\"]".utf8), Array("[1e+0001]".utf8), Array("[NaN]".utf8), Array("[-1e400]".utf8),
        ]
        for input in refused {
            XCTAssertNil(MGJSONDecode.value(input, fragments: true), "\(input.prefix(12))")
        }
        XCTAssertNotNil(MGJSONDecode.value(Array((String(repeating: "[", count: 64) + String(repeating: "]", count: 64)).utf8)))
    }

    func testUInt128Edges() {
        let max = MGUInt128.max
        XCTAssertNil(max.timesTen(plus: 0))
        let tenth = MGUInt128(hi: 0x1999_9999_9999_9999, lo: 0x9999_9999_9999_9999)   // (2^128 - 1) / 10
        XCTAssertEqual(tenth.timesTen(plus: 5), max)
        XCTAssertNil(tenth.timesTen(plus: 6))
        let (q, r) = max.dividedByTen()
        XCTAssertEqual(q, tenth)
        XCTAssertEqual(r, 5)
        XCTAssertEqual(MGUInt128(0).words16, [])
        XCTAssertEqual(max.words16.count, 8)
    }

    #if canImport(Darwin)
    /// `JSONSerialization` and `MGJSON(any:)`: the path the decoder replaces.
    private static func foundation(_ bytes: [UInt8], fragments: Bool) -> MGJSON? {
        let options: JSONSerialization.ReadingOptions = fragments ? [.fragmentsAllowed] : []
        guard let object = try? JSONSerialization.jsonObject(with: Data(bytes), options: options) else { return nil }
        return MGJSON(any: object)
    }

    /// `MGParser.scene(data:)` as it was before this step.
    private static func foundationScene(_ data: Data) -> Result<MGScene, MGError> {
        guard data.count <= MGLimits.sceneBytes * 2 else { return .failure(.init("json")) }
        if let r = MGJSON.dataRefusal(data, json: "json", depth: "scene.depth") { return .failure(.init(r)) }
        if let refusal = MGParser.duplicateKeyRefusal(data) { return .failure(refusal) }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return .failure(.init("json")) }
        return MGParser.scene(object: object)
    }

    func testFixturesMatchFoundation() throws {
        var compared = 0
        for c in try Self.fixtures().cases where Self.inDomain(Self.bytes(c)) {
            let old = Self.dump(Self.foundation(Self.bytes(c), fragments: c.fragments))
            XCTAssertEqual(old, c.foundation ?? c.value, c.name)
            compared += 1
        }
        XCTAssertGreaterThanOrEqual(compared, 240)
    }

    /// `MG_JSON_SWEEP` seeded inputs (default 20,000), each with and without fragments: the decoder and the
    /// Foundation path must give the same value tree (numbers by bit pattern, strings by scalars) or both refuse, for
    /// every input that the entry points pass to a decoder. Then every input that decodes to an object goes through
    /// `MGParser.scene(data:)` and the old scene path, which must give the same reason.
    func testSeededSweepMatchesFoundation() {
        let count = Int(ProcessInfo.processInfo.environment["MG_JSON_SWEEP"] ?? "") ?? 20_000
        var sweep = JSONSweep(seed: 0x4D47_4A53_4F4E_4445)
        var tally = Tally()
        for _ in 0..<count {
            let input = sweep.input()
            // Foundation's objects are autoreleased: drain them per input, or a long sweep holds them all.
            autoreleasepool { Self.compare(input, &tally) }
        }
        print("JSON decode sweep: \(count) inputs, \(tally.compared) decodes compared, \(tally.mismatches) mismatches; "
              + "\(tally.outside) inputs outside the entry points' domain; \(tally.scenes) scene parses, "
              + "\(tally.sceneMismatches) mismatches")
        XCTAssertEqual(tally.mismatches, 0)
        XCTAssertEqual(tally.sceneMismatches, 0)
    }

    private struct Tally {
        var compared = 0, mismatches = 0, outside = 0, scenes = 0, sceneMismatches = 0
    }

    private static func compare(_ input: [UInt8], _ tally: inout Tally) {
        guard inDomain(input) else { tally.outside += 1; return }
        for fragments in [false, true] {
            let new = dump(MGJSONDecode.value(input, fragments: fragments))
            let old = dump(foundation(input, fragments: fragments))
            tally.compared += 1
            guard new != old else { continue }
            tally.mismatches += 1
            if tally.mismatches <= 20 {
                let text = String(decoding: input.prefix(300), as: UTF8.self).debugDescription
                XCTFail("fragments=\(fragments) input=\(text) old=\(old ?? "nil") new=\(new ?? "nil")")
            }
        }
        guard case .object? = MGJSONDecode.value(input) else { return }
        tally.scenes += 1
        let data = Data(input)
        let new = reason(MGParser.scene(data: data)), old = reason(foundationScene(data))
        guard new != old else { return }
        tally.sceneMismatches += 1
        if tally.sceneMismatches <= 20 { XCTFail("scene: old=\(old ?? "accepted") new=\(new ?? "accepted")") }
    }

    /// Every scene in the shared scene fixtures gives the same reason through `scene(data:)` as through the old path.
    func testSceneCorpusMatchesFoundation() throws {
        let semantics = Self.root.appendingPathComponent("docs/fixtures")
        var inputs: [Data] = []
        let files = FileManager.default.enumerator(at: semantics, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            let name = url.lastPathComponent
            if name.hasSuffix(".scene.json") || name.hasSuffix(".scene.json.utf8") { inputs.append(try Data(contentsOf: url)) }
        }
        let text = Self.root.appendingPathComponent("docs/fixtures/semantics/text/cases.json")
        if let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: text)) as? [String: Any],
           let scenes = doc["scenes"] as? [[String: Any]] {
            inputs += scenes.compactMap { ($0["utf8"] as? String).map { Data($0.utf8) } }
        }
        inputs += try Self.fixtures().scenes.map { Data($0.utf8.utf8) }
        XCTAssertGreaterThan(inputs.count, 100)
        for data in inputs {
            XCTAssertEqual(Self.reason(MGParser.scene(data: data)), Self.reason(Self.foundationScene(data)),
                           String(decoding: data.prefix(120), as: UTF8.self))
        }
    }

    /// The recorded difference: two keys that are canonically equivalent but not the same scalars. The old path kept
    /// one of them by the order of Foundation's dictionary; the decoder keeps the first, in document order.
    func testCanonicallyEquivalentKeysKeepTheFirst() {
        let pairs = [("\u{E9}", "e\u{301}"), ("e\u{301}", "\u{E9}"), ("\u{C5}", "\u{212B}"), ("A\u{30A}", "\u{C5}")]
        for (first, second) in pairs {
            let input = Array("{\"\(first)\":1,\"\(second)\":2}".utf8)
            guard case .object(let o)? = MGJSONDecode.value(input) else { return XCTFail("decode") }
            XCTAssertEqual(o.count, 1)
            XCTAssertEqual(o.keys.first.map { Array($0.unicodeScalars) }, Array(first.unicodeScalars))
            XCTAssertEqual(o.values.first, .number(1))
            guard case .object(let old)? = Self.foundation(input, fragments: false) else { return XCTFail("old") }
            XCTAssertEqual(old.count, 1)
            XCTAssertTrue([MGJSON.number(1), .number(2)].contains(old.values.first!))
        }
    }
    #endif
}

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
