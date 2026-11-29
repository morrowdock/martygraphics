// SPDX-License-Identifier: Apache-2.0
import Foundation

/// A CSS-style cubic Bézier easing from (0, 0) to (1, 1) with control points (x1, y1) and (x2, y2): the design v2
/// motion curves (DESIGN-V2.md, "Motion"). Pure; inputs outside 0...1 and NaN are clamped, as `MGEasing.Curve` does.
@_spi(Experimental) public struct MGBezierEasing: Equatable, Sendable {
    public var x1: Double, y1: Double, x2: Double, y2: Double
    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }

    /// Anything appearing.
    public static let enter = MGBezierEasing(0.16, 1, 0.3, 1)
    /// An object or the camera travelling between two rests.
    public static let move = MGBezierEasing(0.65, 0, 0.35, 1)
    /// A stroke drawing on, tail to tip.
    public static let draw = MGBezierEasing(0.33, 1, 0.68, 1)
    /// Anything leaving.
    public static let exit = MGBezierEasing(0.4, 0, 1, 1)

    private static func coordinate(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let s: Double = 1 - t
        let first: Double = 3 * s * s * t * a
        let second: Double = 3 * s * t * t * b
        return first + second + t * t * t
    }

    private static func slope(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let s: Double = 1 - t
        let first: Double = 3 * s * s * a
        let second: Double = 6 * s * t * (b - a)
        let third: Double = 3 * t * t * (1 - b)
        return first + second + third
    }

    /// The eased value at progress `x` (time). Solves the curve's x(t) = x by Newton steps with a bisection fallback,
    /// then returns y(t).
    public func at(_ x: Double) -> Double {
        let p: Double = x.isNaN ? 0 : min(1, max(0, x))
        if p == 0 || p == 1 { return p }
        var t: Double = p
        for _ in 0..<8 {
            let error: Double = Self.coordinate(t, x1, x2) - p
            if abs(error) < 1e-7 { return Self.coordinate(t, y1, y2) }
            let d: Double = Self.slope(t, x1, x2)
            if abs(d) < 1e-6 { break }
            t = min(1, max(0, t - error / d))
        }
        var low: Double = 0, high: Double = 1
        t = p
        for _ in 0..<40 {
            let value: Double = Self.coordinate(t, x1, x2)
            if abs(value - p) < 1e-7 { break }
            if value < p { low = t } else { high = t }
            t = (low + high) / 2
        }
        return Self.coordinate(t, y1, y2)
    }
}

/// The focus part of the design v2 step-reveal choreography (DESIGN-V2.md, "Motion" and "Focus and highlight"), at one
/// time after a step change: row 2, the old focus loses its ring and the other marks dim, from f0 over 6 f (`exit`);
/// row 7, the new focus ring draws on and its wash fades in, from f37 over 9 f (`draw`). At 30 fps.
///
/// With Reduce Motion nothing draws on: the settled state is reached by one 6 f crossfade from f0, the ring and wash
/// fading in while the old ring fades out. Pure, so the sequence is checked frame by frame without a window. Only the
/// live 2D board uses it; exports draw the settled focus, so their timing does not change.
@_spi(Experimental) public struct MGFocusMotion: Equatable, Sendable {
    /// How much of the new focus ring is shown, 0...1: the drawn length when `ringDrawsOn`, else its opacity.
    public var ring: Double
    /// True while the ring draws on tail to tip; false when it crossfades (Reduce Motion) or is settled.
    public var ringDrawsOn: Bool
    /// Opacity of the new focus wash, 0...1.
    public var wash: Double
    /// How far the marks that are not the focus have dimmed, 0 (full strength) to 1 (the theme's `dim`).
    public var dim: Double
    /// Opacity of the old focus ring, 0...1.
    public var leaving: Double

    public init(ring: Double, ringDrawsOn: Bool, wash: Double, dim: Double, leaving: Double) {
        self.ring = ring; self.ringDrawsOn = ringDrawsOn; self.wash = wash; self.dim = dim; self.leaving = leaving
    }

    /// The settled state: ring and wash in full, the others dimmed, no old ring.
    public static let settled = MGFocusMotion(ring: 1, ringDrawsOn: false, wash: 1, dim: 1, leaving: 0)

    public static let fps: Double = 30
    /// `fade`: the old ring, the dimming and the Reduce Motion crossfade.
    public static let fadeFrames: Double = 6
    /// Row 7 starts at f37.
    public static let ringStartFrame: Double = 37
    /// `ring`: the ring drawing on.
    public static let ringFrames: Double = 9

    /// Seconds after the step change at which the focus is settled.
    public static func settledAfter(reduceMotion: Bool) -> Double {
        let frames: Double = reduceMotion ? fadeFrames : ringStartFrame + ringFrames
        return frames / fps
    }

    /// The focus `elapsed` seconds after a step change. Before the change (negative) nothing has moved yet: the old
    /// ring shows and nothing new is dimmed. NaN counts as settled.
    public static func at(_ elapsed: Double, reduceMotion: Bool) -> MGFocusMotion {
        guard !elapsed.isNaN else { return .settled }
        let frame: Double = elapsed * fps
        if reduceMotion {
            let p: Double = min(1, max(0, frame / fadeFrames))
            return MGFocusMotion(ring: p, ringDrawsOn: false, wash: p, dim: p, leaving: 1 - p)
        }
        let fade: Double = MGBezierEasing.exit.at(frame / fadeFrames)
        let draw: Double = MGBezierEasing.draw.at((frame - ringStartFrame) / ringFrames)
        let drawing = draw > 0 && draw < 1
        return MGFocusMotion(ring: draw, ringDrawsOn: drawing, wash: draw, dim: fade, leaving: 1 - fade)
    }

    /// The opacity of a mark that is not the focus, for a theme whose settled dim is `dim`.
    public func opacity(settledDim dim: Double) -> Double { 1 - (1 - dim) * self.dim }
}
