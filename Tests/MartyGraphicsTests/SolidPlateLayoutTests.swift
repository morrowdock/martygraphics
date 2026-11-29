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
            XCTAssertGreaterThanOrEqual(r.occupancy, MGSolidPlateReport.minimumOccupancy, s.name)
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
