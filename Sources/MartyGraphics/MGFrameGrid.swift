// SPDX-License-Identifier: Apache-2.0
import Foundation

// Design v2 shared frame grid: the one source for the safe area, the type table and the chip metrics that the 2D
// board, its export, the ML boards and the 3D plate stills place their title, scope chip, picture, readout and
// caption with. Foundation only and pure, so every surface and the web renderer's port
// (tools/web-renderer/src/frame-grid.ts) can be checked against one fixture
// (tools/web-renderer/parity/frame-grid.json). Every length is in pixels of the output frame, at u = 1 px when the
// short side is 1080.

/// The type sizes of one format, from the design v2 type table: size and line height of each role, and the floor.
@_spi(Experimental) public struct MGFrameType: Equatable, Sendable {
    public var title: Double, titleLine: Double
    public var step: Double, stepLine: Double
    public var label: Double, labelLine: Double
    public var value: Double, valueLine: Double
    public var caption: Double, captionLine: Double
    /// The type floor: no text is set smaller.
    public var floor: Double
}

@_spi(Experimental) public enum MGFrameGrid {
    /// 9:16 Shorts, 1:1 feed and 16:9 lessons. A frame taller than wide is portrait; wider than tall is landscape.
    public enum Format: String, Sendable, CaseIterable { case portrait, square, landscape }

    public static func format(width: Double, height: Double) -> Format {
        if height > width { return .portrait }
        return width > height ? .landscape : .square
    }

    /// u = short side ÷ 1080, floored at 0.5 so text on a small canvas never shrinks below half size.
    public static func unit(width: Double, height: Double) -> Double {
        let short: Double = min(width, height)
        return max(0.5, short / 1080)
    }

    /// The design v2 safe area (top / right / bottom / left in u): 9:16 220 / 64 / 420 / 64, 1:1 64 on every side,
    /// 16:9 64 / 96 / 64 / 96. With a presenter the left 45 % of the frame stays clear for the camera and the frame
    /// follows the 1:1 side margins.
    public static func safeArea(width: Double, height: Double, unit u: Double, presenter: Bool = false) -> MGAnnotationRect {
        let f = format(width: width, height: height)
        let sideUnits: Double = f == .landscape && !presenter ? 96 : 64
        let side: Double = sideUnits * u
        let top: Double = (f == .portrait ? 220 : 64) * u
        let bottom: Double = (f == .portrait ? 420 : 64) * u
        let reserved: Double = presenter ? width * 0.45 : 0
        let left: Double = side + reserved
        let w: Double = max(0, width - left - side)
        let h: Double = max(0, height - top - bottom)
        return MGAnnotationRect(x: left, y: top, width: w, height: h)
    }

    /// The design v2 type table at unit `u`.
    public static func type(_ format: Format, unit u: Double) -> MGFrameType {
        switch format {
        case .portrait:
            return MGFrameType(title: 84 * u, titleLine: 88 * u, step: 44 * u, stepLine: 54 * u,
                               label: 40 * u, labelLine: 46 * u, value: 38 * u, valueLine: 46 * u,
                               caption: 30 * u, captionLine: 38 * u, floor: 28 * u)
        case .square:
            return MGFrameType(title: 72 * u, titleLine: 76 * u, step: 40 * u, stepLine: 50 * u,
                               label: 36 * u, labelLine: 42 * u, value: 34 * u, valueLine: 42 * u,
                               caption: 28 * u, captionLine: 36 * u, floor: 28 * u)
        case .landscape:
            return MGFrameType(title: 72 * u, titleLine: 76 * u, step: 40 * u, stepLine: 50 * u,
                               label: 38 * u, labelLine: 44 * u, value: 36 * u, valueLine: 44 * u,
                               caption: 30 * u, captionLine: 38 * u, floor: 30 * u)
        }
    }

    /// The burned-in caption of a board export's caption bar: 40 u in every format, 9:16 Shorts too, so approved
    /// Shorts keep their wrapping. This is the export value; the `step` role (44 u in 9:16) is the board's step size
    /// everywhere else.
    public static func exportCaption(unit u: Double) -> Double { 40 * u }

    /// The scope chip ("Simplified", "Solved"): a pill 1.85 × the `caption` size tall.
    public static func scopeChipHeight(caption: Double) -> Double { (1.85 * caption).rounded(.up) }

    /// A value or result chip: 1.62 × the `value` size tall.
    public static func readoutHeight(value: Double) -> Double { (1.62 * value).rounded(.up) }

    /// The 24 u keep-out around the scope chip, plus its 2 u outline: no other element enters it.
    public static func scopeKeepOut(unit u: Double) -> Double { 24 * u + 2 * u }

    /// The layers of a result chip, outermost first, as outsets from the chip's box: the 3 u `highlightRing` outside a
    /// 3 u `stage` casing, then the `highlightWash` fill. Each layer's radius is the 10 u chip radius plus its outset.
    public enum ReadoutLayer: String, Sendable, CaseIterable { case ring, casing, wash }

    public static func readoutLayers(unit u: Double) -> [(layer: ReadoutLayer, outset: Double, radius: Double)] {
        let radius: Double = 10 * u
        let ring: Double = 6 * u
        let casing: Double = 3 * u
        return [(.ring, ring, radius + ring), (.casing, casing, radius + casing), (.wash, 0, radius)]
    }

    /// How far the result chip's ring reaches outside its box (ring and casing).
    public static func readoutReach(unit u: Double) -> Double { 6 * u }

    /// The parts of a board export's step caption bar (DESIGN-V2.md, "The step caption bar"), placed in its bar.
    public struct CaptionBar: Equatable, Sendable {
        /// The step badge: a 152 × 40 u pill 28 u in from the bar's top left.
        public var pill: MGAnnotationRect
        /// The DM Mono size of the badge and the wordmark: 30 u in 16:9, 28 u (the type floor) in 9:16 and 1:1.
        public var badgeFont: Double
        /// One tick per step, 8 u from 12 u after the pill, narrower when the steps would pass the tick room.
        public var ticks: [MGAnnotationRect]
        /// How many ticks, from the first, are done or current (`ink`); the rest are `rule`.
        public var doneTicks: Int
        /// The wordmark's point: its trailing edge and vertical centre in 9:16 (`wordmarkTrailing`, on the badge's line),
        /// else its top leading corner (under the badge).
        public var wordmarkX: Double, wordmarkY: Double
        public var wordmarkTrailing: Bool
        /// The first caption line's top left: under the badge in 9:16, beside it otherwise.
        public var textX: Double, textY: Double
    }

    /// The caption bar's parts in `bar`, for step `step` (0-based) of `steps`, in a `width` × `height` export at unit
    /// `u`. Pure; `MGBoardExport.drawCaption` draws these, and the web port (tools/web-renderer/src/chrome.ts) checks the
    /// same numbers in tools/web-renderer/parity/chrome.json.
    public static func captionBar(_ bar: MGAnnotationRect, unit u: Double, width: Double, height: Double,
                                  step: Int, steps: Int) -> CaptionBar {
        let portrait: Bool = height > width
        let left: Double = bar.x + 28 * u
        let top: Double = bar.y + 28 * u
        let badgeSize: Double = width > height ? 30 : 28
        let pill = MGAnnotationRect(x: left, y: top, width: 152 * u, height: 40 * u)
        let middle: Double = pill.y + pill.height / 2
        let firstTick: Double = pill.maxX + 12 * u
        let tickEnd: Double = portrait ? bar.maxX - 230 * u : left + 256 * u
        let count: Int = max(0, steps)
        let stride: Double = min(12 * u, (tickEnd - firstTick) / Double(max(1, count)))
        var ticks: [MGAnnotationRect] = []
        if stride > 0 {
            let tickWidth: Double = min(8 * u, stride * 0.70)
            for tick in 0..<count {
                let x: Double = firstTick + Double(tick) * stride
                ticks.append(MGAnnotationRect(x: x, y: middle - 4 * u, width: tickWidth, height: 8 * u))
            }
        }
        let done: Int = min(count, max(0, step + 1))
        let markX: Double = portrait ? bar.maxX - 28 * u : left
        let markY: Double = portrait ? middle : top + 48 * u
        let textX: Double = left + (portrait ? 0 : 264 * u)
        let textY: Double = top + (portrait ? 56 * u : 0)
        return CaptionBar(pill: pill, badgeFont: (badgeSize * u).rounded(.up), ticks: ticks, doneTicks: done,
                          wordmarkX: markX, wordmarkY: markY, wordmarkTrailing: portrait, textX: textX, textY: textY)
    }
}
