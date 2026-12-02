// SPDX-License-Identifier: Apache-2.0

/// Fixed Unicode scalar classes for scene text and names (portability step 2, docs/PORTABILITY-STEP2-TEXT.md).
///
/// The parser used Foundation `CharacterSet`, whose membership comes from the host's Unicode data. These tables are a
/// snapshot of Apple `CharacterSet` membership (`version`, generated into MGTextClassTables.swift), so a scene is
/// accepted or refused the same way on every host. `TextClassTests` compares them with `CharacterSet` for every scalar
/// on the Apple platform that runs it. The file uses the standard library only.
enum MGTextClass {
    /// Sorted, disjoint, non-adjacent scalar ranges, parsed from text such as `0000-001F 007F-009F 00AD`.
    struct Table: Sendable {
        let lows: [UInt32]
        let highs: [UInt32]
        /// Set only when the text is malformed or empty: then every scalar (`true`) or no scalar (`false`) is a
        /// member. A refusal class fails closed with `true`, an allow class with `false`.
        let fallback: Bool?

        init(_ text: String, ifMalformed fallback: Bool) {
            var lows: [UInt32] = [], highs: [UInt32] = []
            for token in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
                guard let r = Table.range(token), lows.isEmpty || r.low > highs[highs.count - 1] + 1 else {
                    self.lows = []; self.highs = []; self.fallback = fallback
                    return
                }
                lows.append(r.low)
                highs.append(r.high)
            }
            self.lows = lows
            self.highs = highs
            self.fallback = lows.isEmpty ? fallback : nil
        }

        /// `XXXX` or `XXXX-YYYY`: 4 to 6 hex digits each, low ≤ high ≤ U+10FFFF, and no value in U+D800…U+DFFF. A
        /// surrogate is never a scalar, so a range that touches them could leave a refusal table holding nothing.
        private static func range(_ token: Substring) -> (low: UInt32, high: UInt32)? {
            let parts = token.split(separator: "-", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count),
                  parts.allSatisfy({ (4...6).contains($0.count) && $0.allSatisfy(\.isHexDigit) }),
                  let a = UInt32(parts[0], radix: 16), let b = UInt32(parts[parts.count - 1], radix: 16),
                  a <= b, b <= 0x10FFFF, b < 0xD800 || a > 0xDFFF else { return nil }
            return (a, b)
        }

        func contains(_ u: Unicode.Scalar) -> Bool {
            if let fallback { return fallback }
            let v = u.value
            var lo = 0, hi = lows.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if lows[mid] <= v { lo = mid + 1 } else { hi = mid }
            }
            return lo > 0 && v <= highs[lo - 1]
        }
    }

    /// `CharacterSet.controlCharacters`: general categories Cc and Cf.
    static let control = Table(controlCharactersRanges, ifMalformed: true)
    /// `CharacterSet.whitespacesAndNewlines`. Apple's set also holds U+200B, which is Cf.
    static let whitespaceOrNewline = Table(whitespacesAndNewlinesRanges, ifMalformed: true)
    /// `CharacterSet.newlines`: U+000A–U+000D, U+0085, U+2028 and U+2029.
    static let newline = Table(newlinesRanges, ifMalformed: true)
    /// `CharacterSet.letters`: general categories L and M, as Apple holds them.
    static let letter = Table(lettersRanges, ifMalformed: false)
    /// `CharacterSet.alphanumerics`: general categories L, M and N, as Apple holds them.
    static let alphanumeric = Table(alphanumericsRanges, ifMalformed: false)

    /// Each table with the `CharacterSet` class it mirrors, for the snapshot and platform tests.
    static let all: [(name: String, table: Table)] = [
        ("controlCharacters", control), ("whitespacesAndNewlines", whitespaceOrNewline), ("newlines", newline),
        ("letters", letter), ("alphanumerics", alphanumeric),
    ]

    /// `s` without its leading and trailing scalars in `table`, as `trimmingCharacters(in:)` does.
    static func trimming(_ s: String, _ table: Table) -> String {
        let scalars = s.unicodeScalars
        guard let first = scalars.firstIndex(where: { !table.contains($0) }),
              let last = scalars.lastIndex(where: { !table.contains($0) }) else { return "" }
        return String(String.UnicodeScalarView(scalars[first...last]))
    }
}
