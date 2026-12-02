// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@testable import MartyGraphics

/// Portability step 2 (docs/PORTABILITY-STEP2-TEXT.md): the fixed text-class tables that replace `CharacterSet` in
/// the parser. Only `testTablesEqualAppleCharacterSet` and `testTrimmingMatchesFoundation` need Apple Foundation; the
/// rest use the committed snapshot and fixtures in docs/fixtures/semantics/text.
final class TextClassTests: XCTestCase {
    private struct Snapshot: Decodable {
        struct Entry: Decodable {
            let scalars: Int
            let ranges: [String]
        }

        let format: String
        let version: String
        let sets: [String: Entry]
    }

    private struct Cases: Decodable {
        struct Member: Decodable {
            let scalar: String
            let `in`: [String]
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
        let classes: [Member]
        let scenes: [Scene]
    }

    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("docs/fixtures/semantics/text")

    private func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: Self.folder.appendingPathComponent(name)))
    }

    /// The snapshot's ranges, parsed here without `MGTextClass.Table`.
    private static func spans(_ tokens: [String]) -> [ClosedRange<UInt32>] {
        tokens.compactMap { token in
            let parts = token.split(separator: "-").compactMap { UInt32($0, radix: 16) }
            guard let low = parts.first, let high = parts.last, low <= high else { return nil }
            return low...high
        }
    }

    /// Scalars in `span`: its values without the surrogates U+D800...U+DFFF.
    private static func scalarCount(_ span: ClosedRange<UInt32>) -> Int {
        let low = Int(span.lowerBound), high = Int(span.upperBound)
        return high - low + 1 - max(0, min(high, 0xDFFF) - max(low, 0xD800) + 1)
    }

    private static func scalar(_ name: String) -> Unicode.Scalar? {
        guard name.hasPrefix("U+"), let v = UInt32(name.dropFirst(2), radix: 16) else { return nil }
        return Unicode.Scalar(v)
    }

    func testTablesMatchTheCommittedSnapshot() throws {
        let snapshot = try load("apple-character-sets.json", as: Snapshot.self)
        XCTAssertEqual(snapshot.format, "mg-text-classes/1")
        XCTAssertEqual(snapshot.version, MGTextClass.version)
        XCTAssertEqual(Set(snapshot.sets.keys), Set(MGTextClass.all.map(\.name)))
        for (name, table) in MGTextClass.all {
            let entry = try XCTUnwrap(snapshot.sets[name], name)
            let spans = Self.spans(entry.ranges)
            XCTAssertNil(table.fallback, "\(name) did not parse")
            XCTAssertEqual(spans.count, entry.ranges.count, name)
            XCTAssertEqual(table.lows, spans.map(\.lowerBound), name)
            XCTAssertEqual(table.highs, spans.map(\.upperBound), name)
            XCTAssertEqual(spans.reduce(0) { $0 + Self.scalarCount($1) }, entry.scalars, name)
        }
    }

    func testSharedClassFixtures() throws {
        let cases = try load("cases.json", as: Cases.self)
        XCTAssertEqual(cases.format, "mg-text-cases/1")
        XCTAssertFalse(cases.classes.isEmpty)
        for member in cases.classes {
            let u = try XCTUnwrap(Self.scalar(member.scalar), member.scalar)
            for (name, table) in MGTextClass.all {
                XCTAssertEqual(table.contains(u), member.in.contains(name), "\(member.scalar) in \(name)")
            }
        }
    }

    func testSharedSceneFixtures() throws {
        let cases = try load("cases.json", as: Cases.self)
        XCTAssertFalse(cases.scenes.isEmpty)
        for scene in cases.scenes {
            let actual = MGRegression.reason(data: Data(scene.utf8.utf8))
            if let difference = scene.expectedDifference {
                XCTAssertNotEqual(scene.reason, difference.swiftReason, scene.name)
                XCTAssertEqual(actual, difference.swiftReason, "\(scene.name): \(difference.why)")
            } else {
                XCTAssertEqual(actual, scene.reason, scene.name)
            }
        }
    }

    func testMalformedTablesFailClosed() {
        let bad = ["", " \n", "0041-", "-0041", "0041-0030", "0041 0042", "0041-005A 0050", "41", "0041-110000",
                   "+041", "0041,0042", "0041--005A", "00G1", "0041-005A-0060", "D800-DFFF", "D800", "DFFF",
                   "D7FF-E000", "0041 DC00-E000"]
        for text in bad {
            let refusing = MGTextClass.Table(text, ifMalformed: true), allowing = MGTextClass.Table(text, ifMalformed: false)
            XCTAssertEqual(refusing.fallback, true, text)
            XCTAssertEqual(allowing.fallback, false, text)
            for u: Unicode.Scalar in ["A", "\u{0}", "\u{10FFFF}"] {
                XCTAssertTrue(refusing.contains(u), text)
                XCTAssertFalse(allowing.contains(u), text)
            }
        }
        let table = MGTextClass.Table("0041-005A 0061\n10000-10FFFF", ifMalformed: true)
        XCTAssertNil(table.fallback)
        let members: [(Unicode.Scalar, Bool)] = [("@", false), ("A", true), ("Z", true), ("[", false), ("a", true),
                                                 ("b", false), ("\u{FFFF}", false), ("\u{10000}", true), ("\u{10FFFF}", true)]
        for (u, member) in members { XCTAssertEqual(table.contains(u), member, "U+\(String(u.value, radix: 16))") }
    }

    func testTrimming() {
        let ws = MGTextClass.whitespaceOrNewline
        let cases: [(String, MGTextClass.Table, String)] = [
            ("", ws, ""), ("  \n\t", ws, ""), ("a", ws, "a"), ("\u{3000}Ab\u{2003}", ws, "Ab"), ("\u{200B}", ws, ""),
            (" \u{0301}", ws, "\u{0301}"), ("e\u{0301} ", ws, "e\u{0301}"), ("\n  x = 1 \n", MGTextClass.newline, "  x = 1 "),
            ("\u{2028}a\u{2029}", MGTextClass.newline, "a"), ("\u{00A0}a b\u{00A0}", ws, "a b"),
        ]
        for (input, table, want) in cases {
            XCTAssertEqual(Array(MGTextClass.trimming(input, table).unicodeScalars), Array(want.unicodeScalars), input.debugDescription)
        }
    }

    private struct OSDifferences: Decodable {
        struct Entry: Decodable {
            let tableOnly: [String]
            let appleOnly: [String]
        }

        struct System: Decodable {
            let observed: String
            let differences: [String: Entry]
        }

        let format: String
        let systems: [String: System]
    }

    /// The snapshot's system, "macOS 27.2", from `MGTextClass.version` ("apple-macos-27.2.1-26B131").
    private static var snapshotSystem: String {
        let parts = MGTextClass.version.split(separator: "-")
        let numbers = parts.count > 2 ? parts[2].split(separator: ".") : []
        return numbers.count > 1 ? "macOS \(numbers[0]).\(numbers[1])" : MGTextClass.version
    }

    /// `values` (sorted) as `XXXX` / `XXXX-YYYY` tokens, the snapshot's range format.
    private static func ranges(_ values: [UInt32]) -> [String] {
        func hex(_ v: UInt32) -> String {
            let s = String(v, radix: 16, uppercase: true)
            return String(repeating: "0", count: max(0, 4 - s.count)) + s
        }
        var out: [String] = []
        var i = 0
        while i < values.count {
            var j = i
            while j + 1 < values.count, values[j + 1] == values[j] + 1 { j += 1 }
            out.append(i == j ? hex(values[i]) : hex(values[i]) + "-" + hex(values[j]))
            i = j + 1
        }
        return out
    }

    /// The `values` that no range in `allowed` holds.
    private static func outside(_ values: [UInt32], _ allowed: [String]) -> [UInt32] {
        let allowedSpans: [ClosedRange<UInt32>] = Self.spans(allowed)
        return values.filter { v in !allowedSpans.contains { $0.contains(v) } }
    }

    private static func printRanges(_ system: String, _ name: String, _ side: String, _ values: [UInt32]) {
        let tokens = ranges(values)
        let lines = stride(from: 0, to: tokens.count, by: 24).map { Array(tokens[$0..<min($0 + 24, tokens.count)]) }
        for (k, line) in lines.enumerated() {
            print("text-class difference: \(system) \(name) \(side) \(k + 1)/\(lines.count): \(line.joined(separator: " "))")
        }
    }

    func testDifferenceRangesAndAllowlist() throws {
        XCTAssertEqual(Self.ranges([0x41, 0x42, 0x43, 0x45, 0xE0101, 0xE0120, 0xE0121]), ["0041-0043", "0045", "E0101", "E0120-E0121"])
        XCTAssertEqual(Self.outside([0x41, 0x45, 0xE0101], ["0041-0044", "E0101"]), [0x45])
        XCTAssertEqual(Self.snapshotSystem, "macOS 27.2")
        let file = try load("apple-os-differences.json", as: OSDifferences.self)
        XCTAssertEqual(file.format, "mg-text-class-os-differences/1")
        XCTAssertNil(file.systems[Self.snapshotSystem], "the snapshot system needs no allowlist")
        let names = Set(MGTextClass.all.map(\.name))
        for (system, entry) in file.systems {
            XCTAssertFalse(entry.observed.isEmpty, system)
            for (name, diff) in entry.differences {
                XCTAssertTrue(names.contains(name), "\(system): \(name)")
                for tokens in [diff.tableOnly, diff.appleOnly] {
                    XCTAssertEqual(Self.spans(tokens).count, tokens.count, "\(system) \(name)")
                    XCTAssertTrue(Self.spans(tokens).allSatisfy { $0.upperBound < 0xD800 || $0.lowerBound > 0xDFFF })
                }
            }
        }
    }

    #if canImport(Darwin)
    private static let appleSets: [String: CharacterSet] = [
        "controlCharacters": .controlCharacters, "whitespacesAndNewlines": .whitespacesAndNewlines,
        "newlines": .newlines, "letters": .letters, "alphanumerics": .alphanumerics,
    ]

    /// The running Apple system, as the allowlist names it: "macOS 26.7".
    private static var system: (name: String, full: String) {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let platform = "macOS"
        #else
        let platform = "iOS"
        #endif
        return ("\(platform) \(v.majorVersion).\(v.minorVersion)", "\(platform) \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
    }

    /// Walks U+0000...U+10FFFF (no surrogates) and compares each table with the `CharacterSet` it mirrors here. On the
    /// snapshot's system (same platform, major and minor version as `MGTextClass.version`) they must be equal. On another
    /// system every difference must be in that system's entry in apple-os-differences.json. The parser uses the tables
    /// on every system, so a difference is where the old `CharacterSet` behaviour differed; it must be reviewed and
    /// recorded. The full difference is printed as ranges, in the allowlist's format.
    func testTablesEqualAppleCharacterSet() throws {
        let system = Self.system
        let exact = system.name == Self.snapshotSystem
        let allowed = try load("apple-os-differences.json", as: OSDifferences.self).systems[system.name]
        for (name, table) in MGTextClass.all {
            let set = try XCTUnwrap(Self.appleSets[name], name)
            var checked = 0, tableOnly: [UInt32] = [], appleOnly: [UInt32] = []
            for v in UInt32(0)...0x10FFFF {
                guard let u = Unicode.Scalar(v) else { continue }
                checked += 1
                switch (table.contains(u), set.contains(u)) {
                case (true, false): tableOnly.append(v)
                case (false, true): appleOnly.append(v)
                default: break
                }
            }
            XCTAssertEqual(checked, 0x110000 - 0x800, name)
            print("text-class equality: \(name) scalars=\(checked) tableOnly=\(tableOnly.count) appleOnly=\(appleOnly.count) "
                  + "system=\(system.full) version=\(MGTextClass.version)")
            Self.printRanges(system.full, name, "tableOnly", tableOnly)
            Self.printRanges(system.full, name, "appleOnly", appleOnly)
            if exact {
                XCTAssertTrue(tableOnly.isEmpty && appleOnly.isEmpty, "\(name) differs on the snapshot system \(system.full)")
                continue
            }
            let entry = allowed?.differences[name]
            let outside = Self.outside(tableOnly, entry?.tableOnly ?? []) + Self.outside(appleOnly, entry?.appleOnly ?? [])
            XCTAssertTrue(outside.isEmpty, "\(name) on \(system.full): \(outside.count) differences are not in "
                          + "apple-os-differences.json (first: \(Self.ranges(Array(outside.prefix(64))).joined(separator: " ")))")
        }
    }

    func testTrimmingMatchesFoundation() throws {
        let cases = try load("cases.json", as: Cases.self)
        var inputs = ["", " ", "\u{200B}a\u{200B}", " \u{0301}", "\u{3000}Ab\u{2003}", "\n\u{2028}x\u{0085}", "\u{FEFF} a"]
        inputs += try cases.classes.map { member -> String in
            let u = try XCTUnwrap(Self.scalar(member.scalar))
            return "\(u)a\(u)\(u)b\(u)"
        }
        for input in inputs {
            XCTAssertEqual(Array(MGTextClass.trimming(input, MGTextClass.whitespaceOrNewline).unicodeScalars),
                           Array(input.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars), input.debugDescription)
            XCTAssertEqual(Array(MGTextClass.trimming(input, MGTextClass.newline).unicodeScalars),
                           Array(input.trimmingCharacters(in: .newlines).unicodeScalars), input.debugDescription)
        }
    }
    #endif
}
