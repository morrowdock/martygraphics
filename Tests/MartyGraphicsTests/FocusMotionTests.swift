// SPDX-License-Identifier: Apache-2.0
import Foundation
import SwiftUI
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The design v2 focus choreography (`MGFocusMotion`), frame by frame at 30 fps, against the table the web port also
/// reads (tools/web-renderer/parity/focus-motion.json); and the Paper focus ring, which stays ink.
final class FocusMotionTests: XCTestCase {
    struct Row: Decodable { let frame: Int, ring: Double, ringDrawsOn: Bool, wash: Double, dim: Double, leaving: Double }
    struct Point: Decodable { let x: Double, y: Double }
    struct Box: Decodable { let x: Double, y: Double, width: Double, height: Double }
    struct Tip: Decodable { let frame: Int, x: Double, y: Double }
    struct RingCase: Decodable { let name: String, round: Bool, radius: Double, box: Box, start: Point, tolerance: Double, tips: [Tip] }
    struct DrawOn: Decodable { let shapes: [RingCase] }
    struct Table: Decodable { let full: [Row], reduced: [Row], drawOn: DrawOn }

    static func table() throws -> Table {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("tools/web-renderer/parity/focus-motion.json")
        return try JSONDecoder().decode(Table.self, from: Data(contentsOf: url))
    }

    func testSequenceMatchesTheSharedTable() throws {
        let table = try Self.table()
        for (rows, reduced) in [(table.full, false), (table.reduced, true)] {
            XCTAssertFalse(rows.isEmpty)
            for row in rows {
                let m = MGFocusMotion.at(Double(row.frame) / 30, reduceMotion: reduced)
                let name = "f\(row.frame) reduced \(reduced)"
                XCTAssertEqual(m.ring, row.ring, accuracy: 1e-9, name)
                XCTAssertEqual(m.ringDrawsOn, row.ringDrawsOn, name)
                XCTAssertEqual(m.wash, row.wash, accuracy: 1e-9, name)
                XCTAssertEqual(m.dim, row.dim, accuracy: 1e-9, name)
                XCTAssertEqual(m.leaving, row.leaving, accuracy: 1e-9, name)
            }
        }
    }

    /// The ring's draw-on frames, as `focusShape`, `ringShape` and `drawFocusRing` build them: `Path(roundedRect:
    /// cornerRadius:)` or `Path(ellipseIn:)`, trimmed from 0 to the motion's `ring`. The shared table (`drawOn`) says
    /// where the path starts, (maxX, midY), and where the drawn end is at f38 to f45, running clockwise on screen; the
    /// web port traces the same path, so mid-draw-on frames match.
    func testRingDrawOnStartsAtMidRightAndRunsClockwise() throws {
        let shapes: [RingCase] = try Self.table().drawOn.shapes
        XCTAssertGreaterThanOrEqual(shapes.count, 2)
        for shape in shapes {
            let box = CGRect(x: shape.box.x, y: shape.box.y, width: shape.box.width, height: shape.box.height)
            let path: Path = shape.round ? Path(ellipseIn: box) : Path(roundedRect: box, cornerRadius: CGFloat(shape.radius))
            for tip in shape.tips {
                let name = "\(shape.name) f\(tip.frame)"
                let motion = MGFocusMotion.at(Double(tip.frame) / 30, reduceMotion: false)
                XCTAssertTrue(motion.ringDrawsOn, name)
                let trimmed: Path = path.trimmedPath(from: 0, to: CGFloat(motion.ring))
                var first: CGPoint? = nil
                trimmed.forEach { element in
                    if first == nil, case .move(let to) = element { first = to }
                }
                let start: CGPoint = try XCTUnwrap(first, name)
                XCTAssertEqual(Double(start.x), shape.start.x, accuracy: 0.5, "\(name) start")
                XCTAssertEqual(Double(start.y), shape.start.y, accuracy: 0.5, "\(name) start")
                let end: CGPoint = try XCTUnwrap(trimmed.currentPoint, name)
                XCTAssertEqual(Double(end.x), tip.x, accuracy: shape.tolerance, "\(name) tip")
                XCTAssertEqual(Double(end.y), tip.y, accuracy: shape.tolerance, "\(name) tip")
            }
        }
    }

    /// Rows 2 and 7 of the step-reveal table: the old ring and the dimming over f0 to f6, the new ring and wash over
    /// f37 to f46, nothing past either end, every value monotone.
    func testFullMotionFollowsTheSpecFrames() {
        var previous = MGFocusMotion.at(0, reduceMotion: false)
        XCTAssertEqual(previous.leaving, 1)
        XCTAssertEqual(previous.dim, 0)
        XCTAssertEqual(previous.ring, 0)
        for frame in 1...50 {
            let m = MGFocusMotion.at(Double(frame) / 30, reduceMotion: false)
            XCTAssertLessThanOrEqual(m.leaving, previous.leaving)
            XCTAssertGreaterThanOrEqual(m.dim, previous.dim)
            XCTAssertGreaterThanOrEqual(m.ring, previous.ring)
            if frame >= 6 { XCTAssertEqual(m.leaving, 0, accuracy: 1e-12); XCTAssertEqual(m.dim, 1, accuracy: 1e-12) }
            if frame <= 37 { XCTAssertEqual(m.ring, 0); XCTAssertEqual(m.wash, 0) }
            if frame > 37 && frame < 46 { XCTAssertTrue(m.ringDrawsOn); XCTAssertGreaterThan(m.ring, 0); XCTAssertLessThan(m.ring, 1) }
            if frame >= 46 { XCTAssertEqual(m.ring, 1); XCTAssertEqual(m.wash, 1); XCTAssertFalse(m.ringDrawsOn) }
            previous = m
        }
        XCTAssertEqual(MGFocusMotion.settledAfter(reduceMotion: false), 46.0 / 30, accuracy: 1e-12)
    }

    /// Reduce Motion: one 6 f crossfade from f0, nothing draws on.
    func testReduceMotionIsOneCrossfade() {
        for frame in 0...12 {
            let m = MGFocusMotion.at(Double(frame) / 30, reduceMotion: true)
            XCTAssertFalse(m.ringDrawsOn)
            let p = min(1, Double(frame) / 6)
            XCTAssertEqual(m.ring, p, accuracy: 1e-12)
            XCTAssertEqual(m.wash, p, accuracy: 1e-12)
            XCTAssertEqual(m.dim, p, accuracy: 1e-12)
            XCTAssertEqual(m.leaving, 1 - p, accuracy: 1e-12)
        }
        XCTAssertEqual(MGFocusMotion.settledAfter(reduceMotion: true), 6.0 / 30, accuracy: 1e-12)
    }

    /// `MGSceneHost.focusMotion` is `nonisolated`: pure, callable from a test off the main actor.
    func testBoardKeepsAnUnchangedFocusSettled() {
        for reduced in [false, true] {
            XCTAssertEqual(MGSceneHost.focusMotion(from: "a", to: "a", elapsed: 0, reduceMotion: reduced), .settled)
            XCTAssertEqual(MGSceneHost.focusMotion(from: nil, to: "a", elapsed: 10, reduceMotion: reduced), .settled)
            XCTAssertNotEqual(MGSceneHost.focusMotion(from: nil, to: "a", elapsed: 0, reduceMotion: reduced), .settled)
        }
        XCTAssertEqual(MGSceneHost.focusMotion(from: "a", to: "b", elapsed: .nan, reduceMotion: false), .settled)
    }

    /// The renderer's precedence: the last visible highlight's target, else the step's focus. The board resolves the
    /// step it shows among that step's own items, so a leaving step's fading highlight never counts.
    func testFocusResolutionFollowsTheRenderer() {
        var a = MGItem(id: "a", kind: .body, color: .accent); a.pts = [MGPoint(1, 1)]
        var b = MGItem(id: "b", kind: .body, color: .accent); b.pts = [MGPoint(3, 1)]
        var ha = MGItem(id: "ha", kind: .highlight, color: .yellow); ha.ref = "a"
        var hb = MGItem(id: "hb", kind: .highlight, color: .yellow); hb.ref = "b"
        var lost = MGItem(id: "lost", kind: .highlight, color: .yellow); lost.ref = "missing"
        XCTAssertEqual(MGCanvasRenderer.resolvedFocus([a, b], focus: "b"), "b")
        XCTAssertEqual(MGCanvasRenderer.resolvedFocus([a, b, ha], focus: "b"), "a")
        XCTAssertEqual(MGCanvasRenderer.resolvedFocus([a, b, ha, hb], focus: nil), "b")
        XCTAssertEqual(MGCanvasRenderer.resolvedFocus([a, b, ha, lost], focus: nil), "a", "a highlight of nothing on the board")
        XCTAssertEqual(MGCanvasRenderer.resolvedFocus([a, b, ha, hb], focus: nil, opacity: ["hb": 0]), "a", "a hidden highlight")
        XCTAssertEqual(MGCanvasRenderer.resolvedFocus([a, b, ha], focus: "b", allowsHighlight: false), "b")
        XCTAssertEqual(MGSceneHost.shownFocus([a, b, ha, hb], current: [a, b, ha], stepFocus: nil), "a",
                       "the leaving step's highlight hb does not count")
    }

    /// A focused plot's ring goes through the motion like any other ring: it fades out as the old focus and is drawn
    /// from the overlay (`ringShape`), on the point near three quarters of the trace, once the plot has drawn on.
    @MainActor func testPlotRingFollowsTheMotion() throws {
        let json = #"{"v":1,"title":"Plot","world":{"w":12,"h":8},"items":[{"id":"p","k":"plot","at":[1,1],"w":8,"h":5,"xr":[0,4],"yr":[0,4],"pts":[[0,0],[1,1],[2,2],[3,3],[4,4]]},{"id":"dot","k":"body","at":[10.5,6],"size":0.8}],"steps":[{"say":"The samples.","focus":"p"}]}"#
        let scene = try MGParser.scene(data: Data(json.utf8)).get()
        let size = CGSize(width: 480, height: 320)
        let vp = MGViewport(size: size, width: scene.width, height: scene.height, camera: nil)
        var input = MGRenderInput(scene: scene, items: scene.items, viewport: vp, theme: .studio, appear: [:], focus: "p", time: 0)
        let plot = try XCTUnwrap(scene.items.first { $0.id == "p" })
        let point = try XCTUnwrap(MGCanvasRenderer.plotFocusPoint(plot, vp))
        XCTAssertNotNil(MGCanvasRenderer.ringShape(plot, input, vp, 1))
        input.appear = ["p": 0.5]
        XCTAssertNil(MGCanvasRenderer.ringShape(plot, input, vp, 1), "no ring while the plot draws on")
        input.appear = [:]
        // As the old focus at f3: the ring is drawn, fading.
        var leaving = input
        leaving.focus = "dot"
        leaving.leavingFocus = "p"
        leaving.focusMotion = MGFocusMotion.at(3.0 / 30, reduceMotion: false)
        var gone = leaving
        gone.leavingFocus = nil
        let drawn = try BoardTransitionHostTests.rgba(try BoardTransitionHostTests.render(leaving, size))
        let bare = try BoardTransitionHostTests.rgba(try BoardTransitionHostTests.render(gone, size))
        // On the ring: 10 u above the point (u = 0.5 here).
        let unit = MGTheme.boardUnit(fit: size)
        let x = Int(point.x.rounded()), y = Int((point.y - 10 * unit).rounded())
        let index = (y * Int(size.width) + x) * 4
        XCTAssertNotEqual(Array(drawn[index..<index + 3]), Array(bare[index..<index + 3]), "the old plot ring at f3")
    }

    func testDimmingFollowsTheMotion() {
        var dot = MGItem(id: "dot", kind: .body, color: .accent)
        dot.pts = [MGPoint(1, 1)]
        let dim = MGTheme.studio.boardV2?.dim ?? 1
        XCTAssertEqual(MGCanvasRenderer.focusOpacity(dot, focusID: "other", theme: .studio, progress: 0), 1)
        XCTAssertEqual(MGCanvasRenderer.focusOpacity(dot, focusID: "other", theme: .studio, progress: 1), dim, accuracy: 1e-12)
        XCTAssertEqual(MGCanvasRenderer.focusOpacity(dot, focusID: "other", theme: .studio, progress: 0.5), 1 - (1 - dim) / 2, accuracy: 1e-12)
        XCTAssertEqual(MGCanvasRenderer.focusOpacity(dot, focusID: "other", theme: .classic, progress: 0.5), 1)
    }

    /// DESIGN-V2.md, "Highlight (reserved)": the Paper focus ring is ink, because amber cannot reach 3:1 on paper. The
    /// small solid marks of the focus stay amber; Studio's ring is amber.
    func testPaperFocusRingStaysInk() throws {
        let paper = try XCTUnwrap(MGTheme.paper.boardV2)
        let studio = try XCTUnwrap(MGTheme.studio.boardV2)
        XCTAssertEqual(paper.highlightRing, MGTheme.paper.ink)
        XCTAssertNotEqual(paper.highlightRing, paper.highlight)
        XCTAssertEqual(studio.highlightRing, studio.highlight)
        XCTAssertEqual(MGPlatePalette.paper.highlightRing, MGPlatePalette.paper.ink)
    }

    func testBezierCurvesAreBoundedAndMonotone() {
        for curve in [MGBezierEasing.enter, .move, .draw, .exit] {
            XCTAssertEqual(curve.at(0), 0)
            XCTAssertEqual(curve.at(1), 1)
            XCTAssertEqual(curve.at(.nan), 0)
            XCTAssertEqual(curve.at(-1), 0)
            XCTAssertEqual(curve.at(2), 1)
            var last = 0.0
            for i in 1...100 {
                let y = curve.at(Double(i) / 100)
                XCTAssertGreaterThanOrEqual(y, last - 1e-9)
                last = y
            }
        }
        // `draw` is the v1 cubic ease-out 1 - (1 - x)^3 within a hundredth (DESIGN-V2.md, "Motion").
        for i in 0...20 {
            let x = Double(i) / 20
            XCTAssertEqual(MGBezierEasing.draw.at(x), 1 - pow(1 - x, 3), accuracy: 0.02)
        }
    }
}
