// SPDX-License-Identifier: Apache-2.0
// Prints, as JSON, which Unicode scalars the Foundation `CharacterSet` classes that `MGTextClass` mirrors hold on the
// running Apple platform. `python3 tools/text_classes.py --import <dump.json>` turns the output into the committed
// snapshot and the Swift tables. Build and run it on the platform the tables should pin:
//
//     swiftc -O tools/text-classes/DumpAppleCharacterSets.swift -o dump && ./dump > dump.json
//
// It walks U+0000...U+10FFFF and skips the surrogates, which are not scalars. It also records, for evidence only, the
// newest Unicode age among each class's members and where membership differs from the general-category rule the
// Foundation documentation gives, using the Swift standard library's own Unicode data.
import Foundation

typealias Rule = (Unicode.Scalar) -> Bool

func category(_ u: Unicode.Scalar, _ cats: Set<Unicode.GeneralCategory>) -> Bool {
    cats.contains(u.properties.generalCategory)
}

let letterCats: Set<Unicode.GeneralCategory> = [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter,
                                                .otherLetter, .nonspacingMark, .spacingMark, .enclosingMark]
let numberCats: Set<Unicode.GeneralCategory> = [.decimalNumber, .letterNumber, .otherNumber]
let newlineValues: Set<UInt32> = [0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029]

/// Name, Foundation class, documented rule (from the `CharacterSet` documentation, evaluated with stdlib data).
let classes: [(String, CharacterSet, Rule)] = [
    ("controlCharacters", .controlCharacters, { category($0, [.control, .format]) }),
    ("whitespacesAndNewlines", .whitespacesAndNewlines, {
        category($0, [.spaceSeparator, .lineSeparator, .paragraphSeparator]) || $0.value == 0x09 || newlineValues.contains($0.value)
    }),
    ("newlines", .newlines, { newlineValues.contains($0.value) }),
    ("letters", .letters, { category($0, letterCats) }),
    ("alphanumerics", .alphanumerics, { category($0, letterCats.union(numberCats)) }),
]

func hex(_ v: UInt32) -> String {
    let digits = String(v, radix: 16, uppercase: true)
    return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
}

func age(_ u: Unicode.Scalar) -> String? {
    guard let a = u.properties.age else { return nil }
    return "\(a.major).\(a.minor)"
}

func newer(_ a: String, _ b: String) -> Bool {
    let x = a.split(separator: ".").compactMap { Int($0) }, y = b.split(separator: ".").compactMap { Int($0) }
    return x.lexicographicallyPrecedes(y) == false && x != y
}

var report: [String: Any] = [:]
var stdlibNewest = "0.0"
for v in UInt32(0)...0x10FFFF {
    if let u = Unicode.Scalar(v), let a = age(u), newer(a, stdlibNewest) { stdlibNewest = a }
}

for (name, set, rule) in classes {
    var ranges: [String] = []
    var start: UInt32?, last: UInt32 = 0
    var count = 0
    var newest = "0.0", unassigned = 0
    var disagree: [String] = [], disagreeCount = 0
    func close() {
        if let s = start { ranges.append(s == last ? hex(s) : hex(s) + "-" + hex(last)) }
    }
    for v in UInt32(0)...0x10FFFF {
        guard let u = Unicode.Scalar(v) else { continue }
        let member = set.contains(u)
        if member != rule(u) {
            disagreeCount += 1
            if disagree.count < 64 { disagree.append(hex(v) + (member ? "+" : "-")) }
        }
        guard member else { continue }
        count += 1
        if let a = age(u) { if newer(a, newest) { newest = a } } else { unassigned += 1 }
        if start != nil, v == last + 1 { last = v } else { close(); start = v; last = v }
    }
    close()
    report[name] = [
        "ranges": ranges, "scalars": count,
        "probe": ["newestAge": newest, "membersWithoutAge": unassigned,
                  "differsFromDocumentedRule": disagreeCount, "differencesSample": disagree],
    ] as [String: Any]
}

let info = ProcessInfo.processInfo
let source: [String: Any] = [
    "operatingSystem": info.operatingSystemVersionString,
    "stdlibNewestAge": stdlibNewest,
    "tool": "tools/text-classes/DumpAppleCharacterSets.swift",
]
let out: [String: Any] = ["format": "mg-text-classes-dump/1", "source": source, "sets": report]
let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .prettyPrinted])
FileHandle.standardOutput.write(data)
FileHandle.standardOutput.write(Data("\n".utf8))
