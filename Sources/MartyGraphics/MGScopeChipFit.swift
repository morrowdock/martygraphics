// SPDX-License-Identifier: Apache-2.0
import Foundation

/// How a design v2 scope chip ("Simplified · binary search tree") fits the width it may take: the board chip in its
/// safe area and the ML chip in its header. Foundation only and pure: the caller measures the words in its own fonts
/// through `measure`, so the rule is checked on any platform (`ScopeChipFitTests`, and the Linux harness).
///
/// The rule, in order, each step only when the one before does not fit `band`:
/// 1. The plate geometry: 16 u side padding, the icon, the kind, " · " and the whole detail.
/// 2. 8 u side padding.
/// 3. The detail (the DM Mono `ink2` part) shortened from its end with a trailing "…", down to "…" alone, then left
///    out. The kind word is never shortened.
/// 4. The icon left out. The icon adds no meaning: the kind word beside it carries it (`MGGlyph`).
/// 5. When even the kind alone does not fit, the chip takes the whole band and the kind is clipped inside it
///    (`clipsKind`). The chip never grows past `band` and never disappears.
@_spi(Experimental) public struct MGScopeChipFit: Equatable, Sendable {
    /// The side padding, each side.
    public var padding: Double
    public var showsIcon: Bool
    /// The detail as drawn: whole, shortened with "…", or nil when it is left out.
    public var detail: String?
    /// The width of the drawn words (kind, and " · " with the detail when there is one), from `measure`.
    public var wordsWidth: Double
    /// The chip's width, whole pixels, never more than the band.
    public var width: Double
    /// True only in step 5: the kind alone is wider than the chip can be, so it is clipped.
    public var clipsKind: Bool

    /// The plate's side padding and the fallback padding, in u.
    public static let padding: Double = 16
    public static let tightPadding: Double = 8

    /// `measure(detail)` gives the width of the kind followed by " · " and `detail`, or of the kind alone for nil.
    public static func fit(detail: String?, band: Double, unit u: Double, iconSize: Double, iconGap: Double,
                           measure: (String?) -> Double) -> MGScopeChipFit {
        let room: Double = max(0, band)
        let wide: Double = padding * u
        let tight: Double = tightPadding * u
        let icon: Double = iconSize + iconGap
        func chip(_ words: Double, _ pad: Double, _ withIcon: Bool) -> Double {
            let content: Double = (withIcon ? icon : 0) + words
            return (content + 2 * pad).rounded(.up)
        }
        func result(_ text: String?, _ words: Double, _ pad: Double, _ withIcon: Bool) -> MGScopeChipFit {
            MGScopeChipFit(padding: pad, showsIcon: withIcon, detail: text, wordsWidth: words,
                           width: chip(words, pad, withIcon), clipsKind: false)
        }
        // Steps 1 and 2: the whole words.
        let whole: Double = measure(detail)
        if chip(whole, wide, true) <= room { return result(detail, whole, wide, true) }
        if chip(whole, tight, true) <= room { return result(detail, whole, tight, true) }
        // Step 3: the detail shortened from its end, then left out.
        if let detail, !detail.isEmpty {
            var kept: Substring = Substring(detail)
            while !kept.isEmpty {
                kept = kept.dropLast()
                let text: String = kept.trimmingCharacters(in: .whitespaces) + "…"
                let words: Double = measure(text)
                if chip(words, tight, true) <= room { return result(text, words, tight, true) }
            }
        }
        let kind: Double = measure(nil)
        if chip(kind, tight, true) <= room { return result(nil, kind, tight, true) }
        // Step 4: the kind alone, no icon.
        if chip(kind, tight, false) <= room { return result(nil, kind, tight, false) }
        // Step 5: the whole band, the kind clipped inside it.
        return MGScopeChipFit(padding: tight, showsIcon: false, detail: nil, wordsWidth: kind,
                              width: room.rounded(.down), clipsKind: true)
    }
}
