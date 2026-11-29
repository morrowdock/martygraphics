// SPDX-License-Identifier: Apache-2.0
import Foundation

/// The design v2 glyph set (DESIGN-V2.md, "Semantic roles" and "The scope chip"): ✓ and ✕ beside a status word, and the
/// two scope chip icons. Glyphs are drawn as strokes, never set as font characters, so every surface draws them at one
/// weight whatever font is loaded (Bricolage Grotesque and DM Mono have no ✓ or ✕, and a fallback font draws them at
/// its own weight and size). A glyph never stands alone: the word beside it carries the meaning, and `spokenName`
/// is what a text alternative says for it. Foundation only; the web renderer's port is tools/web-renderer/src/glyphs.ts,
/// and both sides are checked against tools/web-renderer/parity/glyphs.json.
@_spi(Experimental) public enum MGGlyph: String, CaseIterable, Sendable {
    /// ✓ before a `positive` word ("Approve", "Holds").
    case check
    /// ✕ before a `negative` word ("Reject", "Fails").
    case cross
    /// The scope chip's "Solved" icon: a check in a circle.
    case solved
    /// The scope chip's icon for Simplified, Sampled, Illustrative data, Not to scale and Schematic: a half-filled circle.
    case simplified

    /// A point in the glyph's box, 0...1 on both axes, y down.
    public struct Point: Equatable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    /// What to draw in a square box: open polylines stroked with round caps and joins, an outline circle inset by half
    /// the stroke, and the right half of that circle filled.
    public struct Shape: Equatable, Sendable {
        public var polylines: [[Point]]
        public var circle: Bool
        public var halfFill: Bool
    }

    public var shape: Shape {
        switch self {
        case .check:
            return Shape(polylines: [[Point(0.10, 0.54), Point(0.38, 0.82), Point(0.90, 0.25)]], circle: false, halfFill: false)
        case .cross:
            return Shape(polylines: [[Point(0.18, 0.18), Point(0.82, 0.82)], [Point(0.82, 0.18), Point(0.18, 0.82)]],
                         circle: false, halfFill: false)
        case .solved:
            return Shape(polylines: [[Point(0.28, 0.52), Point(0.44, 0.68), Point(0.73, 0.36)]], circle: true, halfFill: false)
        case .simplified:
            return Shape(polylines: [], circle: true, halfFill: true)
        }
    }

    /// The one stroke weight of every glyph `size` pixels across: 9 % of the size, never under 2 px.
    public static func strokeWidth(size: Double) -> Double { max(2, 0.09 * size) }

    /// Size of a status glyph set beside text of `textSize` pixels: the glyph matches the cap height of the word.
    public static func statusSize(textSize: Double) -> Double { (0.72 * textSize).rounded() }

    /// Space between a status glyph and its word, in pixels, for text of `textSize` pixels.
    public static func statusGap(textSize: Double) -> Double { (0.3 * textSize).rounded() }

    /// The word a text alternative or VoiceOver uses for the glyph. The glyph adds no meaning of its own: a status word
    /// or the chip's kind always sits beside it.
    public var spokenName: String {
        switch self {
        case .check: return "Correct"
        case .cross: return "Wrong"
        case .solved: return "Solved"
        case .simplified: return "Simplified"
        }
    }

    /// The colour role of a status glyph and its mark (an arrow beside it): ✓ takes `positive` (the `good` green), ✕
    /// takes `negative` (the `red`, Studio #E24947, Paper #C2272D). The word beside it stays `ink`. Nil for the scope
    /// icons, which are `ink` or, for Solved, `good`.
    public var statusRole: MGColorRole? {
        switch self {
        case .check: return .good
        case .cross: return .red
        case .solved, .simplified: return nil
        }
    }

    /// The scope chip icon for a scope's kind (the words before " · "): solved for "Solved", else the half-filled circle.
    public static func scopeIcon(kind: String) -> MGGlyph { kind == "Solved" ? .solved : .simplified }

    /// A scope string split into its kind and detail at the first " · " ("Simplified · binary search tree").
    public static func scopeParts(_ scope: String) -> (kind: String, detail: String?) {
        guard let range = scope.range(of: " · ") else { return (scope, nil) }
        return (String(scope[..<range.lowerBound]), String(scope[range.upperBound...]))
    }
}
