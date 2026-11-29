// SPDX-License-Identifier: Apache-2.0
import Foundation
import SwiftUI
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The design v2 focus choreography (`MGFocusMotion`), frame by frame at 30 fps, against the table the web port also
/// reads (tools/web-renderer/parity/focus-motion.json); and the Paper focus ring, which stays ink.
final class FocusMotionTests: XCTestCase {
    struct Row: Decodable { let frame: Int, ring: Double, ringDrawsOn: Bool, wash: Double, dim: Double, leaving: Double }
    struct Table: Decodable { let full: [Row], reduced: [Row] }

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

    func testBoardKeepsAnUnchangedFocusSettled() {
        for reduced in [false, true] {
            XCTAssertEqual(MGSceneHost.focusMotion(from: "a", to: "a", elapsed: 0, reduceMotion: reduced), .settled)
            XCTAssertEqual(MGSceneHost.focusMotion(from: nil, to: "a", elapsed: 10, reduceMotion: reduced), .settled)
            XCTAssertNotEqual(MGSceneHost.focusMotion(from: nil, to: "a", elapsed: 0, reduceMotion: reduced), .settled)
        }
        XCTAssertEqual(MGSceneHost.focusMotion(from: "a", to: "b", elapsed: .nan, reduceMotion: false), .settled)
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
