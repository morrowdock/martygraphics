// SPDX-License-Identifier: Apache-2.0
import Foundation

// Design v2 phase 3: a 3D still on a Studio plate (docs/VISUAL-STYLE.md, design v2 "3D"). The layout of one frame
// (title, scope chip, plate, hero readout), part labels with cased leaders, and the checks that make the labels
// honest: every anchor lies inside its part's projected silhouette and is the first surface its camera ray meets (so
// it is not occluded), the engine's own occlusion test agrees, no two leaders cross, no leader runs through another
// label, no label covers the subject, and the subject fills the stage. Foundation only and deterministic; the
// CoreGraphics drawing is `MGSolidPlateStill`. Pixels only: the camera comes from the existing framing rule
// (`MGSolidFraming.clearView`) and no geometry, fact or check changes.

/// The two v2 themes of a plate still. `paper` places the render on a dark Studio plate; `studio` lets the render's
/// own backdrop fill the frame behind the chrome.
@_spi(Experimental) public enum MGPlateTheme: String, CaseIterable, Sendable {
    case studio, paper

    /// The design v2 tokens (sRGB, 0...1).
    public var palette: MGPlatePalette { self == .studio ? .studio : .paper }
}

/// The v2 surface, ink and highlight tokens a plate still draws with (sRGB components, 0...1).
@_spi(Experimental) public struct MGPlatePalette: Equatable, Sendable {
    public var stage: [Double], surface: [Double], surface2: [Double], line: [Double], rule: [Double]
    public var ink: [Double], ink2: [Double], ink3: [Double]
    public var highlight: [Double], highlightRing: [Double], highlightWash: [Double], good: [Double]

    static func rgb(_ v: UInt32) -> [Double] {
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        return [r, g, b]
    }

    public static let studio = MGPlatePalette(
        stage: rgb(0x0B0C10), surface: rgb(0x15171C), surface2: rgb(0x1E2128), line: rgb(0x2B2F38), rule: rgb(0x6B7180),
        ink: rgb(0xF4EFEA), ink2: rgb(0xB9B2AC), ink3: rgb(0x918C89),
        highlight: rgb(0xFFBE2E), highlightRing: rgb(0xFFBE2E), highlightWash: rgb(0x483C20), good: rgb(0x5FE87C))

    public static let paper = MGPlatePalette(
        stage: rgb(0xF5F1EC), surface: rgb(0xFFFDFA), surface2: rgb(0xECE6DF), line: rgb(0xDCD4CB), rule: rgb(0x857B73),
        ink: rgb(0x1B1716), ink2: rgb(0x544B47), ink3: rgb(0x6B615C),
        highlight: rgb(0xF5B400), highlightRing: rgb(0x1B1716), highlightWash: rgb(0xFBDE91), good: rgb(0x006E29))
}

/// The faces a plate still sets text in: Bricolage Grotesque at 600 or 700, or DM Mono.
@_spi(Experimental) public enum MGPlateFace: Sendable {
    case display600, display700, mono
}

/// Width of a line of text in pixels. The default is an estimate from the fonts' average advances, so the layout runs
/// without a text engine; the CoreGraphics drawing passes CoreText's real widths.
@_spi(Experimental) public typealias MGPlateMeasure = (String, MGPlateFace, Double) -> Double

/// The type sizes of one format (pixels at 1 u = 1 px), from the design v2 type table.
@_spi(Experimental) public struct MGPlateType: Equatable, Sendable {
    public var title: Double, titleLine: Double
    public var label: Double, labelLine: Double
    public var value: Double, valueLine: Double
    public var caption: Double, captionLine: Double
    /// The type floor: no text is set smaller.
    public var floor: Double
}

/// One frame of a plate still: its size, unit, safe area and the boxes of the chrome. Every length is in pixels.
@_spi(Experimental) public struct MGSolidPlateFrame: Equatable, Sendable {
    public enum Format: String, Sendable { case portrait, square, landscape }

    public var width: Double, height: Double
    /// u = short side ÷ 1080, floored at 0.5.
    public var unit: Double
    public var format: Format
    public var type: MGPlateType
    public var safe: MGAnnotationRect
    public var titleLines: [String]
    public var title: MGAnnotationRect
    public var chip: MGAnnotationRect
    /// The chip grown by the 24 u keep-out (plus its 2 u outline): no other element enters it.
    public var chipKeepOut: MGAnnotationRect
    public var plate: MGAnnotationRect
    public var plateRadius: Double
    /// The hero readout chip; inside the plate in landscape, under it in portrait and square.
    public var readout: MGAnnotationRect?
    public var readoutInPlate: Bool
    /// Inner padding of the plate that labels keep.
    public var platePadding: Double

    public static func unit(width: Double, height: Double) -> Double {
        let short: Double = min(width, height)
        return max(0.5, short / 1080)
    }

    public static func format(width: Double, height: Double) -> Format {
        if height > width { return .portrait }
        return width > height ? .landscape : .square
    }

    /// The design v2 type table at unit `u`.
    public static func type(_ format: Format, unit u: Double) -> MGPlateType {
        switch format {
        case .portrait:
            return MGPlateType(title: 84 * u, titleLine: 88 * u, label: 40 * u, labelLine: 46 * u, value: 38 * u, valueLine: 46 * u,
                               caption: 30 * u, captionLine: 38 * u, floor: 28 * u)
        case .square:
            return MGPlateType(title: 72 * u, titleLine: 76 * u, label: 36 * u, labelLine: 42 * u, value: 34 * u, valueLine: 42 * u,
                               caption: 28 * u, captionLine: 36 * u, floor: 28 * u)
        case .landscape:
            return MGPlateType(title: 72 * u, titleLine: 76 * u, label: 38 * u, labelLine: 44 * u, value: 36 * u, valueLine: 44 * u,
                               caption: 30 * u, captionLine: 38 * u, floor: 30 * u)
        }
    }

    /// The design v2 safe area: 9:16 220 / 64 / 420 / 64, 1:1 64 on every side, 16:9 64 / 96 / 64 / 96 (top, right,
    /// bottom, left), in u.
    public static func safeArea(width: Double, height: Double, unit u: Double) -> MGAnnotationRect {
        let f = format(width: width, height: height)
        let side: Double = (f == .landscape ? 96 : 64) * u
        let top: Double = (f == .portrait ? 220 : 64) * u
        let bottom: Double = (f == .portrait ? 420 : 64) * u
        let w: Double = max(0, width - 2 * side)
        let h: Double = max(0, height - top - bottom)
        return MGAnnotationRect(x: side, y: top, width: w, height: h)
    }
}

/// The scope chip's words: the kind ("Solved") and its detail ("gear ratios only").
@_spi(Experimental) public struct MGPlateScope: Equatable, Sendable {
    public var kind: String
    public var detail: String
    /// True when the engine solved what the chip names (a check icon in `good`); else the half-filled circle.
    public var solved: Bool
    public init(kind: String, detail: String, solved: Bool) { self.kind = kind; self.detail = detail; self.solved = solved }
}

/// The hero readout: one result chip ("Ratio" "12.25 : 1").
@_spi(Experimental) public struct MGPlateReadout: Equatable, Sendable {
    public var symbol: String
    public var value: String
    public init(symbol: String, value: String) { self.symbol = symbol; self.value = value }
}

/// One part label to place: its words, an optional second line, and the parts it may anchor on (first usable wins).
@_spi(Experimental) public struct MGPlateLabelSpec: Equatable, Sendable {
    public var id: String
    public var text: String
    public var detail: String?
    public var parts: [String]
    public init(id: String, text: String, detail: String? = nil, parts: [String]) {
        self.id = id; self.text = text; self.detail = detail; self.parts = parts
    }
}

/// A placed label: the text block, its anchor on the part, and the leader from the anchor to the text.
@_spi(Experimental) public struct MGPlateLabel: Equatable, Sendable {
    public enum Align: String, Sendable { case left, right }
    public var id: String
    public var part: String
    public var text: String
    public var detail: String?
    /// The text block (both lines).
    public var box: MGAnnotationRect
    public var align: Align
    /// Where the leader starts: a point on the part, in frame pixels.
    public var anchor: MGVec2
    /// The anchor's surface point (kernel world, mm): the first hit of the camera ray through `anchor`.
    public var surface: MGVec3
    /// The leader from the anchor to the text: two or three points (at most one elbow).
    public var leader: [MGVec2]
    /// The label covers part of the subject and so gets a `surface2` plate with a casing (design v2 label rule).
    public var plated: Bool
}

/// The results of the plate checks. `ok` is true when every check passes.
@_spi(Experimental) public struct MGSolidPlateReport: Equatable, Sendable {
    /// Labels requested and labels placed.
    public var requested: Int, placed: Int
    /// Anchors whose dot (and its ring) is not wholly on the visible part, by label id.
    public var offPart: [String]
    /// Anchors the engine's occlusion test reports behind another part (or cannot decide), by label id.
    public var occluded: [String]
    /// Pairs of leaders that cross.
    public var crossings: Int
    /// Leaders that run through another label's text, the scope chip or the readout.
    public var leaderHits: Int
    /// Pairs of labels closer than 12 u.
    public var overlaps: Int
    /// Labels whose text covers the subject (drawn with a plate).
    public var plated: [String]
    /// True when the readout chip covers the subject.
    public var readoutOverlaps: Bool
    /// The subject's visible height over the plate's height.
    public var occupancy: Double
    /// Elements inside the scope chip's 24 u keep-out.
    public var keepOutHits: Int
    /// Elements outside the safe area.
    public var outsideSafe: Int
    /// Smallest text size used and the floor of the format (pixels).
    public var smallestText: Double, floor: Double
    /// Rays the visibility map cast, and whether its budget ran out (cells then count as unknown).
    public var rays: Int
    public var overBudget: Bool

    /// Smallest share of the plate height the subject must fill (design v2 layout, "3D").
    public static let minimumOccupancy = 0.55

    public var ok: Bool { failures.isEmpty }

    /// Plain-text reasons for every failed check (empty when `ok`).
    public var failures: [String] {
        var out: [String] = []
        if placed != requested { out.append("placed \(placed) of \(requested) labels") }
        if !offPart.isEmpty { out.append("anchors off their part: " + offPart.joined(separator: ", ")) }
        if !occluded.isEmpty { out.append("anchors occluded: " + occluded.joined(separator: ", ")) }
        if crossings > 0 { out.append("\(crossings) leader crossing(s)") }
        if leaderHits > 0 { out.append("\(leaderHits) leader(s) through text or chrome") }
        if overlaps > 0 { out.append("\(overlaps) pair(s) of labels closer than 12 u") }
        if !plated.isEmpty { out.append("labels over the subject: " + plated.joined(separator: ", ")) }
        if readoutOverlaps { out.append("readout over the subject") }
        if occupancy < MGSolidPlateReport.minimumOccupancy { out.append("subject fills \(occupancy) of the plate height") }
        if keepOutHits > 0 { out.append("\(keepOutHits) element(s) inside the scope chip keep-out") }
        if outsideSafe > 0 { out.append("\(outsideSafe) element(s) outside the safe area") }
        if smallestText < floor { out.append("text at \(smallestText) px, under the \(floor) px floor") }
        if overBudget { out.append("visibility map over its ray budget") }
        return out
    }
}

/// A composed plate still: the frame, the camera and safe window the render takes, the placed labels and the checks.
@_spi(Experimental) public struct MGSolidPlateComposition {
    public var frame: MGSolidPlateFrame
    public var theme: MGPlateTheme
    public var title: String
    public var scope: MGPlateScope
    public var readout: MGPlateReadout?
    /// The hero view and pose, and the camera from `MGSolidFraming.clearView` for the subject window.
    public var view: MGSolidView
    public var params: MGPoseParameters
    public var camera: MGSolidCamera
    /// The window the model is clipped to (normalised device coordinates), the subject zone inside the plate.
    public var window: MGSolidFraming.Window
    public var labels: [MGPlateLabel]
    public var report: MGSolidPlateReport
}

@_spi(Experimental) public enum MGSolidPlateLayout {
    /// Default text measure: average advances of Bricolage Grotesque (0.56 em at 600, 0.58 em at 700) and DM Mono's
    /// fixed 0.6 em, per Unicode scalar.
    public static func estimate(_ text: String, _ face: MGPlateFace, _ size: Double) -> Double {
        let n = Double(text.unicodeScalars.count)
        switch face {
        case .display600: return n * 0.56 * size
        case .display700: return n * 0.58 * size
        case .mono: return n * 0.6 * size
        }
    }

    /// Words of `text` set on at most `maxLines` lines of `width`; the last line ends in "…" when the words do not fit.
    public static func wrap(_ text: String, width: Double, maxLines: Int, face: MGPlateFace, size: Double,
                            measure: MGPlateMeasure) -> [String] {
        let words = text.split(separator: " ").map(String.init)
        var lines: [String] = []
        var current = ""
        var next = 0
        while next < words.count {
            let candidate = current.isEmpty ? words[next] : current + " " + words[next]
            if current.isEmpty || measure(candidate, face, size) <= width {
                current = candidate
                next += 1
                continue
            }
            lines.append(current)
            current = ""
            if lines.count == maxLines { break }
        }
        if !current.isEmpty { lines.append(current) }
        let overflows = lines.last.map { measure($0, face, size) > width } ?? false
        guard next < words.count || overflows, let last = lines.popLast() else { return lines }
        // Not every word fits: the last line takes the rest and is shortened until it and the ellipsis fit.
        var trimmed = next < words.count ? last + " " + words[next...].joined(separator: " ") : last
        while trimmed.count > 1, measure(trimmed + "…", face, size) > width { trimmed.removeLast() }
        lines.append(trimmed.trimmingCharacters(in: .whitespaces) + "…")
        return lines
    }

    /// Width of the scope chip's content row: icon, kind, " · ", detail, with its padding.
    static func chipWidth(_ scope: MGPlateScope, type t: MGPlateType, unit u: Double, measure: MGPlateMeasure) -> Double {
        let icon: Double = t.caption
        let kind: Double = measure(scope.kind, .display600, t.caption)
        let dot: Double = measure(" · ", .mono, t.caption)
        let detail: Double = measure(scope.detail, .mono, t.caption)
        let pad: Double = 16 * u
        let gap: Double = 10 * u
        return (pad + icon + gap + kind + dot + detail + pad).rounded(.up)
    }

    /// Width of the readout chip: symbol, gap, value, with its padding.
    static func readoutWidth(_ r: MGPlateReadout, type t: MGPlateType, unit u: Double, measure: MGPlateMeasure) -> Double {
        let symbol: Double = measure(r.symbol, .display600, t.value)
        let value: Double = measure(r.value, .mono, t.value)
        let pad: Double = 20 * u
        return (pad + symbol + 14 * u + value + pad).rounded(.up)
    }

    /// The chrome of one frame: title (wrapped), scope chip, plate and readout, in the places of the design v2 layout
    /// table. In landscape and square the chip sits on the title's line when the title fits beside it; otherwise (and
    /// always in portrait) it sits under the title.
    public static func frame(width: Double, height: Double, title: String, scope: MGPlateScope, readout: MGPlateReadout?,
                             measure: MGPlateMeasure = MGSolidPlateLayout.estimate) -> MGSolidPlateFrame {
        let u = MGSolidPlateFrame.unit(width: width, height: height)
        let format = MGSolidPlateFrame.format(width: width, height: height)
        let t = MGSolidPlateFrame.type(format, unit: u)
        let safe = MGSolidPlateFrame.safeArea(width: width, height: height, unit: u)
        let keep: Double = 24 * u + 2 * u
        let chipW: Double = min(safe.width, chipWidth(scope, type: t, unit: u, measure: measure))
        let chipH: Double = (1.85 * t.caption).rounded(.up)
        // Title beside the chip (landscape, square) when it fits on one line there.
        let besideWidth: Double = safe.width - chipW - keep
        let fitsBeside = format != .portrait && measure(title, .display700, t.title) <= besideWidth
        let titleWidth: Double = fitsBeside ? besideWidth : safe.width
        let maxLines = format == .landscape && fitsBeside ? 1 : 2
        let lines = wrap(title, width: titleWidth, maxLines: maxLines, face: .display700, size: t.title, measure: measure)
        let titleW: Double = lines.map { measure($0, .display700, t.title) }.max() ?? 0
        let titleH: Double = Double(max(1, lines.count)) * t.titleLine
        let titleBox = MGAnnotationRect(x: safe.x, y: safe.y, width: min(titleWidth, titleW), height: titleH)
        let chip: MGAnnotationRect
        if fitsBeside {
            let y: Double = (safe.y + (t.titleLine - chipH) / 2).rounded()
            chip = MGAnnotationRect(x: safe.maxX - chipW, y: y, width: chipW, height: chipH)
        } else {
            chip = MGAnnotationRect(x: safe.x, y: (titleBox.maxY + keep).rounded(.up), width: chipW, height: chipH)
        }
        let chipKeepOut = MGAnnotationRect(x: chip.x - keep, y: chip.y - keep, width: chip.width + 2 * keep, height: chip.height + 2 * keep)
        let readoutW: Double = readout.map { min(safe.width, readoutWidth($0, type: t, unit: u, measure: measure)) } ?? 0
        let readoutH: Double = (1.62 * t.value).rounded(.up)
        let plateTop: Double = max(titleBox.maxY + 32 * u, chipKeepOut.maxY).rounded()
        let padding: Double = 40 * u
        var plateBottom: Double = safe.maxY
        var readoutBox: MGAnnotationRect?
        if readout != nil {
            if format != .landscape {
                // Under the picture: the readout sits at the bottom of the safe area, the plate ends 24 u above it
                // (plus the 6 u of the chip's casing and ring).
                let y: Double = safe.maxY - readoutH - 6 * u
                readoutBox = MGAnnotationRect(x: safe.x + 6 * u, y: y, width: readoutW, height: readoutH)
                plateBottom = y - 6 * u - 24 * u
            } else {
                let x: Double = safe.maxX - 32 * u - readoutW
                let y: Double = safe.maxY - 32 * u - readoutH
                readoutBox = MGAnnotationRect(x: x, y: y, width: readoutW, height: readoutH)
            }
        }
        let plate = MGAnnotationRect(x: safe.x, y: plateTop, width: safe.width, height: max(0, plateBottom - plateTop))
        return MGSolidPlateFrame(width: width, height: height, unit: u, format: format, type: t, safe: safe, titleLines: lines,
                                 title: titleBox, chip: chip, chipKeepOut: chipKeepOut, plate: plate, plateRadius: 28 * u,
                                 readout: readoutBox, readoutInPlate: format == .landscape && readoutBox != nil, platePadding: padding)
    }
}

// MARK: Visibility map

/// Which part the camera ray through each cell of a pixel grid meets first: the visible silhouette of every part.
/// Rays follow `MGAnnotationProjection` exactly, so a cell's part is the part drawn at that pixel (opaque parts only,
/// the same set the engine's occlusion test uses).
struct MGPlateVisibility {
    let step: Double
    let origin: MGVec2
    let columns: Int, rows: Int
    /// Index into `parts` per cell, row major; -1 for no part, -2 for unknown (over budget).
    var cells: [Int]
    let parts: [String]
    var rays = 0
    var overBudget = false

    struct Solid { let id: String; let chunks: MGMeshChunks; let inverse: MGTransform; let bounds: MGBounds }
    let solids: [Solid]
    let eye: MGVec3
    let camera: MGSolidCamera
    let width: Double, height: Double
    let stage: MGTransform
    let reach: Double
    var budget: Int

    /// Total triangle and box tests one map may spend before its cells turn unknown.
    static let budget = 400_000_000

    init(document doc: MGSolidDocument, view: MGSolidView, params: MGPoseParameters, camera: MGSolidCamera, width: Double,
         height: Double, region: MGAnnotationRect, step: Double, stage: MGTransform = MGSolidStage.zUpToYUp) {
        let pose = doc.assembly.pose(params)
        var solids: [Solid] = []
        var whole = MGBounds.empty
        for p in doc.assembly.parts {
            let pv = view.part(p.id)
            guard pv.opacity >= 0.5, !pv.hidden else { continue }
            let mesh = pv.cut?.mesh ?? p.mesh
            guard mesh.triangleCount > 0 else { continue }
            let t = pose.world[p.id] ?? .identity
            let b = MGSolidFrames.worldBounds(mesh.bounds, t)
            whole.include(b.min); whole.include(b.max)
            solids.append(Solid(id: p.id, chunks: MGMeshChunks(mesh), inverse: t.inverse, bounds: b))
        }
        self.solids = solids
        self.parts = solids.map(\.id)
        self.camera = camera
        self.width = width; self.height = height
        self.stage = stage
        let eye = stage.inverse.apply(camera.position)
        self.eye = eye
        let centre: MGVec3 = whole.isEmpty ? eye : whole.center
        let size: Double = whole.isEmpty ? 1 : (whole.max - whole.min).length
        reach = 2 * ((centre - eye).length + size) + 1
        budget = MGPlateVisibility.budget
        self.step = step
        origin = MGVec2(region.x, region.y)
        columns = max(1, Int((region.width / step).rounded(.up)))
        rows = max(1, Int((region.height / step).rounded(.up)))
        cells = []
        cells.reserveCapacity(columns * rows)
        for r in 0..<rows {
            for c in 0..<columns {
                let p = MGVec2(origin.x + (Double(c) + 0.5) * step, origin.y + (Double(r) + 0.5) * step)
                let value = cast(p)
                cells.append(value)
            }
        }
    }

    /// The kernel-world direction of the camera ray through pixel `p` (origin top-left).
    func direction(_ p: MGVec2) -> MGVec3? {
        guard width > 0, height > 0 else { return nil }
        let c = camera
        let fwd = (c.targetVector - c.position).normalized
        let right = fwd.cross(c.up).normalized
        let up = right.cross(fwd)
        let f: Double = 1 / tan(c.fieldOfView * .pi / 360)
        let aspect: Double = width / height
        let x: Double = p.x / width * 2 - 1
        let y: Double = 1 - p.y / height * 2
        let d: MGVec3 = fwd + right * (x * aspect / f) + up * (y / f)
        guard d.x.isFinite, d.y.isFinite, d.z.isFinite else { return nil }
        return stage.inverse.applyVector(d).normalized
    }

    /// The part the ray through `p` meets first (index into `parts`), -1 for none, -2 when the budget runs out.
    mutating func cast(_ p: MGVec2) -> Int { hit(p)?.index ?? (overBudget ? -2 : -1) }

    /// The first part the ray through `p` meets and the surface point (kernel world), or nil for none / over budget.
    mutating func hit(_ p: MGVec2) -> (index: Int, point: MGVec3)? {
        guard !overBudget, let d = direction(p) else { return nil }
        rays += 1
        let far: MGVec3 = eye + d * reach
        var best: (index: Int, t: Double)?
        for (k, s) in solids.enumerated() where MGAnnotationOcclusion.segmentHits(eye, far, s.bounds) {
            let a = s.inverse.apply(eye), b = s.inverse.apply(far)
            let r = s.chunks.firstHit(a, b, after: 1e-9, before: best?.t ?? 1, budget: &budget)
            guard r.ok else { overBudget = true; return nil }
            if let t = r.t, t < (best?.t ?? 2) { best = (k, t) }
        }
        guard let b = best else { return nil }
        return (b.index, eye + (far - eye) * b.t)
    }

    /// The cell value at pixel `p` (-1 outside the map).
    func cell(at p: MGVec2) -> Int {
        let c = Int(((p.x - origin.x) / step).rounded(.down))
        let r = Int(((p.y - origin.y) / step).rounded(.down))
        guard c >= 0, r >= 0, c < columns, r < rows else { return -1 }
        return cells[r * columns + c]
    }

    func centre(column c: Int, row r: Int) -> MGVec2 {
        MGVec2(origin.x + (Double(c) + 0.5) * step, origin.y + (Double(r) + 0.5) * step)
    }

    /// True when any cell whose centre lies in `box` holds a part (or is unknown).
    func covered(_ box: MGAnnotationRect) -> Bool {
        let c0 = max(0, Int(((box.x - origin.x) / step - 0.5).rounded(.up)))
        let c1 = min(columns - 1, Int(((box.maxX - origin.x) / step - 0.5).rounded(.down)))
        let r0 = max(0, Int(((box.y - origin.y) / step - 0.5).rounded(.up)))
        let r1 = min(rows - 1, Int(((box.maxY - origin.y) / step - 0.5).rounded(.down)))
        guard c0 <= c1, r0 <= r1 else { return false }
        for r in r0...r1 {
            for c in c0...c1 where cells[r * columns + c] != -1 { return true }
        }
        return false
    }

    /// Rows (top and bottom pixel) the visible subject spans; nil when nothing is visible.
    var verticalExtent: (top: Double, bottom: Double)? {
        var top: Int?, bottom: Int?
        for r in 0..<rows {
            let any = (0..<columns).contains { cells[r * columns + $0] >= 0 }
            if any { top = top ?? r; bottom = r }
        }
        guard let t = top, let b = bottom else { return nil }
        return (origin.y + Double(t) * step, origin.y + Double(b + 1) * step)
    }
}

// MARK: Anchors

extension MGAnnotationRect {
    /// The rectangle moved in by `d` on every side (out for a negative `d`).
    func inset(by d: Double) -> MGAnnotationRect {
        MGAnnotationRect(x: x + d, y: y + d, width: max(0, width - 2 * d), height: max(0, height - 2 * d))
    }
}

/// The anchor search of one composition over its visibility map: usable anchor cells per part, and the exact test.
struct MGPlateAnchors {
    var map: MGPlateVisibility
    /// Radius of the ring that must lie on the part with the anchor (pixels).
    let ring: Double
    var cache: [MGVec2: MGVec3?] = [:]

    init(map: MGPlateVisibility, ring: Double) { self.map = map; self.ring = ring }

    /// The 8 points of the ring around `p`.
    func ringPoints(_ p: MGVec2) -> [MGVec2] {
        (0..<8).map { k in
            let a: Double = Double(k) * .pi / 4
            return MGVec2(p.x + ring * cos(a), p.y + ring * sin(a))
        }
    }

    /// Map cell centres of part `index` whose ring cells are all that part.
    func usable(_ index: Int) -> [MGVec2] {
        var out: [MGVec2] = []
        for r in 0..<map.rows {
            for c in 0..<map.columns where map.cells[r * map.columns + c] == index {
                let p = map.centre(column: c, row: r)
                if ringPoints(p).allSatisfy({ map.cell(at: $0) == index }) { out.append(p) }
            }
        }
        return out
    }

    /// Each label's part: the first candidate with a usable anchor, with its usable anchors and their centroid. Labels
    /// with no usable part are left out (the report counts them).
    func picks(_ specs: [MGPlateLabelSpec]) -> [MGSolidPlateLayout.Placing] {
        var out: [MGSolidPlateLayout.Placing] = []
        for s in specs {
            for id in s.parts {
                guard let k = map.parts.firstIndex(of: id) else { continue }
                let a = usable(k)
                guard !a.isEmpty else { continue }
                let sx: Double = a.reduce(0) { $0 + $1.x }
                let sy: Double = a.reduce(0) { $0 + $1.y }
                let n = Double(a.count)
                out.append((s, id, a, MGVec2(sx / n, sy / n)))
                break
            }
        }
        return out
    }

    /// The exact test of an anchor for a part: the rays through the anchor and through the 8 points of its ring all meet
    /// that part first (the map tested cell centres only). Returns the surface point under the anchor, or nil.
    mutating func exact(_ p: MGVec2, _ part: String) -> MGVec3? {
        if let known = cache[p] { return known }
        let k = map.parts.firstIndex(of: part) ?? -1
        var surface: MGVec3?
        if let h = map.hit(p), h.index == k {
            surface = h.point
            for q in ringPoints(p) {
                if map.hit(q)?.index != k { surface = nil; break }
            }
        }
        cache[p] = surface
        return surface
    }

    /// The first of `ordered` (at most 64 tried) that passes the exact test; nil when none does. There is no fallback:
    /// a label with no passing anchor is not placed, and the report names it.
    mutating func first(_ ordered: [MGVec2], _ part: String) -> MGVec2? {
        for p in ordered.prefix(64) {
            if exact(p, part) != nil { return p }
        }
        return nil
    }

    /// Sets each label's surface point; returns the ids of labels whose anchor fails the exact test.
    mutating func attach(_ labels: inout [MGPlateLabel]) -> [String] {
        var off: [String] = []
        for i in labels.indices {
            if let point = exact(labels[i].anchor, labels[i].part) { labels[i].surface = point } else { off.append(labels[i].id) }
        }
        return off
    }
}

// MARK: Composition

extension MGSolidPlateLayout {
    /// Grid step of the visibility map, in u.
    static let mapStep = 8.0
    /// Radius of the anchor dot and the ring of the leader's casing around it, in u: the whole ring must be on the part.
    public static let dotRadius = 7.0, anchorRing = 12.0
    /// Shares of a label row the portrait and square framing keeps free, tried in order (largest subject first).
    static let rowReserves: [Double] = [0, 0.35, 0.7, 1]

    /// Lays out a plate still of `width` × `height` pixels for the hero view of `doc`: chrome, camera, labels and the
    /// checks. The camera is `MGSolidFraming.clearView` of the hero shot for the subject window inside the plate; in
    /// portrait and square the framing keeps label rows free in steps (`rowReserves`) until every check passes.
    public static func compose(document doc: MGSolidDocument, theme: MGPlateTheme, width: Double, height: Double, title: String,
                               scope: MGPlateScope, readout: MGPlateReadout?, labels specs: [MGPlateLabelSpec],
                               measure: MGPlateMeasure = MGSolidPlateLayout.estimate) -> MGSolidPlateComposition {
        let fr = frame(width: width, height: height, title: title, scope: scope, readout: readout, measure: measure)
        let reserves: [Double] = fr.format == .landscape ? [0] : rowReserves
        var result: MGSolidPlateComposition?
        for r in reserves {
            let c = attempt(doc, fr, theme: theme, title: title, scope: scope, readout: readout, specs: specs, reserve: r, measure: measure)
            if result == nil || c.report.ok { result = c }
            if c.report.ok { break }
        }
        return result!
    }

    /// Height of one label block (its text and detail lines).
    static func blockHeight(_ s: MGPlateLabelSpec, _ t: MGPlateType) -> Double {
        t.labelLine + (s.detail == nil ? 0 : t.captionLine)
    }

    static func blockWidth(_ s: MGPlateLabelSpec, _ t: MGPlateType, _ measure: MGPlateMeasure) -> Double {
        let a: Double = measure(s.text, .display600, t.label)
        let b: Double = s.detail.map { measure($0, .mono, t.caption) } ?? 0
        return max(a, b).rounded(.up)
    }

    /// The camera, view and safe window of one attempt: the hero shot framed by `MGSolidFraming.clearView` for the
    /// subject window (the plate inside its padding, less `reserve` of a label row at the top and bottom in portrait and
    /// square).
    static func framing(_ doc: MGSolidDocument, _ fr: MGSolidPlateFrame, specs: [MGPlateLabelSpec],
                        reserve: Double) -> (camera: MGSolidCamera, view: MGSolidView, window: MGSolidFraming.Window) {
        let u = fr.unit, h = fr.height
        let rowsHeight: Double = specs.map { blockHeight($0, fr.type) }.max() ?? 0
        let rowReserve: Double = fr.format == .landscape ? 0 : reserve * (rowsHeight + 24 * u)
        let top: Double = fr.plate.y + fr.platePadding + rowReserve
        let bottom: Double = fr.plate.maxY - fr.platePadding - rowReserve
        let titleBand: Double = top / h
        let captionBand: Double = (h - bottom) / h
        let shot = MGSolidShot(file: "hero.png", params: doc.defaults, preset: "hero", orbit: 0, highlight: [], margin: 0.8, step: nil,
                               title: nil, caption: nil)
        let clear = MGSolidFraming.clearView(doc, shot: shot, aspect: fr.width / h, titleBand: titleBand, captionBand: captionBand)
        let window = MGSolidFraming.Window(titleBand: titleBand, captionBand: captionBand)
        return (clear.camera, clear.view(doc.view(step: nil)), window)
    }

    static func attempt(_ doc: MGSolidDocument, _ fr: MGSolidPlateFrame, theme: MGPlateTheme, title: String, scope: MGPlateScope,
                        readout: MGPlateReadout?, specs: [MGPlateLabelSpec], reserve: Double,
                        measure: MGPlateMeasure) -> MGSolidPlateComposition {
        let f = framing(doc, fr, specs: specs, reserve: reserve)
        let params = doc.defaults
        let map = MGPlateVisibility(document: doc, view: f.view, params: params, camera: f.camera, width: fr.width, height: fr.height,
                                    region: fr.plate, step: mapStep * fr.unit)
        var search = MGPlateAnchors(map: map, ring: anchorRing * fr.unit)
        let placing: [Placing] = search.picks(specs)
        let inner: MGAnnotationRect = fr.plate.inset(by: fr.platePadding)
        var labels: [MGPlateLabel]
        if fr.format == .landscape {
            labels = columnLabels(placing, fr, inner, measure) { search.first($0, $1) }
        } else {
            labels = rowLabels(placing, fr, inner, measure) { search.first($0, $1) }
        }
        // Labels whose part had candidates but no anchor passing the exact test are named, not guessed.
        let placed = Set(labels.map(\.id))
        let unanchored: [String] = placing.map(\.spec.id).filter { !placed.contains($0) }
        let offPart: [String] = unanchored + search.attach(&labels)
        let report = check(&labels, fr, search.map, doc: doc, view: f.view, camera: f.camera, params: params, requested: specs.count,
                           offPart: offPart)
        return MGSolidPlateComposition(frame: fr, theme: theme, title: title, scope: scope, readout: readout, view: f.view, params: params,
                                       camera: f.camera, window: f.window, labels: labels, report: report)
    }

    /// The checks of a placed composition; also marks the labels that cover the subject as plated.
    static func check(_ labels: inout [MGPlateLabel], _ fr: MGSolidPlateFrame, _ map: MGPlateVisibility, doc: MGSolidDocument,
                      view: MGSolidView, camera: MGSolidCamera, params: MGPoseParameters, requested: Int,
                      offPart: [String]) -> MGSolidPlateReport {
        let u = fr.unit, t = fr.type
        let pose = doc.assembly.pose(params)
        let eye = MGSolidStage.zUpToYUp.inverse.apply(camera.position)
        let hidden = MGAnnotationOcclusion.test(labels.map(\.surface), eye: eye, document: doc, view: view, pose: pose)
        var occluded: [String] = []
        for (l, h) in zip(labels, hidden) where h != false { occluded.append(l.id) }
        // Labels over the subject get a plate (and fail the check).
        for i in labels.indices { labels[i].plated = map.covered(labels[i].box.inset(by: -12 * u)) }
        var readoutOverlaps = false
        if fr.readoutInPlate, let r = fr.readout { readoutOverlaps = map.covered(r.inset(by: -12 * u)) }
        var obstacles: [MGAnnotationRect] = [fr.chip]
        if let r = fr.readout { obstacles.append(r) }
        // Keep-out and safe area: labels, plate, title and readout (and the chip itself for the safe area).
        var elements: [MGAnnotationRect] = labels.map(\.box) + [fr.plate, fr.title]
        if let r = fr.readout { elements.append(r) }
        let keepOutHits: Int = elements.filter { $0.intersects(fr.chipKeepOut) }.count
        let grownSafe: MGAnnotationRect = fr.safe.inset(by: -0.5)
        let outside: Int = (elements + [fr.chip]).filter { !grownSafe.contains($0) }.count
        let occupancy: Double = map.verticalExtent.map { ($0.bottom - $0.top) / max(1, fr.plate.height) } ?? 0
        let smallest: Double = min(t.caption, t.label, t.value, t.title)
        return MGSolidPlateReport(requested: requested, placed: labels.count, offPart: offPart, occluded: occluded,
                                  crossings: leaderCrossings(labels), leaderHits: leaderObstacleHits(labels, obstacles: obstacles),
                                  overlaps: labelOverlaps(labels, gap: 12 * u), plated: labels.filter(\.plated).map(\.id),
                                  readoutOverlaps: readoutOverlaps, occupancy: occupancy, keepOutHits: keepOutHits,
                                  outsideSafe: outside, smallestText: smallest, floor: t.floor, rays: map.rays,
                                  overBudget: map.overBudget)
    }

    /// Pairs of labels whose text blocks come closer than `gap`.
    public static func labelOverlaps(_ labels: [MGPlateLabel], gap: Double) -> Int {
        var n = 0
        for i in labels.indices {
            for j in labels.indices where j > i && labels[i].box.intersects(labels[j].box, gap: gap) { n += 1 }
        }
        return n
    }

    typealias Placing = (spec: MGPlateLabelSpec, part: String, anchors: [MGVec2], centroid: MGVec2)

    /// Landscape: labels in a column on each side of the plate, each column in the vertical order of its
    /// anchors (so leaders keep the anchors' order and do not cross), with one horizontal run into the text.
    static func columnLabels(_ picks: [Placing], _ fr: MGSolidPlateFrame, _ inner: MGAnnotationRect,
                             _ measure: MGPlateMeasure, _ first: ([MGVec2], String) -> MGVec2?) -> [MGPlateLabel] {
        let byX = picks.sorted { $0.centroid.x < $1.centroid.x || ($0.centroid.x == $1.centroid.x && $0.spec.id < $1.spec.id) }
        let leftCount = (byX.count + 1) / 2
        let left = column(.right, Array(byX.prefix(leftCount)), fr, inner, measure, first)
        let right = column(.left, Array(byX.dropFirst(leftCount)), fr, inner, measure, first)
        return left + right
    }

    /// The anchor of a column label: the usable point nearest the column (outermost), ties to the part's middle height.
    static func columnAnchor(_ g: Placing, _ side: MGPlateLabel.Align, _ first: ([MGVec2], String) -> MGVec2?) -> MGVec2? {
        let sorted = g.anchors.sorted { a, b in
            let da: Double = side == .right ? a.x : -a.x
            let db: Double = side == .right ? b.x : -b.x
            if da != db { return da < db }
            let ya: Double = abs(a.y - g.centroid.y)
            let yb: Double = abs(b.y - g.centroid.y)
            return ya != yb ? ya < yb : a.y < b.y
        }
        return first(sorted, g.part)
    }

    /// Tops of blocks of `heights` near `wanted`, in order, at least `gap` apart, inside `minY ... maxY`.
    static func stack(_ wanted: [Double], heights: [Double], gap: Double, minY: Double, maxY: Double) -> [Double] {
        var ys = wanted
        for j in ys.indices {
            let low: Double = j == 0 ? minY : ys[j - 1] + heights[j - 1] + gap
            ys[j] = max(ys[j], low)
        }
        for j in ys.indices.reversed() {
            let high: Double = j == ys.count - 1 ? maxY - heights[j] : ys[j + 1] - gap - heights[j]
            ys[j] = min(ys[j], high)
        }
        return ys
    }

    /// One column. `side` is the text alignment: `.right` for the left column (text ends at its inner edge), `.left`
    /// for the right column.
    static func column(_ side: MGPlateLabel.Align, _ all: [Placing], _ fr: MGSolidPlateFrame, _ inner: MGAnnotationRect,
                       _ measure: MGPlateMeasure, _ first: ([MGVec2], String) -> MGVec2?) -> [MGPlateLabel] {
        // Only labels with a passing anchor are placed.
        var found: [(Placing, MGVec2)] = []
        for g in all {
            if let a = columnAnchor(g, side, first) { found.append((g, a)) }
        }
        guard !found.isEmpty else { return [] }
        let group: [Placing] = found.map { $0.0 }
        let chosen: [MGVec2] = found.map { $0.1 }
        let u = fr.unit, t = fr.type
        let widths: [Double] = group.map { blockWidth($0.spec, t, measure) }
        let columnWidth: Double = widths.max() ?? 0
        let edge: Double = side == .right ? inner.x + columnWidth : inner.maxX - columnWidth
        let order: [Int] = group.indices.sorted { chosen[$0].y < chosen[$1].y || (chosen[$0].y == chosen[$1].y && $0 < $1) }
        // Text blocks level with their anchors where possible, 24 u apart, inside the plate padding (and above the
        // readout on the readout's side).
        let heights: [Double] = order.map { blockHeight(group[$0].spec, t) }
        var floorY: Double = inner.maxY
        if side == .left, fr.readoutInPlate, let r = fr.readout { floorY = min(floorY, r.y - 24 * u) }
        let wanted: [Double] = order.map { chosen[$0].y - t.labelLine / 2 }
        let ys = stack(wanted, heights: heights, gap: 24 * u, minY: inner.y, maxY: floorY)
        var out: [MGPlateLabel] = []
        for (j, i) in order.enumerated() {
            let g = group[i]
            let x: Double = side == .right ? edge - widths[i] : edge
            let box = MGAnnotationRect(x: x, y: ys[j], width: widths[i], height: heights[j])
            let lineY: Double = box.y + t.labelLine / 2
            let endX: Double = side == .right ? edge + 16 * u : edge - 16 * u
            let a = chosen[i]
            let run: Double = 48 * u
            let elbowX: Double = side == .right ? min(a.x, endX + run) : max(a.x, endX - run)
            var leader: [MGVec2] = [a]
            if abs(a.y - lineY) > 0.5, abs(elbowX - endX) > 0.5 { leader.append(MGVec2(elbowX, lineY)) }
            leader.append(MGVec2(endX, lineY))
            out.append(MGPlateLabel(id: g.spec.id, part: g.part, text: g.spec.text, detail: g.spec.detail, box: box, align: side,
                                    anchor: a, surface: MGVec3(0, 0, 0), leader: leader, plated: false))
        }
        return out
    }

    /// Portrait and square: labels in a row at the top and a row at the bottom of the plate, left and right; a vertical
    /// run from the text to the anchor's height, then a horizontal run to the anchor.
    static func rowLabels(_ picks: [Placing], _ fr: MGSolidPlateFrame, _ inner: MGAnnotationRect,
                          _ measure: MGPlateMeasure, _ first: ([MGVec2], String) -> MGVec2?) -> [MGPlateLabel] {
        let byY = picks.sorted { $0.centroid.y < $1.centroid.y || ($0.centroid.y == $1.centroid.y && $0.spec.id < $1.spec.id) }
        let topCount = (byY.count + 1) / 2
        var out: [MGPlateLabel] = []
        for (isTop, row) in [(true, Array(byY.prefix(topCount))), (false, Array(byY.dropFirst(topCount)))] {
            let ordered = row.sorted { $0.centroid.x < $1.centroid.x || ($0.centroid.x == $1.centroid.x && $0.spec.id < $1.spec.id) }
            for (j, g) in ordered.enumerated() {
                let mid: Double = inner.x + inner.width / 2
                let left: Bool = ordered.count == 1 ? g.centroid.x < mid : j < (ordered.count + 1) / 2
                if let l = rowLabel(g, top: isTop, left: left, fr, inner, measure, first) { out.append(l) }
            }
        }
        return out
    }

    static func rowLabel(_ g: Placing, top isTop: Bool, left: Bool, _ fr: MGSolidPlateFrame, _ inner: MGAnnotationRect,
                         _ measure: MGPlateMeasure, _ first: ([MGVec2], String) -> MGVec2?) -> MGPlateLabel? {
        let u = fr.unit, t = fr.type
        let width: Double = blockWidth(g.spec, t, measure)
        let height: Double = blockHeight(g.spec, t)
        let x: Double = left ? inner.x : inner.maxX - width
        let y: Double = isTop ? inner.y : inner.maxY - height
        let box = MGAnnotationRect(x: x, y: y, width: width, height: height)
        // The vertical run starts 32 u in from the block's outer edge, 12 u off the text.
        let runX: Double = left ? box.x + 32 * u : box.maxX - 32 * u
        let startY: Double = isTop ? box.maxY + 12 * u : box.y - 12 * u
        // The anchor: usable, at least 24 u beyond the text's end, with the shortest leader; ties to the top, then left.
        let clearance: Double = 24 * u
        let beyond: [MGVec2] = g.anchors.filter { isTop ? $0.y >= startY + clearance : $0.y <= startY - clearance }
        let pool: [MGVec2] = beyond.isEmpty ? g.anchors : beyond
        let sorted = pool.sorted { p, q in
            let lp: Double = abs(p.y - startY) + abs(p.x - runX)
            let lq: Double = abs(q.y - startY) + abs(q.x - runX)
            if lp != lq { return lp < lq }
            return p.y != q.y ? p.y < q.y : p.x < q.x
        }
        guard let a = first(sorted, g.part) else { return nil }
        var leader: [MGVec2] = [a]
        if abs(a.x - runX) > 0.5 { leader.append(MGVec2(runX, a.y)) }
        leader.append(MGVec2(runX, startY))
        return MGPlateLabel(id: g.spec.id, part: g.part, text: g.spec.text, detail: g.spec.detail, box: box, align: left ? .left : .right,
                            anchor: a, surface: MGVec3(0, 0, 0), leader: leader, plated: false)
    }

    /// Proper crossings and touches between the leaders of different labels.
    public static func leaderCrossings(_ labels: [MGPlateLabel]) -> Int {
        var n = 0
        for i in labels.indices {
            for j in labels.indices where j > i {
                var hit = false
                for a in segments(labels[i].leader) {
                    for b in segments(labels[j].leader) where segmentsMeet(a.0, a.1, b.0, b.1) { hit = true }
                }
                if hit { n += 1 }
            }
        }
        return n
    }

    /// Leaders that pass through another label's text block or through an obstacle (scope chip, readout).
    public static func leaderObstacleHits(_ labels: [MGPlateLabel], obstacles: [MGAnnotationRect]) -> Int {
        var n = 0
        for (i, l) in labels.enumerated() {
            let boxes: [MGAnnotationRect] = labels.enumerated().filter { $0.offset != i }.map(\.element.box) + obstacles
            if segments(l.leader).contains(where: { s in boxes.contains { segmentMeetsRect(s.0, s.1, $0) } }) { n += 1 }
        }
        return n
    }

    static func segments(_ p: [MGVec2]) -> [(MGVec2, MGVec2)] {
        guard p.count > 1 else { return [] }
        return (1..<p.count).map { (p[$0 - 1], p[$0]) }
    }

    /// True when segments ab and cd share a point (crossing, touching or overlapping).
    static func segmentsMeet(_ a: MGVec2, _ b: MGVec2, _ c: MGVec2, _ d: MGVec2) -> Bool {
        func orient(_ p: MGVec2, _ q: MGVec2, _ r: MGVec2) -> Double { (q - p).cross(r - p) }
        func on(_ p: MGVec2, _ q: MGVec2, _ r: MGVec2) -> Bool {
            min(p.x, q.x) - 1e-9 <= r.x && r.x <= max(p.x, q.x) + 1e-9 && min(p.y, q.y) - 1e-9 <= r.y && r.y <= max(p.y, q.y) + 1e-9
        }
        let d1 = orient(c, d, a), d2 = orient(c, d, b), d3 = orient(a, b, c), d4 = orient(a, b, d)
        if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return true }
        if d1 == 0 && on(c, d, a) { return true }
        if d2 == 0 && on(c, d, b) { return true }
        if d3 == 0 && on(a, b, c) { return true }
        if d4 == 0 && on(a, b, d) { return true }
        return false
    }

    /// True when segment ab meets the rectangle (its edges or interior).
    static func segmentMeetsRect(_ a: MGVec2, _ b: MGVec2, _ r: MGAnnotationRect) -> Bool {
        func inside(_ p: MGVec2) -> Bool { p.x >= r.x && p.x <= r.maxX && p.y >= r.y && p.y <= r.maxY }
        if inside(a) || inside(b) { return true }
        let c = [MGVec2(r.x, r.y), MGVec2(r.maxX, r.y), MGVec2(r.maxX, r.maxY), MGVec2(r.x, r.maxY)]
        for k in 0..<4 where segmentsMeet(a, b, c[k], c[(k + 1) % 4]) { return true }
        return false
    }
}
