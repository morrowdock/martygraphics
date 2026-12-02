// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The design v2 chrome geometry (`MGScopeChipFit.fit`, `band` and `frame`; `MGFrameGrid.captionBar`) against the
/// fixture the web port also reads (tools/web-renderer/parity/chrome.json). Foundation only, so it runs on Linux too.
/// `BoardExportTests.testExportLayoutMatchesTheSharedFixture` checks the fixture's export layouts on macOS.
final class FrameChromeTests: XCTestCase {
    struct Rect: Decodable { let x: Double, y: Double, width: Double, height: Double }
    struct Fit: Decodable {
        let padding: Double, showsIcon: Bool, detail: String?, wordsWidth: Double, width: Double, clipsKind: Bool
    }
    struct FitCase: Decodable { let band: Double, detail: String?, fit: Fit }
    struct FitTable: Decodable { let kind: String, unit: Double, iconSize: Double, iconGap: Double, cases: [FitCase] }
    struct FrameCase: Decodable {
        let name: String, unit: Double, safe: Rect, caption: Double, leading: Bool, fitWidth: Double, band: Double, frame: Rect
    }
    struct FrameTable: Decodable { let cases: [FrameCase] }
    struct Parts: Decodable {
        let pill: Rect, badgeFont: Double, ticks: [Rect], doneTicks: Int
        let wordmarkX: Double, wordmarkY: Double, wordmarkTrailing: Bool, textX: Double, textY: Double
    }
    struct BarCase: Decodable {
        let name: String, bar: Rect, unit: Double, width: Double, height: Double, step: Int, steps: Int, parts: Parts
    }
    struct BarTable: Decodable { let cases: [BarCase] }
    struct Fixture: Decodable { let chipFit: FitTable, chipFrame: FrameTable, captionBar: BarTable }

    static func fixture() throws -> Fixture {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("tools/web-renderer/parity/chrome.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func rect(_ r: Rect) -> MGAnnotationRect { MGAnnotationRect(x: r.x, y: r.y, width: r.width, height: r.height) }

    static func assertRect(_ a: MGAnnotationRect, _ b: Rect, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: 1e-9, "\(name) x", file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: 1e-9, "\(name) y", file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-9, "\(name) width", file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 1e-9, "\(name) height", file: file, line: line)
    }

    /// The fit rule with a fixed measure: 10 px per character of the kind, " · " and the detail.
    func testScopeChipFitMatchesTheSharedFixture() throws {
        let table: FitTable = try Self.fixture().chipFit
        XCTAssertGreaterThanOrEqual(table.cases.count, 10)
        let kind: String = table.kind
        let measure: (String?) -> Double = { detail in Double((kind + (detail.map { " · " + $0 } ?? "")).count) * 10 }
        for c in table.cases {
            let fit = MGScopeChipFit.fit(detail: c.detail, band: c.band, unit: table.unit, iconSize: table.iconSize,
                                         iconGap: table.iconGap, measure: measure)
            let want = MGScopeChipFit(padding: c.fit.padding, showsIcon: c.fit.showsIcon, detail: c.fit.detail,
                                      wordsWidth: c.fit.wordsWidth, width: c.fit.width, clipsKind: c.fit.clipsKind)
            XCTAssertEqual(fit, want, "band \(c.band)")
        }
    }

    /// The chip's band and frame: whole pixels, 1 u inside the safe area's sides and top, leading in 9:16.
    func testScopeChipFrameMatchesTheSharedFixture() throws {
        let cases: [FrameCase] = try Self.fixture().chipFrame.cases
        XCTAssertGreaterThanOrEqual(cases.count, 6)
        for c in cases {
            let safe: MGAnnotationRect = Self.rect(c.safe)
            XCTAssertEqual(MGScopeChipFit.band(safe: safe, unit: c.unit), c.band, accuracy: 1e-9, c.name)
            let height: Double = MGFrameGrid.scopeChipHeight(caption: c.caption)
            let frame = MGScopeChipFit.frame(width: c.fitWidth, height: height, safe: safe, unit: c.unit, leading: c.leading)
            Self.assertRect(frame, c.frame, c.name)
            XCTAssertGreaterThanOrEqual(frame.x - c.unit, safe.x - 1e-9, "\(c.name): the outline stays inside")
            XCTAssertLessThanOrEqual(frame.maxX + c.unit, safe.maxX + 1e-9, "\(c.name): the outline stays inside")
            XCTAssertGreaterThanOrEqual(frame.y - c.unit, safe.y - 1e-9, "\(c.name): the outline stays inside")
        }
    }

    /// The caption bar's parts: the badge, one tick per step (done and current first), the wordmark and the text.
    func testCaptionBarMatchesTheSharedFixture() throws {
        let cases: [BarCase] = try Self.fixture().captionBar.cases
        XCTAssertGreaterThanOrEqual(cases.count, 5)
        for c in cases {
            let bar: MGAnnotationRect = Self.rect(c.bar)
            let parts = MGFrameGrid.captionBar(bar, unit: c.unit, width: c.width, height: c.height, step: c.step,
                                               steps: c.steps)
            Self.assertRect(parts.pill, c.parts.pill, "\(c.name) pill")
            XCTAssertEqual(parts.badgeFont, c.parts.badgeFont, c.name)
            XCTAssertEqual(parts.ticks.count, c.steps, "\(c.name): one tick per step")
            XCTAssertEqual(parts.ticks.count, c.parts.ticks.count, c.name)
            for (index, pair) in zip(parts.ticks, c.parts.ticks).enumerated() {
                Self.assertRect(pair.0, pair.1, "\(c.name) tick \(index)")
                XCTAssertGreaterThan(pair.0.x, parts.pill.maxX, "\(c.name): ticks follow the badge")
                XCTAssertLessThanOrEqual(pair.0.maxX, bar.maxX, "\(c.name): ticks stay in the bar")
            }
            XCTAssertEqual(parts.doneTicks, c.parts.doneTicks, c.name)
            XCTAssertEqual(parts.wordmarkX, c.parts.wordmarkX, accuracy: 1e-9, c.name)
            XCTAssertEqual(parts.wordmarkY, c.parts.wordmarkY, accuracy: 1e-9, c.name)
            XCTAssertEqual(parts.wordmarkTrailing, c.parts.wordmarkTrailing, c.name)
            XCTAssertEqual(parts.textX, c.parts.textX, accuracy: 1e-9, c.name)
            XCTAssertEqual(parts.textY, c.parts.textY, accuracy: 1e-9, c.name)
        }
    }
}
