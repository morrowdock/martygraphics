// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@testable import MartyGraphics

/// Portability step 2 (docs/PORTABILITY-STEP2-NUMBERS.md): `MGNumberFormat` replaces `String(format:)` in
/// `MGPhysics.format` and `MGVideoDrawing.tick`. The `…MatchesFoundation` tests need Apple Foundation; the rest use the
/// shared fixtures in docs/fixtures/semantics/number-format.
final class NumberFormatTests: XCTestCase {
    private struct Cases: Decodable {
        struct Case: Decodable {
            let bits: String
            let value: String
            let text: [String: String]
        }

        let format: String
        let specs: [String]
        let posixSpecs: [String]
        let cases: [Case]
    }

    private static let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("docs/fixtures/semantics")

    private func cases() throws -> Cases {
        let url: URL = Self.docs.appendingPathComponent("number-format/cases.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    private static func double(_ bits: String) -> Double? {
        guard bits.count == 16, let pattern = UInt64(bits, radix: 16) else { return nil }
        return Double(bitPattern: pattern)
    }

    /// `%.<p>f`, `%.<p>e` or `%.<p>g` through the formatter; `locale` selects the `en_US_POSIX` path (`%g` only).
    private static func ours(_ spec: String, _ value: Double, locale: Bool = false) -> String {
        let p: Int = Int(spec.dropFirst(2).dropLast()) ?? -1
        if locale { return MGNumberFormat.posixGeneral(value, significant: p) }
        switch spec.last {
        case "f": return MGNumberFormat.fixed(value, decimals: p)
        case "e": return MGNumberFormat.scientific(value, decimals: p)
        default: return MGNumberFormat.general(value, significant: p)
        }
    }

    func testSharedFixtures() throws {
        let doc: Cases = try cases()
        XCTAssertEqual(doc.format, "mg-number-format/1")
        XCTAssertEqual(doc.specs, ["%.0f", "%.1f", "%.2f", "%.3e", "%.4g", "%.6g"])
        XCTAssertEqual(doc.posixSpecs, ["%.4g", "%.6g"])
        XCTAssertGreaterThanOrEqual(doc.cases.count, 75)
        for c in doc.cases {
            let v: Double = try XCTUnwrap(Self.double(c.bits), c.bits)
            for spec in doc.specs { XCTAssertEqual(Self.ours(spec, v), c.text[spec], "\(c.value) \(spec)") }
            for spec in doc.posixSpecs {
                XCTAssertEqual(Self.ours(spec, v, locale: true), c.text["POSIX " + spec], "\(c.value) POSIX \(spec)")
            }
            XCTAssertEqual(MGPhysics.format(v, unit: ""), c.text["label"], "\(c.value) label")
            XCTAssertEqual(MGVideoDrawing.tick(v), c.text["tick"], "\(c.value) tick")
        }
    }

    /// The step-1 corpus case (docs/fixtures/semantics/numeric/format.*), units included.
    func testStepOneFormatFixture() throws {
        struct Input: Decodable { struct Case: Decodable { let value: Double; let unit: String }; let cases: [Case] }
        struct Expected: Decodable { struct Check: Decodable { let expect: [String] }; let expect: [Check] }
        let folder: URL = Self.docs.appendingPathComponent("numeric")
        let input: Input = try JSONDecoder().decode(Input.self, from: Data(contentsOf: folder.appendingPathComponent("format.cases.json")))
        let expected: Expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: folder.appendingPathComponent("format.expected.json")))
        let got: [String] = input.cases.map { MGPhysics.format($0.value, unit: $0.unit) }
        XCTAssertEqual(got, expected.expect.first?.expect)
    }

    func testPrecisionBoundsAndNonFinite() {
        XCTAssertEqual(MGNumberFormat.fixed(2.5, decimals: -3), "2")
        XCTAssertEqual(MGNumberFormat.fixed(1, decimals: 1_000).utf8.count, 2 + MGNumberFormat.maxPrecision)
        XCTAssertEqual(MGNumberFormat.general(0.25, significant: 0), MGNumberFormat.general(0.25, significant: 1))
        XCTAssertEqual(MGNumberFormat.fixed(-.infinity, decimals: 2), "-inf")
        XCTAssertEqual(MGNumberFormat.general(-.nan, significant: 4), "nan")
        XCTAssertEqual(MGNumberFormat.posixGeneral(-.nan, significant: 4), "-NaN")
        XCTAssertEqual(MGNumberFormat.posixGeneral(.infinity, significant: 4), "INF")
        XCTAssertEqual(MGPhysics.format(.nan, unit: "N"), "—")
    }

    #if canImport(Darwin)
    /// `MGPhysics.format` before step 2.
    private static func legacyFormat(_ v: Double, unit: String) -> String {
        guard v.isFinite else { return "—" }
        let a: Double = abs(v)
        let digits: Int = a >= 100 ? 0 : a >= 10 ? 1 : 2
        var s: String = String(format: "%.\(digits)f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        if s == "-0" { s = "0" }
        return unit.isEmpty ? s : unit == "°" ? s + unit : s + " " + unit
    }

    /// `MGVideoDrawing.tick` before step 2.
    private static func legacyTick(_ value: Double) -> String {
        let normalized: Double = value == 0 ? 0.0 : value
        return String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), normalized)
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    func testFixturesMatchFoundation() throws {
        let doc: Cases = try cases()
        for c in doc.cases {
            let v: Double = try XCTUnwrap(Self.double(c.bits), c.bits)
            for spec in doc.specs { XCTAssertEqual(String(format: spec, v), c.text[spec], "\(c.value) \(spec)") }
            for spec in doc.posixSpecs {
                XCTAssertEqual(String(format: spec, locale: Self.posix, v), c.text["POSIX " + spec], "\(c.value) POSIX \(spec)")
            }
            XCTAssertEqual(Self.legacyFormat(v, unit: ""), c.text["label"], "\(c.value) label")
            XCTAssertEqual(Self.legacyTick(v), c.text["tick"], "\(c.value) tick")
        }
    }

    /// SplitMix64, the generator of tools/number-format/check, so both sweeps see the same doubles.
    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z: UInt64 = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A random finite bit pattern, a decimal k/10^d, an exact binary tie k/2^j, or a binary exponent in -80...80.
    private static func sweepValue(_ i: Int, _ rng: inout SplitMix64) -> Double {
        let r: UInt64 = rng.next()
        let negative: Bool = r & 1 == 1
        var v: Double
        switch i % 4 {
        case 0:
            repeat { v = Double(bitPattern: rng.next()) } while !v.isFinite
            return v
        case 1:
            let powers: [Double] = [1, 10, 100, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8]
            v = Double(rng.next() % 10_000_000) / powers[Int((r >> 1) % 9)]
        case 2:
            v = Double((rng.next() % (1 << 20)) | 1) / Double(1 << (1 + (r >> 1) % 12))
        default:
            let significand: Double = 1 + Double(rng.next() >> 12) / 0x1p52
            v = Double(sign: .plus, exponent: Int((r >> 1) % 161) - 80, significand: significand)
        }
        return negative ? -v : v
    }

    /// The old Foundation path against the formatter on `MG_NUMBER_SWEEP` seeded doubles (default 20,000; the mini run
    /// uses 1,000,000). Per double: both wrappers, six printf conversions plus a random `%f`, `%e` and `%g` precision,
    /// and two `en_US_POSIX` `%g` precisions plus a random one.
    func testSeededSweepMatchesFoundation() {
        let count: Int = ProcessInfo.processInfo.environment["MG_NUMBER_SWEEP"].flatMap { Int($0) } ?? 20_000
        let specs: [String] = ["%.0f", "%.1f", "%.2f", "%.3e", "%.4g", "%.6g"]
        var rng = SplitMix64(state: 0x4D47_4E55_4D46_4D54)
        var texts: Int = 0, mismatches: Int = 0
        func compare(_ a: String, _ b: String, _ what: @autoclosure () -> String) {
            texts += 1
            guard a != b else { return }
            mismatches += 1
            if mismatches <= 20 { XCTFail("\(what()): \(a) != Foundation \(b)") }
        }
        for i in 0..<count {
            let v: Double = Self.sweepValue(i, &rng)
            let p: UInt64 = rng.next()
            let hex: String = String(v.bitPattern, radix: 16)
            compare(MGPhysics.format(v, unit: ""), Self.legacyFormat(v, unit: ""), "\(hex) label")
            compare(MGVideoDrawing.tick(v), Self.legacyTick(v), "\(hex) tick")
            for spec in specs + ["%.\(p % 18)f", "%.\((p >> 8) % 18)e", "%.\((p >> 16) % 18)g"] {
                compare(Self.ours(spec, v), String(format: spec, v), "\(hex) \(spec)")
            }
            for spec in ["%.4g", "%.6g", "%.\((p >> 24) % 18)g"] {
                compare(Self.ours(spec, v, locale: true), String(format: spec, locale: Self.posix, v), "\(hex) POSIX \(spec)")
            }
        }
        print("NumberFormatTests sweep: \(count) doubles, \(texts) texts, \(mismatches) mismatches")
        XCTAssertEqual(mismatches, 0)
    }
    #endif
}
