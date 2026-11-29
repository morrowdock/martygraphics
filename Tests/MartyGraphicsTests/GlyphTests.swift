// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The design v2 glyph set (`MGGlyph`) against the fixture the web renderer's port also reads
/// (tools/web-renderer/parity/glyphs.json).
final class GlyphTests: XCTestCase {
    struct Entry: Decodable { let polylines: [[[Double]]], circle: Bool, halfFill: Bool, spokenName: String, statusRole: String? }
    struct Fixture: Decodable {
        let glyphs: [String: Entry]
        let strokeWidth: [[Double]], statusSize: [[Double]], statusGap: [[Double]]
        let scopeParts: [[String?]], scopeIcon: [[String]]
    }

    static func fixture() throws -> Fixture {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("tools/web-renderer/parity/glyphs.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testGlyphSetMatchesTheSharedFixture() throws {
        let fx = try Self.fixture()
        XCTAssertEqual(Set(fx.glyphs.keys), Set(MGGlyph.allCases.map(\.rawValue)))
        for glyph in MGGlyph.allCases {
            let entry = try XCTUnwrap(fx.glyphs[glyph.rawValue])
            let shape = glyph.shape
            XCTAssertEqual(shape.polylines.map { $0.map { [$0.x, $0.y] } }, entry.polylines, glyph.rawValue)
            XCTAssertEqual(shape.circle, entry.circle, glyph.rawValue)
            XCTAssertEqual(shape.halfFill, entry.halfFill, glyph.rawValue)
            XCTAssertEqual(glyph.spokenName, entry.spokenName, glyph.rawValue)
            XCTAssertEqual(glyph.statusRole?.rawValue, entry.statusRole, glyph.rawValue)
            XCTAssertFalse(glyph.spokenName.isEmpty)
        }
        for pair in fx.strokeWidth { XCTAssertEqual(MGGlyph.strokeWidth(size: pair[0]), pair[1]) }
        for pair in fx.statusSize { XCTAssertEqual(MGGlyph.statusSize(textSize: pair[0]), pair[1]) }
        for pair in fx.statusGap { XCTAssertEqual(MGGlyph.statusGap(textSize: pair[0]), pair[1]) }
        for row in fx.scopeParts {
            let parts = MGGlyph.scopeParts(row[0] ?? "")
            XCTAssertEqual(parts.kind, row[1] ?? "")
            XCTAssertEqual(parts.detail, row[2])
        }
        for row in fx.scopeIcon { XCTAssertEqual(MGGlyph.scopeIcon(kind: row[0]).rawValue, row[1]) }
    }

    /// ML Reject is `negative` red in both modern themes: the ✕ and its arrow (Studio #E24947, Paper #C2272D).
    func testRejectIsNegativeRed() throws {
        let role = try XCTUnwrap(MGGlyph.cross.statusRole)
        XCTAssertEqual(MGTheme.studio.color(role), MGTheme.hex(0xE24947))
        XCTAssertEqual(MGTheme.paper.color(role), MGTheme.hex(0xC2272D))
        XCTAssertEqual(MGGlyph.check.statusRole, .good)
    }

    /// Every glyph stays inside its box, so it can sit beside text of any face at one weight.
    func testGlyphPathsStayInTheirBox() {
        let box = CGRect(x: 20, y: 30, width: 40, height: 40)
        for glyph in MGGlyph.allCases {
            let paths = glyph.paths(in: box)
            XCTAssertTrue(box.contains(paths.stroke.boundingBoxOfPath), glyph.rawValue)
            if let fill = paths.fill { XCTAssertTrue(box.contains(fill.boundingBoxOfPath), glyph.rawValue) }
            XCTAssertEqual(paths.fill != nil, glyph.shape.halfFill)
        }
    }
}
