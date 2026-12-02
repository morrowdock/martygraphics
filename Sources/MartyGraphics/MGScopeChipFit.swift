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

    /// The width a chip may take in `safe`: the band 1 u inside its sides. The 2 u outline is centred on the pill's
    /// edge, so 1 u of it lies outside the fill.
    public static func band(safe: MGAnnotationRect, unit u: Double) -> Double {
        max(0, (safe.maxX - u) - (safe.x + u))
    }

    /// Where a chip `width` wide (a `fit` width) and `height` tall sits in `safe`: on whole pixels inside the band 1 u
    /// inside the safe area's sides and top, at the band's left when `leading` (the 9:16 board), else at its right. The
    /// width is clamped to the band's whole pixels. Edges, not an inset rectangle: a short pane's safe area can be 0 tall
    /// (9:16 at 170 × 278), and an inset of it would be null. `MGCanvasRenderer.drawScopeChip` draws the chip here; the
    /// web port (tools/web-renderer/src/chrome.ts) checks the same numbers in tools/web-renderer/parity/chrome.json.
    public static func frame(width: Double, height: Double, safe: MGAnnotationRect, unit u: Double,
                             leading: Bool) -> MGAnnotationRect {
        let bandMinX: Double = safe.x + u
        let bandMaxX: Double = safe.maxX - u
        let left: Double = bandMinX.rounded(.up)
        let snapped: Double = bandMaxX.rounded(.down) - left
        let clamped: Double = min(width, max(0, snapped))
        let right: Double = (bandMaxX - clamped).rounded(.down)
        let x: Double = leading ? left : max(left, right)
        return MGAnnotationRect(x: x, y: (safe.y + u).rounded(.up), width: clamped, height: height)
    }
}
