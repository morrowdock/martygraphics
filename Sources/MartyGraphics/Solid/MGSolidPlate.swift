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
    /// The hero readout chip: inside the plate in landscape, on the scope chip's row (right-aligned) in square when it
    /// fits there, else under the plate as in portrait.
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
    /// How far the anchor is from its part's silhouette edge or from contact with another part (pixels), and that
    /// distance as a share of the deepest visible point of the part.
    public var depth: Double = 0
    public var depthShare: Double = 0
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
    /// Pairs of labels whose leaders run side by side closer than `MGSolidPlateLayout.parallelGap`.
    public var closeRuns = 0
    /// Pairs of labels whose leaders have runs on one line (`collinearGap`), which read as one broken line.
    public var collinearRuns = 0
    /// Leaders closer than `dotClearance` to another label's anchor dot.
    public var dotClearanceHits = 0
    /// Labels whose anchor is under `minimumDepthShare` of its part's deepest point: on an edge or a mesh contact.
    public var shallowAnchors: [String] = []
    /// Leader runs that are nearly but not exactly level (more than 1 px off level, less than 10 degrees): they read as
    /// a crooked horizontal line. A deliberate elbow's diagonal is steeper.
    public var unlevelRuns = 0
    /// The occupancy this format must reach (`minimumOccupancy`, or `minimumSquareOccupancy` in 1:1).
    public var occupancyFloor = MGSolidPlateReport.minimumOccupancy

    /// Smallest share of the plate height the subject must fill (design v2 layout, "3D").
    public static let minimumOccupancy = 0.55
    /// 1:1 floor: with the readout on the chip row the square plate has room to hold the subject this large.
    public static let minimumSquareOccupancy = 0.60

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
        if occupancy < occupancyFloor { out.append("subject fills \(occupancy) of the plate height (floor \(occupancyFloor))") }
        if unlevelRuns > 0 { out.append("\(unlevelRuns) leader run(s) nearly but not exactly level") }
        if keepOutHits > 0 { out.append("\(keepOutHits) element(s) inside the scope chip keep-out") }
        if outsideSafe > 0 { out.append("\(outsideSafe) element(s) outside the safe area") }
        if smallestText < floor { out.append("text at \(smallestText) px, under the \(floor) px floor") }
        if closeRuns > 0 { out.append("\(closeRuns) pair(s) of leaders running closer than 48 u") }
        if collinearRuns > 0 { out.append("\(collinearRuns) pair(s) of leaders on one line") }
        if dotClearanceHits > 0 { out.append("\(dotClearanceHits) leader(s) within 24 u of another label's dot") }
        if !shallowAnchors.isEmpty { out.append("anchors on an edge or contact: " + shallowAnchors.joined(separator: ", ")) }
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
        var plateTop: Double = max(titleBox.maxY + 32 * u, chipKeepOut.maxY).rounded()
        let padding: Double = 40 * u
        var plateBottom: Double = safe.maxY
        var readoutBox: MGAnnotationRect?
        // Square: the readout shares the scope chip's row, right-aligned (as in landscape), when it fits outside the
        // chip's keep-out; the plate then runs to the bottom of the safe area.
        let ringOut: Double = 6 * u
        let besideChip: Bool = format == .square && !fitsBeside && readout != nil
            && safe.maxX - ringOut - readoutW >= chipKeepOut.maxX + ringOut
        if readout != nil {
            if besideChip {
                let y: Double = (chip.y + (chip.height - readoutH) / 2).rounded()
                let box = MGAnnotationRect(x: safe.maxX - ringOut - readoutW, y: y, width: readoutW, height: readoutH)
                readoutBox = box
                plateTop = max(plateTop, (box.maxY + ringOut + 24 * u).rounded(.up))
            } else if format != .landscape {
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
    /// Per cell, the distance to the nearest cell that shows something else (`depths`).
    var depth: [Double] = []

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
        depth = MGPlateVisibility.depths(cells, columns: columns, rows: rows, step: step)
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

extension MGPlateVisibility {
    /// Per cell, the distance in pixels to the nearest cell that shows something else (another part, the backdrop, or
    /// the edge of the map): how far a point is from its part's silhouette edge and from contact with other parts. A
    /// two-pass 3-4 chamfer transform (within 8 % of the Euclidean distance).
    static func depths(_ cells: [Int], columns: Int, rows: Int, step: Double) -> [Double] {
        let far = Int.max / 4
        var d = [Int](repeating: far, count: cells.count)
        func value(_ c: Int, _ r: Int) -> Int? { c >= 0 && r >= 0 && c < columns && r < rows ? cells[r * columns + c] : nil }
        // Seeds: cells next to a different value (or the map edge) are one step from a boundary.
        for r in 0..<rows {
            for c in 0..<columns {
                let v = cells[r * columns + c]
                let edge = [(c - 1, r), (c + 1, r), (c, r - 1), (c, r + 1)].contains { value($0.0, $0.1) != v }
                if edge { d[r * columns + c] = 3 }
            }
        }
        func relax(_ c: Int, _ r: Int, _ dc: Int, _ dr: Int, _ cost: Int) {
            let nc = c + dc, nr = r + dr
            guard nc >= 0, nr >= 0, nc < columns, nr < rows, cells[nr * columns + nc] == cells[r * columns + c] else { return }
            let candidate = d[nr * columns + nc] + cost
            if candidate < d[r * columns + c] { d[r * columns + c] = candidate }
        }
        for r in 0..<rows {
            for c in 0..<columns {
                relax(c, r, -1, 0, 3); relax(c, r, 0, -1, 3); relax(c, r, -1, -1, 4); relax(c, r, 1, -1, 4)
            }
        }
        for r in (0..<rows).reversed() {
            for c in (0..<columns).reversed() {
                relax(c, r, 1, 0, 3); relax(c, r, 0, 1, 3); relax(c, r, 1, 1, 4); relax(c, r, -1, 1, 4)
            }
        }
        return d.map { Double($0) / 3 * step }
    }

    /// The depth at pixel `p` (0 outside the map).
    func depth(at p: MGVec2) -> Double {
        let c = Int(((p.x - origin.x) / step).rounded(.down))
        let r = Int(((p.y - origin.y) / step).rounded(.down))
        guard c >= 0, r >= 0, c < columns, r < rows, depth.count == cells.count else { return 0 }
        return depth[r * columns + c]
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

// MARK: Routing

/// Places labels one at a time against the labels already placed. Each label tries its anchors (deepest first: away from
/// the part's silhouette edge and from contact with other parts) and its leader variants (staggered elbow columns or
/// trunks), and takes the first with no conflict (`MGSolidPlateLayout.conflicts`), else the one with the fewest.
struct MGPlateRouter {
    var search: MGPlateAnchors
    let fr: MGSolidPlateFrame
    let inner: MGAnnotationRect
    /// Text block widths by label id.
    let widths: [String: Double]
    /// Chrome a leader must not cross: the scope chip and the readout.
    let obstacles: [MGAnnotationRect]
    var placed: [MGPlateLabel] = []

    /// Anchors tried per label (each costs one exact test).
    static let anchorTries = 24

    init(search: MGPlateAnchors, fr: MGSolidPlateFrame, inner: MGAnnotationRect, widths: [String: Double], obstacles: [MGAnnotationRect]) {
        self.search = search; self.fr = fr; self.inner = inner; self.widths = widths; self.obstacles = obstacles
    }

    /// The deepest visible point of a part's usable anchors (pixels).
    func maxDepth(_ g: MGSolidPlateLayout.Placing) -> Double {
        g.anchors.map { search.map.depth(at: $0) }.max() ?? 0
    }

    /// Anchors in order of preference: the deep band (at least `deepShare` of the part's deepest point) by depth, then
    /// the rest by depth; ties to the routing preference `prefer`.
    func ranked(_ anchors: [MGVec2], _ deepest: Double, _ prefer: (MGVec2, MGVec2) -> Bool) -> [MGVec2] {
        let floor: Double = MGSolidPlateLayout.deepShare * deepest
        return anchors.sorted { a, b in
            let da: Double = search.map.depth(at: a), db: Double = search.map.depth(at: b)
            let ia = da >= floor, ib = db >= floor
            if ia != ib { return ia }
            if da != db { return da > db }
            return prefer(a, b)
        }
    }

    /// The anchors of `ranked` that pass the exact test, at most `anchorTries` tested.
    mutating func passing(_ ranked: [MGVec2], _ part: String) -> [MGVec2] {
        var out: [MGVec2] = []
        for p in ranked.prefix(MGPlateRouter.anchorTries) where search.exact(p, part) != nil { out.append(p) }
        return out
    }

    func label(_ g: MGSolidPlateLayout.Placing, box: MGAnnotationRect, align: MGPlateLabel.Align, anchor: MGVec2, leader: [MGVec2],
               deepest: Double) -> MGPlateLabel {
        let d: Double = search.map.depth(at: anchor)
        let share: Double = deepest > 0 ? d / deepest : 0
        return MGPlateLabel(id: g.spec.id, part: g.part, text: g.spec.text, detail: g.spec.detail, box: box, align: align,
                            anchor: anchor, surface: MGVec3(0, 0, 0), leader: leader, plated: false, depth: d, depthShare: share)
    }

    /// The candidate with the fewest conflicts against the placed labels (the first with none wins).
    func best(_ candidates: [MGPlateLabel]) -> MGPlateLabel? {
        var winner: (label: MGPlateLabel, n: Int)?
        for c in candidates {
            let n = MGSolidPlateLayout.conflicts(c, against: placed, obstacles: obstacles, unit: fr.unit)
            if winner == nil || n < winner!.n { winner = (c, n) }
            if n == 0 { break }
        }
        return winner?.label
    }

    // Landscape: a column on each side of the plate.

    mutating func columns(_ picks: [MGSolidPlateLayout.Placing]) {
        let byX = picks.sorted { $0.centroid.x < $1.centroid.x || ($0.centroid.x == $1.centroid.x && $0.spec.id < $1.spec.id) }
        let leftCount = (byX.count + 1) / 2
        column(.right, Array(byX.prefix(leftCount)))
        column(.left, Array(byX.dropFirst(leftCount)))
    }

    /// One column. `side` is the text alignment: `.right` for the left column (text ends at its inner edge), `.left` for
    /// the right column. Labels go top to bottom in the order of their preferred anchors, each level with its anchor
    /// where the column allows, 24 u apart.
    mutating func column(_ side: MGPlateLabel.Align, _ group: [MGSolidPlateLayout.Placing]) {
        let u = fr.unit, t = fr.type
        // Outermost first among equally deep anchors: the shortest run to the column.
        let prefer: (MGVec2, MGVec2) -> Bool = { a, b in side == .right ? a.x < b.x : a.x > b.x }
        var members: [(g: MGSolidPlateLayout.Placing, anchors: [MGVec2], deepest: Double)] = []
        for g in group {
            let deepest = maxDepth(g)
            let a = passing(ranked(g.anchors, deepest, prefer), g.part)
            if !a.isEmpty { members.append((g, a, deepest)) }
        }
        guard !members.isEmpty else { return }
        members.sort { $0.anchors[0].y < $1.anchors[0].y || ($0.anchors[0].y == $1.anchors[0].y && $0.g.spec.id < $1.g.spec.id) }
        let columnWidth: Double = members.map { widths[$0.g.spec.id] ?? 0 }.max() ?? 0
        let edge: Double = side == .right ? inner.x + columnWidth : inner.maxX - columnWidth
        var floorY: Double = inner.maxY
        if side == .left, fr.readoutInPlate, let r = fr.readout { floorY = min(floorY, r.y - 24 * u) }
        let heights: [Double] = members.map { MGSolidPlateLayout.blockHeight($0.g.spec, t) }
        let gap: Double = 24 * u
        var low: Double = inner.y
        for (k, m) in members.enumerated() {
            let rest: Double = heights[(k + 1)...].reduce(0) { $0 + $1 + gap }
            let high: Double = floorY - rest - heights[k]
            let width: Double = widths[m.g.spec.id] ?? 0
            let x: Double = side == .right ? edge - width : edge
            let endX: Double = side == .right ? edge + 16 * u : edge - 16 * u
            var candidates: [MGPlateLabel] = []
            for a in m.anchors {
                let y: Double = min(max(a.y - t.labelLine / 2, low), max(low, high))
                let box = MGAnnotationRect(x: x, y: y, width: width, height: heights[k])
                let lineY: Double = y + t.labelLine / 2
                for run in MGSolidPlateLayout.runs {
                    let reach: Double = run * u
                    let elbowX: Double = side == .right ? min(a.x, endX + reach) : max(a.x, endX - reach)
                    var leader: [MGVec2] = [a]
                    if abs(a.y - lineY) > 0.5, abs(elbowX - endX) > 0.5 { leader.append(MGVec2(elbowX, lineY)) }
                    leader.append(MGVec2(endX, lineY))
                    candidates.append(label(m.g, box: box, align: side, anchor: a, leader: leader, deepest: m.deepest))
                }
            }
            guard let chosen = best(candidates) else { continue }
            placed.append(chosen)
            low = chosen.box.maxY + gap
        }
    }

    // Portrait and square: a row at the top and a row at the bottom of the plate.

    /// The corner of each row label: the upper half of the parts (by visible centroid) in the top row, the rest in the
    /// bottom row; in each row, left to right by centroid.
    func rowSlots(_ picks: [MGSolidPlateLayout.Placing]) -> [(g: MGSolidPlateLayout.Placing, top: Bool, left: Bool)] {
        let byY = picks.sorted { $0.centroid.y < $1.centroid.y || ($0.centroid.y == $1.centroid.y && $0.spec.id < $1.spec.id) }
        let topCount = (byY.count + 1) / 2
        var out: [(g: MGSolidPlateLayout.Placing, top: Bool, left: Bool)] = []
        for (isTop, row) in [(true, Array(byY.prefix(topCount))), (false, Array(byY.dropFirst(topCount)))] {
            let ordered = row.sorted { $0.centroid.x < $1.centroid.x || ($0.centroid.x == $1.centroid.x && $0.spec.id < $1.spec.id) }
            for (j, g) in ordered.enumerated() {
                let mid: Double = inner.x + inner.width / 2
                let left: Bool = ordered.count == 1 ? g.centroid.x < mid : j < (ordered.count + 1) / 2
                out.append((g, isTop, left))
            }
        }
        return out
    }

    /// Row labels placed in `order` (indices into `rowSlots`): a label placed earlier constrains the ones after it.
    mutating func rows(_ picks: [MGSolidPlateLayout.Placing], order: [Int]? = nil) {
        let slots = rowSlots(picks)
        for k in order ?? Array(slots.indices) {
            rowLabel(slots[k].g, top: slots[k].top, left: slots[k].left)
        }
    }

    /// Conflicts of the placed labels, each against the ones placed before it, plus 100 per label left out.
    func conflictScore(expected: Int) -> Int {
        var n = 100 * (expected - placed.count)
        for i in placed.indices {
            n += MGSolidPlateLayout.conflicts(placed[i], against: Array(placed[..<i]), obstacles: obstacles, unit: fr.unit)
        }
        return n
    }

    /// A row label: the text in its corner, a vertical trunk from under (or over) the text to the anchor's height, then a
    /// horizontal run to the anchor. Trunks step inward in 24 u columns so they never line up with another label's.
    mutating func rowLabel(_ g: MGSolidPlateLayout.Placing, top isTop: Bool, left: Bool) {
        let u = fr.unit, t = fr.type
        let width: Double = widths[g.spec.id] ?? 0
        let height: Double = MGSolidPlateLayout.blockHeight(g.spec, t)
        let x: Double = left ? inner.x : inner.maxX - width
        let y: Double = isTop ? inner.y : inner.maxY - height
        let box = MGAnnotationRect(x: x, y: y, width: width, height: height)
        let startY: Double = isTop ? box.maxY + 12 * u : box.y - 12 * u
        let clearance: Double = 24 * u
        let beyond: [MGVec2] = g.anchors.filter { isTop ? $0.y >= startY + clearance : $0.y <= startY - clearance }
        let pool: [MGVec2] = beyond.isEmpty ? g.anchors : beyond
        let deepest = maxDepth(g)
        let near: (MGVec2, MGVec2) -> Bool = { a, b in abs(a.y - startY) < abs(b.y - startY) }
        let anchors = passing(ranked(pool, deepest, near), g.part)
        guard !anchors.isEmpty else { return }
        // Trunk columns from 32 u in from the block's outer edge, every 24 u, while they stay under the text.
        var offsets: [Double] = []
        var off: Double = 32 * u
        while off <= max(32 * u, width - 16 * u) { offsets.append(off); off += 24 * u }
        var candidates: [MGPlateLabel] = []
        for a in anchors {
            for o in offsets {
                let runX: Double = left ? box.x + o : box.maxX - o
                var leader: [MGVec2] = [a]
                if abs(a.x - runX) > 0.5 { leader.append(MGVec2(runX, a.y)) }
                leader.append(MGVec2(runX, startY))
                candidates.append(label(g, box: box, align: left ? .left : .right, anchor: a, leader: leader, deepest: deepest))
            }
        }
        if let chosen = best(candidates) { placed.append(chosen) }
    }
}

// MARK: Composition

extension MGSolidPlateLayout {
    /// Grid step of the visibility map, in u.
    static let mapStep = 8.0
    /// Radius of the anchor dot and the ring of the leader's casing around it, in u: the whole ring must be on the part.
    public static let dotRadius = 7.0, anchorRing = 12.0
    /// Shares of a label row the portrait and square framing keeps free, tried in order (largest subject first).
    static let rowReserves: [Double] = [0, 0.15, 0.25, 0.35, 0.45, 0.55, 0.7, 1]
    /// Leader spacing rules, in u: parallel runs of different leaders at least `parallelGap` apart where they overlap;
    /// runs on one line (closer than `collinearGap`) only when they overlap, which the parallel rule then refuses; every
    /// leader at least `dotClearance` from the edge of another label's dot.
    public static let parallelGap = 48.0, collinearGap = 24.0, dotClearance = 24.0
    /// The deep band of a part's anchors: at least this share of its deepest visible point. The report refuses an anchor
    /// under `minimumDepthShare` (an edge or a mesh contact).
    public static let deepShare = 0.6, minimumDepthShare = 0.5
    /// Elbow distances from the text (u) a column leader tries, so elbows of one column stagger.
    static let runs: [Double] = [48, 72, 96, 120, 144, 168]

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
            if c.report.ok { result = c; break }
            // None passes yet: keep the attempt with the fewest failed checks (the first on a tie).
            if result == nil || c.report.failures.count < result!.report.failures.count { result = c }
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
        let search = MGPlateAnchors(map: map, ring: anchorRing * fr.unit)
        let placing: [Placing] = search.picks(specs)
        var widths: [String: Double] = [:]
        for s in specs { widths[s.id] = blockWidth(s, fr.type, measure) }
        var obstacles: [MGAnnotationRect] = [fr.chip]
        if let r = fr.readout { obstacles.append(r) }
        let inner: MGAnnotationRect = fr.plate.inset(by: fr.platePadding)
        var router = MGPlateRouter(search: search, fr: fr, inner: inner, widths: widths, obstacles: obstacles)
        if fr.format == .landscape {
            router.columns(placing)
        } else {
            router = bestRowOrder(router, placing)
        }
        var labels: [MGPlateLabel] = router.placed
        var anchors = router.search
        // Labels whose part had candidates but no anchor passing the exact test are named, not guessed.
        let placed = Set(labels.map(\.id))
        let unanchored: [String] = placing.map(\.spec.id).filter { !placed.contains($0) }
        let offPart: [String] = unanchored + anchors.attach(&labels)
        let report = check(&labels, fr, anchors.map, doc: doc, view: f.view, camera: f.camera, params: params, requested: specs.count,
                           offPart: offPart, obstacles: obstacles)
        return MGSolidPlateComposition(frame: fr, theme: theme, title: title, scope: scope, readout: readout, view: f.view, params: params,
                                       camera: f.camera, window: f.window, labels: labels, report: report)
    }

    /// Row labels routed in each placement order (at most `maxOrders`), keeping the first order with no conflict, else the
    /// one with the fewest. The exact-test cache carries from one order to the next.
    static func bestRowOrder(_ start: MGPlateRouter, _ placing: [Placing]) -> MGPlateRouter {
        var search = start.search
        var best: (router: MGPlateRouter, score: Int)?
        for order in permutations(placing.count).prefix(maxOrders) {
            var router = start
            router.search = search
            router.rows(placing, order: order)
            search = router.search
            let score = router.conflictScore(expected: placing.count)
            if best == nil || score < best!.score { best = (router, score) }
            if score == 0 { break }
        }
        guard var chosen = best?.router else { return start }
        chosen.search = search
        return chosen
    }

    /// Placement orders a row layout tries.
    static let maxOrders = 24

    /// The permutations of `0..<n` in lexicographic order.
    static func permutations(_ n: Int) -> [[Int]] {
        guard n > 0 else { return [[]] }
        var out: [[Int]] = []
        var a = Array(0..<n)
        while true {
            out.append(a)
            if out.count >= maxOrders { return out }
            guard let i = (0..<(n - 1)).last(where: { a[$0] < a[$0 + 1] }) else { return out }
            let j = (i + 1..<n).last { a[$0] > a[i] }!
            a.swapAt(i, j)
            a[(i + 1)...].reverse()
        }
    }

    /// The checks of a placed composition; also marks the labels that cover the subject as plated.
    static func check(_ labels: inout [MGPlateLabel], _ fr: MGSolidPlateFrame, _ map: MGPlateVisibility, doc: MGSolidDocument,
                      view: MGSolidView, camera: MGSolidCamera, params: MGPoseParameters, requested: Int,
                      offPart: [String], obstacles: [MGAnnotationRect]) -> MGSolidPlateReport {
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
        // Keep-out and safe area: labels, plate, title and readout (and the chip itself for the safe area).
        var elements: [MGAnnotationRect] = labels.map(\.box) + [fr.plate, fr.title]
        if let r = fr.readout { elements.append(r) }
        let keepOutHits: Int = elements.filter { $0.intersects(fr.chipKeepOut) }.count
        let grownSafe: MGAnnotationRect = fr.safe.inset(by: -0.5)
        let outside: Int = (elements + [fr.chip]).filter { !grownSafe.contains($0) }.count
        let occupancy: Double = map.verticalExtent.map { ($0.bottom - $0.top) / max(1, fr.plate.height) } ?? 0
        let smallest: Double = min(t.caption, t.label, t.value, t.title)
        let shallow: [String] = labels.filter { $0.depthShare < minimumDepthShare }.map(\.id)
        var report = MGSolidPlateReport(requested: requested, placed: labels.count, offPart: offPart, occluded: occluded,
                                        crossings: leaderCrossings(labels), leaderHits: leaderObstacleHits(labels, obstacles: obstacles),
                                        overlaps: labelOverlaps(labels, gap: 12 * u), plated: labels.filter(\.plated).map(\.id),
                                        readoutOverlaps: readoutOverlaps, occupancy: occupancy, keepOutHits: keepOutHits,
                                        outsideSafe: outside, smallestText: smallest, floor: t.floor, rays: map.rays,
                                        overBudget: map.overBudget)
        report.closeRuns = closeRuns(labels, unit: u)
        report.collinearRuns = collinearRuns(labels, unit: u)
        report.dotClearanceHits = dotClearanceHits(labels, unit: u)
        report.shallowAnchors = shallow
        report.unlevelRuns = unlevelRuns(labels)
        if fr.format == .square { report.occupancyFloor = MGSolidPlateReport.minimumSquareOccupancy }
        return report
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

    // MARK: Leader spacing

    /// How two straight runs relate: parallel or not, overlapping along their direction or not, and their distance
    /// across it.
    struct RunRelation { let parallel: Bool; let overlap: Bool; let distance: Double }

    static func relation(_ a: (MGVec2, MGVec2), _ b: (MGVec2, MGVec2)) -> RunRelation? {
        let da = a.1 - a.0, db = b.1 - b.0
        let la: Double = da.length, lb: Double = db.length
        guard la > 1e-6, lb > 1e-6 else { return nil }
        let ua: MGVec2 = da * (1 / la), ub: MGVec2 = db * (1 / lb)
        // Parallel within 10 degrees.
        let parallel: Bool = abs(ua.cross(ub)) < 0.174
        guard parallel else { return RunRelation(parallel: false, overlap: false, distance: 0) }
        let t0: Double = (b.0 - a.0).dot(ua), t1: Double = (b.1 - a.0).dot(ua)
        let lo: Double = max(0, min(t0, t1)), hi: Double = min(la, max(t0, t1))
        let across: Double = min(abs(ua.cross(b.0 - a.0)), abs(ua.cross(b.1 - a.0)))
        return RunRelation(parallel: true, overlap: hi > lo, distance: across)
    }

    /// True when the leaders of two labels run side by side closer than `parallelGap` u.
    static func runsClose(_ a: MGPlateLabel, _ b: MGPlateLabel, unit u: Double) -> Bool {
        for s in segments(a.leader) {
            for r in segments(b.leader) {
                if let rel = relation(s, r), rel.parallel, rel.overlap, rel.distance < parallelGap * u { return true }
            }
        }
        return false
    }

    /// True when two labels' leaders have runs on one line (closer than `collinearGap` u across) that do not overlap:
    /// they read as one broken line.
    static func runsCollinear(_ a: MGPlateLabel, _ b: MGPlateLabel, unit u: Double) -> Bool {
        for s in segments(a.leader) {
            for r in segments(b.leader) {
                if let rel = relation(s, r), rel.parallel, !rel.overlap, rel.distance < collinearGap * u { return true }
            }
        }
        return false
    }

    /// Distance from `p` to the segment `a`–`b`.
    static func distance(_ p: MGVec2, _ a: MGVec2, _ b: MGVec2) -> Double {
        let d = b - a
        let l2: Double = d.dot(d)
        guard l2 > 1e-12 else { return (p - a).length }
        let t: Double = min(1, max(0, (p - a).dot(d) / l2))
        return (p - (a + d * t)).length
    }

    /// True when `a`'s leader comes within `dotClearance` u of the edge of `b`'s anchor dot.
    static func passesDot(_ a: MGPlateLabel, _ b: MGPlateLabel, unit u: Double) -> Bool {
        let limit: Double = (dotClearance + dotRadius) * u
        return segments(a.leader).contains { distance(b.anchor, $0.0, $0.1) < limit }
    }

    /// True for a run that is nearly level (under 10 degrees) but more than 1 px off level over its length.
    static func unlevel(_ a: MGVec2, _ b: MGVec2) -> Bool {
        let dx: Double = abs(b.x - a.x), dy: Double = abs(b.y - a.y)
        return dy > 1 && dy < 0.176 * dx
    }

    /// Leader runs that are nearly but not exactly level, over all labels.
    public static func unlevelRuns(_ labels: [MGPlateLabel]) -> Int {
        var n = 0
        for l in labels {
            for s in segments(l.leader) where unlevel(s.0, s.1) { n += 1 }
        }
        return n
    }

    /// Pairs of labels whose leaders run side by side closer than `parallelGap`.
    public static func closeRuns(_ labels: [MGPlateLabel], unit u: Double) -> Int {
        var n = 0
        for i in labels.indices { for j in labels.indices where j > i && runsClose(labels[i], labels[j], unit: u) { n += 1 } }
        return n
    }

    /// Pairs of labels whose leaders have runs on one line.
    public static func collinearRuns(_ labels: [MGPlateLabel], unit u: Double) -> Int {
        var n = 0
        for i in labels.indices { for j in labels.indices where j > i && runsCollinear(labels[i], labels[j], unit: u) { n += 1 } }
        return n
    }

    /// Leaders that come within `dotClearance` of another label's dot (each leader and dot pair counts once).
    public static func dotClearanceHits(_ labels: [MGPlateLabel], unit u: Double) -> Int {
        var n = 0
        for i in labels.indices { for j in labels.indices where j != i && passesDot(labels[i], labels[j], unit: u) { n += 1 } }
        return n
    }

    /// Every rule one label can break against labels already placed: crossings, leaders through text or chrome, labels
    /// too close, parallel runs too close, collinear runs, and leaders too close to a dot (both ways).
    static func conflicts(_ l: MGPlateLabel, against others: [MGPlateLabel], obstacles: [MGAnnotationRect], unit u: Double) -> Int {
        var n = unlevelRuns([l])
        let boxes: [MGAnnotationRect] = others.map(\.box) + obstacles
        if segments(l.leader).contains(where: { s in boxes.contains { segmentMeetsRect(s.0, s.1, $0) } }) { n += 1 }
        for o in others {
            if leaderCrossings([l, o]) > 0 { n += 1 }
            if segments(o.leader).contains(where: { s in segmentMeetsRect(s.0, s.1, l.box) }) { n += 1 }
            if l.box.intersects(o.box, gap: 12 * u) { n += 1 }
            if runsClose(l, o, unit: u) { n += 1 }
            if runsCollinear(l, o, unit: u) { n += 1 }
            if passesDot(l, o, unit: u) { n += 1 }
            if passesDot(o, l, unit: u) { n += 1 }
        }
        return n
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
