// SPDX-License-Identifier: Apache-2.0
// Checks `MGNumberFormat` without the MartyGraphics package or any Apple framework, so it also runs on Linux:
//
//     swiftc -O Sources/MartyGraphics/MGNumberFormat.swift tools/number-format/check/main.swift -o number-format-check
//     ./number-format-check . [count]
//
// The first argument is the repository root; `count` (default 1,000,000) is the size of the seeded sweep. Every shared
// fixture (docs/fixtures/semantics/number-format/cases.json) must match. The sweep then compares the printf path with
// the host C library's `vsnprintf` and with `String(format:)` without a locale, and the locale path with
// `String(format:locale:)` and `en_US_POSIX`. On Apple platforms that is Apple Foundation and libc; on Linux it is
// swift-corelibs-foundation (the same CoreFoundation and ICU code) and glibc. It exits 1 on any difference. The XCTest
// `NumberFormatTests` does the same inside the package; this file exists because the package does not build on Linux.
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

var failures = 0
func check(_ ok: Bool, _ message: @autoclosure () -> String) {
    if !ok {
        failures += 1
        if failures <= 50 { print("FAIL", message()) }
    }
}

let posix = Locale(identifier: "en_US_POSIX")

/// The host C library's text for one printf conversion of one double.
func printf(_ spec: String, _ value: Double) -> String {
    var buffer = [CChar](repeating: 0, count: 512)
    let n: Int32 = withVaList([value]) { vsnprintf(&buffer, buffer.count, spec, $0) }
    precondition(n >= 0 && Int(n) < buffer.count, "printf buffer")
    return String(cString: buffer)
}

/// The formatter's text for `%.<p>f`, `%.<p>e` or `%.<p>g`; with `locale`, the `en_US_POSIX` path (`%g` only).
func ours(_ spec: String, _ value: Double, locale: Bool = false) -> String {
    let p: Int = Int(spec.dropFirst(2).dropLast())!
    if locale { return MGNumberFormat.posixGeneral(value, significant: p) }
    switch spec.last! {
    case "f": return MGNumberFormat.fixed(value, decimals: p)
    case "e": return MGNumberFormat.scientific(value, decimals: p)
    default: return MGNumberFormat.general(value, significant: p)
    }
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let count: Int = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 1_000_000
let data = try Data(contentsOf: root.appendingPathComponent("docs/fixtures/semantics/number-format/cases.json"))
let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
let specs = doc["specs"] as? [String] ?? []
let posixSpecs = doc["posixSpecs"] as? [String] ?? []
let cases = doc["cases"] as? [[String: Any]] ?? []
check(doc["format"] as? String == "mg-number-format/1", "fixture format")
check(specs == ["%.0f", "%.1f", "%.2f", "%.3e", "%.4g", "%.6g"] && posixSpecs == ["%.4g", "%.6g"], "fixture specs")
check(cases.count >= 75, "fixture count")
var fixtureChecks = 0
for item in cases {
    let hex = item["bits"] as? String ?? ""
    let text = item["text"] as? [String: String] ?? [:]
    guard hex.count == 16, let pattern = UInt64(hex, radix: 16) else { check(false, "bits \(hex)"); continue }
    let v = Double(bitPattern: pattern)
    for spec in specs {
        fixtureChecks += 1
        check(ours(spec, v) == text[spec], "fixture \(hex) \(spec): \(ours(spec, v)) != \(text[spec] ?? "?")")
    }
    for spec in posixSpecs {
        fixtureChecks += 1
        let got: String = ours(spec, v, locale: true)
        check(got == text["POSIX " + spec], "fixture \(hex) POSIX \(spec): \(got) != \(text["POSIX " + spec] ?? "?")")
    }
    fixtureChecks += 2
    check(MGNumberFormat.label(v) == text["label"], "fixture \(hex) label: \(MGNumberFormat.label(v))")
    check(MGNumberFormat.tick(v) == text["tick"], "fixture \(hex) tick: \(MGNumberFormat.tick(v))")
}

/// SplitMix64: a fixed, portable sequence, so every host sweeps the same doubles.
struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z: UInt64 = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Sweep value `i`: a random finite bit pattern (all exponents), a decimal k/10^d (decimal ties), an exact binary tie
/// k/2^j, or a random significand with a binary exponent in -80...80 (label and tick sizes), in turn.
func sweepValue(_ i: Int, _ rng: inout SplitMix64) -> Double {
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
        v = Double(sign: .plus, exponent: Int((r >> 1) % 161) - 80, significand: 1 + Double(rng.next() >> 12) / 0x1p52)
    }
    return negative ? -v : v
}

var rng = SplitMix64(state: 0x4D47_4E55_4D46_4D54)
var sweepChecks = 0
for i in 0..<count {
    let v: Double = sweepValue(i, &rng)
    let p: UInt64 = rng.next()
    for spec in specs + ["%.\(p % 18)f", "%.\((p >> 8) % 18)e", "%.\((p >> 16) % 18)g"] {
        sweepChecks += 1
        let a: String = ours(spec, v), b: String = printf(spec, v), c: String = String(format: spec, v)
        check(a == b && a == c, "sweep \(i) \(String(v.bitPattern, radix: 16)) \(spec): \(a) | printf \(b) | Foundation \(c)")
    }
    for spec in posixSpecs + ["%.\((p >> 24) % 18)g"] {
        sweepChecks += 1
        let a: String = ours(spec, v, locale: true), b: String = String(format: spec, locale: posix, v)
        check(a == b, "sweep \(i) \(String(v.bitPattern, radix: 16)) POSIX \(spec): \(a) | Foundation \(b)")
    }
}

print("number-format check: \(cases.count) fixtures (\(fixtureChecks) texts), \(count) sweep doubles (\(sweepChecks) texts), \(failures) failures")
exit(failures == 0 ? 0 : 1)
