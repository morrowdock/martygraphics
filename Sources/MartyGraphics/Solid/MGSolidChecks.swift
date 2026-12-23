// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Geometric checks a host can run before showing a compiled assembly.
public enum MGSolidChecks {
    public struct MeshReport: Equatable, Sendable {
        /// Deepest radial intrusion of one gear outline into the other's material (mm); <= 0 means no overlap.
        public var maxPenetration: Double
        /// Smallest radial clearance seen between mating outlines (mm); small and positive means engaged with backlash.
        public var minClearance: Double
        public var samples: Int
        public var pairs: Int
    }

    /// Sweeps every gear pair of a compiled document over `samples` input angles and measures 2D tooth overlap in
    /// the gears' common plane. Outline vertices of each gear are tested against the other's polygon.
    public static func gearMeshes(_ doc: MGSolidDocument, samples: Int = 120, inputRange: ClosedRange<Double> = 0...(2 * .pi)) -> MeshReport {
        var pen = -Double.infinity, gap = Double.infinity
        var outlines: [String: [MGVec2]] = [:]
        func outline(_ id: String) -> [MGVec2] {
            if let o = outlines[id] { return o }
            let g = doc.gears[id]
            let o = g?.spur?.outline() ?? g?.ring?.outline() ?? []
            outlines[id] = o
            return o
        }
        for k in 0..<max(1, samples) {
            let s = inputRange.lowerBound + (inputRange.upperBound - inputRange.lowerBound) * Double(k) / Double(max(1, samples))
            let pose = doc.pose(MGPoseParameters(input: s))
            for pair in doc.assembly.gearPairs {
                guard let ga = doc.gears[pair.a], let gb = doc.gears[pair.b] else { continue }
                let fa = (pose.world[pair.a] ?? .identity) * ga.local, fb = (pose.world[pair.b] ?? .identity) * gb.local
                let r = contact(outline(pair.a), fa, ring: ga.ring != nil, outline(pair.b), fb)
                pen = max(pen, r.penetration); gap = min(gap, r.gap)
            }
        }
        return MeshReport(maxPenetration: pen, minClearance: gap, samples: samples, pairs: doc.assembly.gearPairs.count)
    }

    /// Deepest tooth overlap (mm) of one meshing pair at `centreDistance` (mm; nil: the standard distance), swept over
    /// one tooth pitch in the frame where both centres are fixed. `a` is a spur gear or a ring; `b` is a spur gear. The
    /// gears are phased with `MGGearPhase` and turned at the tooth ratio, so any overlap is interference of the tooth
    /// shapes at that distance (for example a ring with too few more teeth than its planet). A `centreDistance` that is
    /// not finite and positive gives infinity.
    public static func pairInterference(_ a: MGSolidGear, _ b: MGSolidGear, samples: Int = 16, centreDistance: Double? = nil) -> Double {
        guard let sweep = PairSweep(a, b, centreDistance: centreDistance) else { return .infinity }
        return sweep.grid(max(1, samples)).max()!
    }

    /// True when the pair overlaps by more than `limit` (mm) anywhere in one pitch. A coarse sweep decides pairs that
    /// clearly overlap or clearly clear. The overlap has narrow peaks that an even sweep can step over, so for the other
    /// pairs a finer grid only finds where the overlap comes near the limit: those intervals are split, and every local
    /// maximum there is refined to its peak.
    static func pairOverlaps(_ a: MGSolidGear, _ b: MGSolidGear, centreDistance: Double?, limit: Double) -> Bool {
        guard let sweep = PairSweep(a, b, centreDistance: centreDistance) else { return true }
        let coarse = sweep.grid(16).max()!
        if coarse > limit { return true }
        if coarse < -clearMargin * a.module { return false }
        let n = 128, split = 4, fine = n * split, near = limit - nearMargin * a.module
        let grid = sweep.grid(n)
        var values = [Double](repeating: -.infinity, count: fine)
        for k in 0..<n where max(grid[k], grid[(k + 1) % n]) > near {
            values[k * split] = grid[k]; values[(k + 1) % n * split] = grid[(k + 1) % n]
            for i in (k * split + 1)..<((k + 1) * split) { values[i] = sweep.overlap(at: Double(i) / Double(fine)) }
        }
        if values.max()! > limit { return true }
        return (0..<fine).contains { i in
            values[i] > near && values[i] >= values[(i + fine - 1) % fine] && values[i] >= values[(i + 1) % fine]
                && sweep.peak(from: Double(i - 1) / Double(fine), to: Double(i + 1) / Double(fine)) > limit
        }
    }
    /// In modules. The largest shortfalls measured over random pairs were 0.051 for 16 samples a pitch (`clearMargin`
    /// allows 0.09 below the limit) and 0.004 for 128 (`nearMargin`).
    static let clearMargin = 0.08, nearMargin = 0.01

    /// A closed outline with what a contact test needs from it.
    private struct Outline {
        let points: [MGVec2], boundary: MGProfile.PolarBoundary, radii: ClosedRange<Double>
        init(_ p: [MGVec2]) {
            let r = p.map(\.length)
            points = p; boundary = MGProfile.PolarBoundary(loopCCW: p); radii = (r.min()! - 0.5)...(r.max()! + 0.5)
        }
    }

    /// A meshing pair in the frame where both centres are fixed, with its outlines built once for the whole sweep.
    private struct PairSweep {
        let a: Outline, b: Outline, isRing: Bool, za: Double, zb: Double, d: Double

        init?(_ a: MGSolidGear, _ b: MGSolidGear, centreDistance: Double?) {
            guard let sb = b.spur, let outlineA = a.spur?.outline() ?? a.ring?.outline() else { return nil }
            if let centreDistance, !(centreDistance.isFinite && centreDistance > 0) { return nil }
            isRing = a.ring != nil
            za = Double(a.teeth); zb = Double(sb.teeth)
            d = centreDistance ?? (isRing ? za - zb : za + zb) * a.module / 2
            // Phases at input 0 with b's centre on +X (beta = 0).
            let phaseB = isRing ? 0 : MGGearPhase.external(zA: a.teeth, phaseA: 0, zB: sb.teeth, beta: 0)
            self.a = Outline(outlineA); self.b = Outline(sb.outline(phase: phaseB))
        }

        /// The overlap (mm) with `a` turned by `fraction` of its pitch; it repeats every whole pitch.
        func overlap(at fraction: Double) -> Double {
            let t = 2 * Double.pi / za * fraction
            // External gears counter-rotate; a planet turns the same way as its ring (zA tA = +/- zB tB).
            let tb = (isRing ? 1 : -1) * t * za / zb
            let fa = MGTransform.rotation(axis: .unitZ, angle: t)
            let fb = MGTransform.translation(MGVec3(d, 0, 0)) * .rotation(axis: .unitZ, angle: tb)
            return MGSolidChecks.contact(a, fa, ring: isRing, b, fb).penetration
        }

        func grid(_ n: Int) -> [Double] { (0..<n).map { overlap(at: Double($0) / Double(n)) } }

        /// Golden-section search for the peak in a bracket. 14 steps narrow a 1/256 pitch bracket below 5e-6 pitch.
        func peak(from lo: Double, to hi: Double) -> Double {
            let g = (5.0.squareRoot() - 1) / 2
            var lo = lo, hi = hi, x = hi - g * (hi - lo), y = lo + g * (hi - lo)
            var fx = overlap(at: x), fy = overlap(at: y), best = max(fx, fy)
            for _ in 0..<14 {
                if fx >= fy {
                    hi = y; y = x; fy = fx
                    x = hi - g * (hi - lo); fx = overlap(at: x); best = max(best, fx)
                } else {
                    lo = x; x = y; fx = fy
                    y = lo + g * (hi - lo); fy = overlap(at: y); best = max(best, fy)
                }
            }
            return best
        }
    }

    /// Radial overlap of outline `b` with gear `a` (a spur gear, or a ring when `ring` is true) and vice versa.
    public static func contact(_ a: [MGVec2], _ fa: MGTransform, ring: Bool, _ b: [MGVec2], _ fb: MGTransform) -> (penetration: Double, gap: Double) {
        guard a.count > 2, b.count > 2 else { return (-.infinity, .infinity) }
        return contact(Outline(a), fa, ring: ring, Outline(b), fb)
    }

    private static func contact(_ a: Outline, _ fa: MGTransform, ring: Bool, _ b: Outline, _ fb: MGTransform) -> (penetration: Double, gap: Double) {
        let ia = fa.inverse, ib = fb.inverse
        let (aLo, aHi, bLo, bHi) = (a.radii.lowerBound, a.radii.upperBound, b.radii.lowerBound, b.radii.upperBound)
        var pen = -Double.infinity, gap = Double.infinity
        for p in b.points {
            let l = ia.apply(fb.apply(MGVec3(p.x, p.y, 0)))
            let r = (l.x * l.x + l.y * l.y).squareRoot()
            guard r > aLo, r < aHi else { continue }
            let boundary = a.boundary.radius(at: atan2(l.y, l.x))
            let d = ring ? r - boundary : boundary - r
            pen = max(pen, d); gap = min(gap, -d)
        }
        for p in a.points {
            let l = ib.apply(fa.apply(MGVec3(p.x, p.y, 0)))
            let r = (l.x * l.x + l.y * l.y).squareRoot()
            guard r > bLo, r < bHi else { continue }
            let d = b.boundary.radius(at: atan2(l.y, l.x)) - r
            pen = max(pen, d); gap = min(gap, -d)
        }
        return (pen, gap)
    }
}
