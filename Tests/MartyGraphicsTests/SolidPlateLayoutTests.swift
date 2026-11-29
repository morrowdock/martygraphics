// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The robot-joint gearbox (docs/SHOWCASE.md) as a design v2 plate still: the review subject of phase 3. Every word on
/// the still comes from the document: part names, tooth counts (`<part>.teeth`, solved from the shape) and the ratio
/// (the output carrier's solved speed). Nothing is typed in.
enum SolidPlateFixture {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let gearbox = root.appendingPathComponent("docs/assets/from-a-prompt/robot-joint/robot-joint-gearbox.json")

    static func document() throws -> MGSolidDocument {
        try MGSolidParser.document(data: Data(contentsOf: gearbox)).get()
    }

    /// "18 teeth" from the solved tooth count of the first candidate part that has one.
    static func teeth(_ doc: MGSolidDocument, _ parts: [String]) -> String? {
        for id in parts {
            guard let f = doc.fact(id + ".teeth"), f.tier == .solved else { continue }
            let n: Int = Int(f.value.rounded())
            return String(n) + " teeth"
        }
        return nil
    }

    static func labels(_ doc: MGSolidDocument) -> [MGPlateLabelSpec] {
        let planets = ["planet21", "planet22", "planet23", "planet11", "planet12", "planet13"]
        let ring = ["ring2", "ring1"]
        let ringDetail = teeth(doc, ring).map { $0 + " · fixed" }
        return [
            MGPlateLabelSpec(id: "carrier", text: "Carrier", detail: "turns the output", parts: ["carrier2"]),
            MGPlateLabelSpec(id: "planet", text: "Planet gear", detail: teeth(doc, planets), parts: planets),
            MGPlateLabelSpec(id: "sun", text: "Sun gear", detail: teeth(doc, ["sun2", "sun1"]), parts: ["sun2", "sun1"]),
            MGPlateLabelSpec(id: "ring", text: "Ring gear", detail: ringDetail, parts: ring),
        ]
    }

    /// "Ratio 12.25 : 1": the input turns per output turn, from the output carrier's solved speed.
    static func readout(_ doc: MGSolidDocument) -> MGPlateReadout? {
        guard let s = doc.fact("carrier2.speed"), s.tier == .solved, s.value != 0 else { return nil }
        var text = String(format: "%.2f", 1 / abs(s.value))
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return MGPlateReadout(symbol: "Ratio", value: text + " : 1")
    }

    static func scope(_ doc: MGSolidDocument) -> MGPlateScope {
        let solved = doc.fact("carrier2.speed")?.tier == .solved
        return MGPlateScope(kind: solved ? "Solved" : "Schematic", detail: "gear ratios only", solved: solved)
    }

    static let title = "Two-stage planetary gearbox"
    static let sizes: [(name: String, width: Double, height: Double)] = [("portrait", 1080, 1920), ("landscape", 1920, 1080),
                                                                          ("square", 1080, 1080)]
}

final class SolidPlateLayoutTests: XCTestCase {
    /// Debug only (MG_PLATE_DEBUG_DIR): the visibility map as a PPM, one grey per part, with anchors (white), leaders
    /// (red) and label boxes (green). CPU only; no render.
    static func dump(_ c: MGSolidPlateComposition, _ doc: MGSolidDocument, to dir: String, name: String) throws {
        let w = Int(c.frame.width), h = Int(c.frame.height)
        let map = MGPlateVisibility(document: doc, view: c.view, params: c.params, camera: c.camera, width: c.frame.width,
                                    height: c.frame.height, region: c.frame.plate, step: 4)
        var px = [UInt8](repeating: 20, count: w * h * 3)
        func put(_ x: Int, _ y: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
            guard x >= 0, y >= 0, x < w, y < h else { return }
            let i = (y * w + x) * 3
            px[i] = r; px[i + 1] = g; px[i + 2] = b
        }
        for y in 0..<h {
            for x in 0..<w {
                let v = map.cell(at: MGVec2(Double(x), Double(y)))
                if v >= 0 {
                    let g = UInt8(60 + (v * 37) % 160)
                    put(x, y, g, g, g)
                }
            }
        }
        var notes: [String] = []
        for l in c.labels {
            for s in MGSolidPlateLayout.segments(l.leader) {
                let n = Int(max(1, (s.1 - s.0).length))
                for k in 0...n {
                    let p = s.0 + (s.1 - s.0) * (Double(k) / Double(n))
                    put(Int(p.x), Int(p.y), 230, 40, 40)
                }
            }
            for dy in -7...7 {
                for dx in -7...7 where dx * dx + dy * dy <= 49 { put(Int(l.anchor.x) + dx, Int(l.anchor.y) + dy, 255, 255, 255) }
            }
            let b = l.box
            for x in Int(b.x)...Int(b.maxX) { put(x, Int(b.y), 40, 220, 40); put(x, Int(b.maxY), 40, 220, 40) }
            for y in Int(b.y)...Int(b.maxY) { put(Int(b.x), y, 40, 220, 40); put(Int(b.maxX), y, 40, 220, 40) }
            let share = String(format: "%.2f", l.depthShare)
            notes.append("\(l.id)=\(l.part)@(\(Int(l.anchor.x)),\(Int(l.anchor.y))) depth \(Int(l.depth)) share \(share)")
        }
        var data = Data("P6\n\(w) \(h)\n255\n".utf8)
        data.append(contentsOf: px)
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("plate-\(name).ppm"))
        print("debug \(name): " + notes.joined(separator: "; "))
    }

    func testChromeKeepsTheSafeAreaTheChipKeepOutAndTheTypeFloor() {
        let scope = MGPlateScope(kind: "Solved", detail: "gear ratios only", solved: true)
        let readout = MGPlateReadout(symbol: "Ratio", value: "12.25 : 1")
        for s in SolidPlateFixture.sizes {
            let f = MGSolidPlateLayout.frame(width: s.width, height: s.height, title: SolidPlateFixture.title, scope: scope, readout: readout)
            XCTAssertEqual(f.unit, 1, s.name)
            let grown = MGAnnotationRect(x: f.safe.x - 0.5, y: f.safe.y - 0.5, width: f.safe.width + 1, height: f.safe.height + 1)
            for (what, r) in [("title", f.title), ("chip", f.chip), ("plate", f.plate), ("readout", f.readout!)] {
                XCTAssertTrue(grown.contains(r), "\(s.name): \(what) \(r) outside the safe area \(f.safe)")
            }
            for (what, r) in [("title", f.title), ("plate", f.plate), ("readout", f.readout!)] {
                XCTAssertFalse(r.intersects(f.chipKeepOut), "\(s.name): \(what) inside the chip keep-out")
            }
            XCTAssertGreaterThanOrEqual(min(f.type.caption, f.type.label, f.type.value), f.type.floor, s.name)
            XCTAssertEqual(f.plateRadius, 28)
            XCTAssertEqual(f.readoutInPlate, s.name == "landscape", s.name)
            XCTAssertGreaterThan(f.plate.height, 0.4 * f.safe.height, s.name)
        }
        // The landscape chip shares the title's line; portrait puts it under the title.
        let land = MGSolidPlateLayout.frame(width: 1920, height: 1080, title: SolidPlateFixture.title, scope: scope, readout: readout)
        XCTAssertEqual(land.titleLines.count, 1)
        XCTAssertLessThan(land.chip.y, land.title.maxY)
        let port = MGSolidPlateLayout.frame(width: 1080, height: 1920, title: SolidPlateFixture.title, scope: scope, readout: readout)
        XCTAssertGreaterThanOrEqual(port.chip.y, port.title.maxY)
        XCTAssertEqual(port.safe, MGAnnotationRect(x: 64, y: 220, width: 952, height: 1280))
    }

    func testUnitIsFlooredAndScales() {
        XCTAssertEqual(MGSolidPlateFrame.unit(width: 3840, height: 2160), 2)
        XCTAssertEqual(MGSolidPlateFrame.unit(width: 320, height: 200), 0.5)
        let f = MGSolidPlateLayout.frame(width: 3840, height: 2160, title: "A", scope: MGPlateScope(kind: "Solved", detail: "x", solved: true),
                                         readout: nil)
        XCTAssertEqual(f.type.caption, 60)
        XCTAssertEqual(f.type.floor, 60)
        XCTAssertEqual(f.safe, MGAnnotationRect(x: 192, y: 128, width: 3456, height: 1904))
    }

    func testWrapStaysInsideItsWidthAndEndsInAnEllipsis() {
        let m = MGSolidPlateLayout.estimate
        let one = MGSolidPlateLayout.wrap("Short title", width: 1000, maxLines: 1, face: .display700, size: 72, measure: m)
        XCTAssertEqual(one, ["Short title"])
        let long = "A very long title that cannot fit on two lines of a narrow frame at the title size"
        let two = MGSolidPlateLayout.wrap(long, width: 600, maxLines: 2, face: .display700, size: 72, measure: m)
        XCTAssertEqual(two.count, 2)
        XCTAssertTrue(two[1].hasSuffix("…"))
        for l in two { XCTAssertLessThanOrEqual(m(l, .display700, 72), 600, l) }
    }

    func testCrossingAndObstacleDetectors() {
        func label(_ id: String, _ pts: [MGVec2], box: MGAnnotationRect) -> MGPlateLabel {
            MGPlateLabel(id: id, part: id, text: id, detail: nil, box: box, align: .left, anchor: pts[0], surface: MGVec3(0, 0, 0),
                         leader: pts, plated: false)
        }
        let far = MGAnnotationRect(x: 900, y: 900, width: 10, height: 10)
        let a = label("a", [MGVec2(0, 0), MGVec2(100, 100)], box: far)
        let b = label("b", [MGVec2(0, 100), MGVec2(100, 0)], box: MGAnnotationRect(x: 800, y: 800, width: 10, height: 10))
        let c = label("c", [MGVec2(200, 0), MGVec2(200, 50), MGVec2(300, 50)], box: MGAnnotationRect(x: 700, y: 700, width: 10, height: 10))
        XCTAssertEqual(MGSolidPlateLayout.leaderCrossings([a, b]), 1)
        XCTAssertEqual(MGSolidPlateLayout.leaderCrossings([a, c]), 0)
        // An elbowed leader into another label's box.
        let d = label("d", [MGVec2(0, 300), MGVec2(150, 300), MGVec2(150, 400)], box: far)
        let e = label("e", [MGVec2(500, 500), MGVec2(600, 500)], box: MGAnnotationRect(x: 140, y: 350, width: 40, height: 20))
        XCTAssertEqual(MGSolidPlateLayout.leaderObstacleHits([d, e], obstacles: []), 1)
        XCTAssertEqual(MGSolidPlateLayout.leaderObstacleHits([a, c], obstacles: [MGAnnotationRect(x: 40, y: 40, width: 20, height: 20)]), 1)
    }

    /// The gearbox review composition: every label placed on a visible point of its part, leaders uncrossed and clear
    /// of text and chrome, no label over the subject, the subject at the stage occupancy of the spec, and the engine's
    /// occlusion test agreeing with the visibility map. Geometry only (no render), so it runs everywhere.
    func testGearboxPlateLabelsAreAnchoredVisibleAndUncrossed() throws {
        let doc = try SolidPlateFixture.document()
        let specs = SolidPlateFixture.labels(doc)
        XCTAssertEqual(specs.map(\.detail), ["turns the output", "18 teeth", "24 teeth", "60 teeth · fixed"])
        let readout = try XCTUnwrap(SolidPlateFixture.readout(doc))
        XCTAssertEqual(readout.value, "12.25 : 1")
        let scope = SolidPlateFixture.scope(doc)
        XCTAssertTrue(scope.solved)
        for s in SolidPlateFixture.sizes {
            let c = MGSolidPlateLayout.compose(document: doc, theme: .paper, width: s.width, height: s.height, title: SolidPlateFixture.title,
                                               scope: scope, readout: readout, labels: specs)
            let r = c.report
            XCTAssertTrue(r.ok, "\(s.name): \(r.failures)")
            XCTAssertEqual(c.labels.count, 4, s.name)
            XCTAssertGreaterThanOrEqual(r.occupancy, r.occupancyFloor, s.name)
            XCTAssertEqual(r.occupancyFloor, s.name == "square" ? MGSolidPlateReport.minimumSquareOccupancy
                                                                : MGSolidPlateReport.minimumOccupancy, s.name)
            XCTAssertEqual(r.unlevelRuns, 0, s.name)
            // Every anchor is inside the plate and on the part it names; every leader has at most one elbow and ends on
            // a horizontal or vertical run into its text.
            for l in c.labels {
                XCTAssertTrue(c.frame.plate.contains(MGAnnotationRect(x: l.anchor.x, y: l.anchor.y, width: 0, height: 0)), "\(s.name) \(l.id)")
                XCTAssertTrue((2...3).contains(l.leader.count), "\(s.name) \(l.id)")
                let n = l.leader.count
                let last = l.leader[n - 1] - l.leader[n - 2]
                XCTAssertTrue(abs(last.x) < 1e-9 || abs(last.y) < 1e-9, "\(s.name) \(l.id): last run is diagonal")
                XCTAssertTrue(c.frame.plate.contains(l.box), "\(s.name) \(l.id) text outside the plate")
            }
            XCTAssertEqual(r.closeRuns, 0, s.name)
            XCTAssertEqual(r.collinearRuns, 0, s.name)
            XCTAssertEqual(r.dotClearanceHits, 0, s.name)
            for l in c.labels {
                XCTAssertGreaterThanOrEqual(l.depthShare, MGSolidPlateLayout.minimumDepthShare, "\(s.name) \(l.id)")
            }
            if let dir = ProcessInfo.processInfo.environment["MG_PLATE_DEBUG_DIR"] { try Self.dump(c, doc, to: dir, name: s.name) }
            print("plate \(s.name): occupancy \(r.occupancy), rays \(r.rays), parts \(c.labels.map { "\($0.id)=\($0.part)" })")
        }
    }

    /// The same frame size gives the same composition in both themes (only colours differ) and in every run.
    func testCompositionIsDeterministicAndThemeIndependent() throws {
        let doc = try SolidPlateFixture.document()
        let specs = SolidPlateFixture.labels(doc)
        let a = MGSolidPlateLayout.compose(document: doc, theme: .paper, width: 1920, height: 1080, title: SolidPlateFixture.title,
                                           scope: SolidPlateFixture.scope(doc), readout: SolidPlateFixture.readout(doc), labels: specs)
        let b = MGSolidPlateLayout.compose(document: doc, theme: .studio, width: 1920, height: 1080, title: SolidPlateFixture.title,
                                           scope: SolidPlateFixture.scope(doc), readout: SolidPlateFixture.readout(doc), labels: specs)
        XCTAssertEqual(a.labels, b.labels)
        XCTAssertEqual(a.camera, b.camera)
        XCTAssertEqual(a.report, b.report)
    }

    /// A label whose only part is hidden from the camera cannot be placed, and the report says so.
    func testAnUnusablePartIsReportedNotGuessed() throws {
        let doc = try SolidPlateFixture.document()
        let specs = [MGPlateLabelSpec(id: "missing", text: "Nothing", parts: ["no-such-part"])]
        let c = MGSolidPlateLayout.compose(document: doc, theme: .paper, width: 1920, height: 1080, title: "T",
                                           scope: SolidPlateFixture.scope(doc), readout: nil, labels: specs)
        XCTAssertEqual(c.report.placed, 0)
        XCTAssertFalse(c.report.ok)
        XCTAssertTrue(c.report.failures.contains("placed 0 of 1 labels"))
    }

    /// The anchor search has no fallback: a candidate list with no point on the part gives no anchor, while a placed
    /// label's own anchor passes the same exact test.
    func testAnchorSearchReturnsNothingRatherThanAGuess() throws {
        let doc = try SolidPlateFixture.document()
        let c = MGSolidPlateLayout.compose(document: doc, theme: .paper, width: 1920, height: 1080, title: SolidPlateFixture.title,
                                           scope: SolidPlateFixture.scope(doc), readout: SolidPlateFixture.readout(doc),
                                           labels: SolidPlateFixture.labels(doc))
        let map = MGPlateVisibility(document: doc, view: c.view, params: c.params, camera: c.camera, width: 1920, height: 1080,
                                    region: c.frame.plate, step: 8)
        var search = MGPlateAnchors(map: map, ring: MGSolidPlateLayout.anchorRing)
        let corner = MGVec2(c.frame.plate.x + 4, c.frame.plate.y + 4)
        XCTAssertNil(search.first([corner, MGVec2(corner.x + 10, corner.y)], "carrier2"))
        let carrier = try XCTUnwrap(c.labels.first { $0.id == "carrier" })
        XCTAssertEqual(search.first([corner, carrier.anchor], carrier.part), carrier.anchor)
    }

    private func run(_ id: String, _ points: [MGVec2], dot: MGVec2? = nil, box: MGAnnotationRect? = nil) -> MGPlateLabel {
        MGPlateLabel(id: id, part: id, text: id, detail: nil, box: box ?? MGAnnotationRect(x: 5000, y: 5000, width: 1, height: 1),
                     align: .left, anchor: dot ?? points[0], surface: MGVec3(0, 0, 0), leader: points, plated: false)
    }

    /// Parallel runs of two leaders closer than 48 u read as one forked line (square): refused; 48 u apart: fine.
    func testParallelRunsKeepFortyEightUnitsApart() {
        let a = run("a", [MGVec2(100, 100), MGVec2(100, 400)])
        let close = run("b", [MGVec2(125, 200), MGVec2(125, 500)])
        let apart = run("c", [MGVec2(150, 200), MGVec2(150, 500)])
        XCTAssertEqual(MGSolidPlateLayout.closeRuns([a, close], unit: 1), 1)
        XCTAssertEqual(MGSolidPlateLayout.closeRuns([a, apart], unit: 1), 0)
        // Parallel but not side by side (no overlap along the run) is not a close run.
        XCTAssertEqual(MGSolidPlateLayout.closeRuns([a, run("d", [MGVec2(125, 600), MGVec2(125, 800)])], unit: 1), 0)
        // A 2 u frame doubles the gap.
        XCTAssertEqual(MGSolidPlateLayout.closeRuns([a, apart], unit: 2), 1)
    }

    /// Two trunks on one line with a break read as one broken line (portrait): refused; staggered 24 u: fine.
    func testTrunksOnOneLineAreRefused() {
        let top = run("top", [MGVec2(135, 300), MGVec2(135, 600)])
        let bottom = run("bottom", [MGVec2(135, 688), MGVec2(135, 1000)])
        XCTAssertEqual(MGSolidPlateLayout.collinearRuns([top, bottom], unit: 1), 1)
        let staggered = run("staggered", [MGVec2(159, 688), MGVec2(159, 1000)])
        XCTAssertEqual(MGSolidPlateLayout.collinearRuns([top, staggered], unit: 1), 0)
        XCTAssertEqual(MGSolidPlateLayout.closeRuns([top, staggered], unit: 1), 0)
    }

    /// A leader keeps 24 u from the edge of every other label's dot (landscape).
    func testLeadersClearOtherDots() {
        let ring = run("ring", [MGVec2(500, 500), MGVec2(800, 500)])
        let near = run("planet", [MGVec2(300, 530), MGVec2(700, 530)])     // 30 px from the ring dot: 23 px from its edge
        let clear = run("planet", [MGVec2(300, 540), MGVec2(700, 540)])    // 40 px: 33 px from its edge
        XCTAssertEqual(MGSolidPlateLayout.dotClearanceHits([ring, near], unit: 1), 1)
        XCTAssertEqual(MGSolidPlateLayout.dotClearanceHits([ring, clear], unit: 1), 0)
    }

    /// The depth map measures distance to the silhouette edge and to contact with another part, so anchors prefer a
    /// part's interior over its rim or a mesh line.
    func testDepthMeasuresDistanceFromEdgesAndContacts() {
        // 9 x 9 cells: part 0 fills columns 1...5, part 1 columns 6...7, background elsewhere.
        var cells = [Int](repeating: -1, count: 81)
        for r in 1...7 {
            for c in 1...5 { cells[r * 9 + c] = 0 }
            for c in 6...7 { cells[r * 9 + c] = 1 }
        }
        let d = MGPlateVisibility.depths(cells, columns: 9, rows: 9, step: 8)
        let centre = d[4 * 9 + 3], rim = d[4 * 9 + 1], contact = d[4 * 9 + 5]
        XCTAssertEqual(rim, 8)
        XCTAssertEqual(contact, 8, "the cell touching part 1 is as shallow as the rim")
        XCTAssertGreaterThan(centre, rim)
        XCTAssertEqual(centre, 24, accuracy: 0.01)
    }

    /// The report encodes the spacing rules: a close run, a collinear trunk, a leader past a dot or a shallow anchor
    /// fails, with the reason.
    func testReportRefusesSpacingViolations() throws {
        let doc = try SolidPlateFixture.document()
        let c = MGSolidPlateLayout.compose(document: doc, theme: .paper, width: 1920, height: 1080, title: SolidPlateFixture.title,
                                           scope: SolidPlateFixture.scope(doc), readout: SolidPlateFixture.readout(doc),
                                           labels: SolidPlateFixture.labels(doc))
        XCTAssertTrue(c.report.ok, "\(c.report.failures)")
        var r = c.report
        r.closeRuns = 1
        r.collinearRuns = 1
        r.dotClearanceHits = 1
        r.shallowAnchors = ["sun"]
        let expected = ["1 pair(s) of leaders running closer than 48 u", "1 pair(s) of leaders on one line",
                        "1 leader(s) within 24 u of another label's dot", "anchors on an edge or contact: sun"]
        XCTAssertEqual(Array(r.failures.suffix(4)), expected)
    }

    /// A run that is nearly level but not exactly (the landscape Ring leader, 10 px over 420 px) is refused; level runs
    /// and the steeper diagonal of a deliberate elbow are fine.
    func testNearlyLevelRunsAreRefused() {
        let crooked = run("ring", [MGVec2(1060, 640), MGVec2(1480, 650)])
        let level = run("ring", [MGVec2(1060, 640), MGVec2(1480, 640.8)])
        let elbow = run("sun", [MGVec2(988, 512), MGVec2(1300, 420), MGVec2(1480, 420)])
        XCTAssertEqual(MGSolidPlateLayout.unlevelRuns([crooked]), 1)
        XCTAssertEqual(MGSolidPlateLayout.unlevelRuns([level, elbow]), 0)
        var r = MGSolidPlateReport(requested: 0, placed: 0, offPart: [], occluded: [], crossings: 0, leaderHits: 0, overlaps: 0,
                                   plated: [], readoutOverlaps: false, occupancy: 0.9, keepOutHits: 0, outsideSafe: 0,
                                   smallestText: 30, floor: 30, rays: 0, overBudget: false)
        XCTAssertTrue(r.ok)
        r.unlevelRuns = 1
        XCTAssertEqual(r.failures, ["1 leader run(s) nearly but not exactly level"])
    }

    /// 1:1: the readout sits on the scope chip's row, right-aligned, outside the chip's keep-out, and the plate runs to
    /// the bottom of the safe area; the square floor is 0.60.
    func testSquareReadoutSharesTheChipRow() throws {
        let doc = try SolidPlateFixture.document()
        let f = MGSolidPlateLayout.frame(width: 1080, height: 1080, title: SolidPlateFixture.title, scope: SolidPlateFixture.scope(doc),
                                         readout: SolidPlateFixture.readout(doc))
        let box = try XCTUnwrap(f.readout)
        XCTAssertFalse(f.readoutInPlate)
        XCTAssertEqual(box.y + box.height / 2, f.chip.y + f.chip.height / 2, accuracy: 1)
        XCTAssertEqual(box.maxX, f.safe.maxX - 6, accuracy: 0.5)
        XCTAssertFalse(box.intersects(f.chipKeepOut))
        XCTAssertEqual(f.plate.maxY, f.safe.maxY)
        XCTAssertGreaterThanOrEqual(f.plate.y, box.maxY + 30)
        var r = MGSolidPlateReport(requested: 0, placed: 0, offPart: [], occluded: [], crossings: 0, leaderHits: 0, overlaps: 0,
                                   plated: [], readoutOverlaps: false, occupancy: 0.58, keepOutHits: 0, outsideSafe: 0,
                                   smallestText: 28, floor: 28, rays: 0, overBudget: false)
        XCTAssertTrue(r.ok)
        r.occupancyFloor = MGSolidPlateReport.minimumSquareOccupancy
        XCTAssertFalse(r.ok)
    }

    /// Plate stills change pixels only: composing does not touch the document's facts, checks or camera rule.
    func testCompositionKeepsFactsAndTheFramingRule() throws {
        let doc = try SolidPlateFixture.document()
        let before = doc.facts
        let c = MGSolidPlateLayout.compose(document: doc, theme: .paper, width: 1920, height: 1080, title: SolidPlateFixture.title,
                                           scope: SolidPlateFixture.scope(doc), readout: SolidPlateFixture.readout(doc),
                                           labels: SolidPlateFixture.labels(doc))
        XCTAssertEqual(doc.facts, before)
        let shot = MGSolidShot(file: "hero.png", params: doc.defaults, preset: "hero", orbit: 0, highlight: [], margin: 0.8, step: nil,
                               title: nil, caption: nil)
        let h = 1080.0
        let top = (c.frame.plate.y + c.frame.platePadding) / h
        let bottom = (h - (c.frame.plate.maxY - c.frame.platePadding)) / h
        let rule = MGSolidFraming.clearView(doc, shot: shot, aspect: 1920 / h, titleBand: top, captionBand: bottom)
        XCTAssertEqual(c.camera, rule.camera)
    }
}
