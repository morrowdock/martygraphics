// SPDX-License-Identifier: Apache-2.0
// Checks the compiled `MGTextClass` tables against the committed snapshot and the shared class fixtures, without the
// MartyGraphics package or any Apple framework, so it also runs on Linux:
//
//     swiftc Sources/MartyGraphics/MGTextClass.swift Sources/MartyGraphics/MGTextClassTables.swift \
//         tools/text-classes/snapshot-check/main.swift -o text-class-check && ./text-class-check .
//
// The argument is the repository root. It exits 1 on any difference. The XCTest `TextClassTests` checks the same
// things inside the package; this file exists because the package does not build on Linux.
import Foundation

var failures = 0
func check(_ ok: Bool, _ message: @autoclosure () -> String) {
    if !ok { failures += 1; print("FAIL", message()) }
}

func object(_ path: String) throws -> [String: Any] {
    let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".").appendingPathComponent(path)
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
}

func bounds(_ token: String) -> (UInt32, UInt32)? {
    let parts = token.split(separator: "-").compactMap { UInt32($0, radix: 16) }
    guard let low = parts.first, let high = parts.last else { return nil }
    return (low, high)
}

let snapshot = try object("docs/fixtures/semantics/text/apple-character-sets.json")
let sets = snapshot["sets"] as? [String: [String: Any]] ?? [:]
check(snapshot["version"] as? String == MGTextClass.version, "version")
check(Set(sets.keys) == Set(MGTextClass.all.map(\.name)), "class names")
for (name, table) in MGTextClass.all {
    let tokens = sets[name]?["ranges"] as? [String] ?? []
    let spans = tokens.compactMap(bounds)
    check(table.fallback == nil && spans.count == tokens.count && !spans.isEmpty, "\(name): table parses")
    check(table.lows == spans.map(\.0) && table.highs == spans.map(\.1), "\(name): ranges equal the snapshot")
}

let cases = try object("docs/fixtures/semantics/text/cases.json")
let classes = cases["classes"] as? [[String: Any]] ?? []
check(!classes.isEmpty, "class fixtures")
for member in classes {
    let name = member["scalar"] as? String ?? ""
    let held = member["in"] as? [String] ?? []
    guard let v = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) else { check(false, name); continue }
    for (set, table) in MGTextClass.all { check(table.contains(u) == held.contains(set), "\(name) in \(set)") }
}

for text in ["", "0041-", "0041 0042", "0041-110000", "+041", "D800-DFFF", "D7FF-E000"] {
    check(MGTextClass.Table(text, ifMalformed: true).contains("A"), "malformed \(text.debugDescription) refuses")
    check(!MGTextClass.Table(text, ifMalformed: false).contains("A"), "malformed \(text.debugDescription) allows nothing")
}
// The reviewed macOS 26.7 allowlist (apple-os-differences.json): exactly the repeated tag page, and none of it is a
// control in the table, so a regenerated table or a widened list cannot pass silently.
let differences = try object("docs/fixtures/semantics/text/apple-os-differences.json")
let systems = differences["systems"] as? [String: [String: Any]] ?? [:]
let macos26 = (systems["macOS 26.7"]?["differences"] as? [String: [String: [String]]]) ?? [:]
let expected = (0xE01...0xEFF).flatMap { (b: Int) -> [String] in
    let h = String(b, radix: 16, uppercase: true)
    return [h + "01", h + "20-" + h + "7F"]
}
check(Array(macos26.keys) == ["controlCharacters"], "macOS 26.7 lists controlCharacters only")
check(macos26["controlCharacters"]?["appleOnly"] == expected, "macOS 26.7 appleOnly is exactly the repeated tag page")
check(macos26["controlCharacters"]?["tableOnly"] == [], "macOS 26.7 tableOnly is empty")
var pinned = 0
for (low, high) in expected.compactMap(bounds) {
    for v in low...high {
        pinned += 1
        if let u = Unicode.Scalar(v) { check(!MGTextClass.control.contains(u), "U+\(String(v, radix: 16)) is a control") }
    }
}
check(pinned == 24735, "macOS 26.7 allowlist holds 24,735 scalars")
check(MGTextClass.trimming("\u{3000}Ab\u{200B}", MGTextClass.whitespaceOrNewline) == "Ab", "trimming")
check(MGTextClass.trimming(" \u{0301}", MGTextClass.whitespaceOrNewline).unicodeScalars.elementsEqual(["\u{0301}"]), "trimming keeps a mark")

print("text-class snapshot check: \(MGTextClass.all.count) tables, \(classes.count) class fixtures, \(pinned) allowlisted scalars, \(failures) failures")
exit(failures == 0 ? 0 : 1)
