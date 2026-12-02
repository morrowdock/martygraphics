// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The shared design v2 frame grid (`MGFrameGrid`) against the fixture the web renderer's port also reads
/// (tools/web-renderer/parity/frame-grid.json), and every surface that places chrome against the grid.
final class FrameGridTests: XCTestCase {
    struct Rect: Decodable, Equatable { let x: Double, y: Double, width: Double, height: Double }
    struct Layer: Decodable { let layer: String, outset: Double, radius: Double }
    struct Case: Decodable {
        let width: Double, height: Double, presenter: Bool, format: String, unit: Double
        let safe: Rect
        let type: [String: Double]
        let scopeChipHeight: Double, readoutHeight: Double, scopeKeepOut: Double, readoutReach: Double, exportCaption: Double
        let readoutLayers: [Layer]
    }
    struct Fixture: Decodable { let cases: [Case] }

    static func fixture() throws -> Fixture {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("tools/web-renderer/parity/frame-grid.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testGridMatchesTheSharedFixture() throws {
        let cases = try Self.fixture().cases
        XCTAssertGreaterThanOrEqual(cases.count, 8)
        for c in cases {
            let name = "\(c.width)x\(c.height) presenter \(c.presenter)"
            let u = MGFrameGrid.unit(width: c.width, height: c.height)
            let format = MGFrameGrid.format(width: c.width, height: c.height)
            XCTAssertEqual(format.rawValue, c.format, name)
            XCTAssertEqual(u, c.unit, name)
            let s = MGFrameGrid.safeArea(width: c.width, height: c.height, unit: u, presenter: c.presenter)
            XCTAssertEqual(Rect(x: s.x, y: s.y, width: s.width, height: s.height), c.safe, name)
            let t = MGFrameGrid.type(format, unit: u)
            let sizes: [String: Double] = [
                "title": t.title, "titleLine": t.titleLine, "step": t.step, "stepLine": t.stepLine,
                "label": t.label, "labelLine": t.labelLine, "value": t.value, "valueLine": t.valueLine,
                "caption": t.caption, "captionLine": t.captionLine, "floor": t.floor,
            ]
            XCTAssertEqual(sizes, c.type, name)
            XCTAssertEqual(MGFrameGrid.scopeChipHeight(caption: t.caption), c.scopeChipHeight, name)
            XCTAssertEqual(MGFrameGrid.readoutHeight(value: t.value), c.readoutHeight, name)
            XCTAssertEqual(MGFrameGrid.scopeKeepOut(unit: u), c.scopeKeepOut, name)
            XCTAssertEqual(MGFrameGrid.readoutReach(unit: u), c.readoutReach, name)
            XCTAssertEqual(MGFrameGrid.exportCaption(unit: u), c.exportCaption, name)
            let layers = MGFrameGrid.readoutLayers(unit: u)
            XCTAssertEqual(layers.map(\.layer.rawValue), c.readoutLayers.map(\.layer), name)
            XCTAssertEqual(layers.map(\.outset), c.readoutLayers.map(\.outset), name)
            XCTAssertEqual(layers.map(\.radius), c.readoutLayers.map(\.radius), name)
        }
    }

    /// The board, its export, the ML boards (through `boardSafeArea`) and the plate stills read one safe area.
    func testEverySurfaceUsesTheGridSafeArea() throws {
        for c in try Self.fixture().cases {
            let size = CGSize(width: c.width, height: c.height)
            let u = MGFrameGrid.unit(width: c.width, height: c.height)
            let board = MGTheme.boardSafeArea(size: size, unit: CGFloat(u), presenter: c.presenter)
            XCTAssertEqual(Rect(x: Double(board.minX), y: Double(board.minY), width: Double(board.width), height: Double(board.height)), c.safe)
            guard !c.presenter else { continue }
            let plate = MGSolidPlateFrame.safeArea(width: c.width, height: c.height, unit: u)
            XCTAssertEqual(Rect(x: plate.x, y: plate.y, width: plate.width, height: plate.height), c.safe)
            let type = MGSolidPlateFrame.type(MGSolidPlateFrame.format(width: c.width, height: c.height), unit: u)
            XCTAssertEqual(type.title, c.type["title"])
            XCTAssertEqual(type.caption, c.type["caption"])
            XCTAssertEqual(type.floor, c.type["floor"])
            XCTAssertEqual(MGBoardExport.titlePoints(size: size, unit: CGFloat(u)), CGFloat(c.type["title"] ?? 0))
        }
    }
}
