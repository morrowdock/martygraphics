// SPDX-License-Identifier: Apache-2.0
import Foundation
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// The scope chip fit rule (`MGScopeChipFit`), shared by the board chip and the ML chip, with a fixed-advance measure
/// (10 px a character) so the geometry is exact. Foundation only.
final class ScopeChipFitTests: XCTestCase {
    static let kind = "Sampled"
    static let detail = "supplied points"

    /// 10 px a character for the kind, " · " and the detail.
    static func measure(_ detail: String?) -> Double {
        Double((kind + (detail.map { " · " + $0 } ?? "")).count) * 10
    }

    static func fit(band: Double, detail: String? = ScopeChipFitTests.detail) -> MGScopeChipFit {
        MGScopeChipFit.fit(detail: detail, band: band, unit: 1, iconSize: 30, iconGap: 10, measure: measure)
    }

    /// Words 250 px ("Sampled · supplied points"), icon 30 + 10: 16 u padding needs 322 px, 8 u needs 306 px.
    func testThePlateGeometryWhenItFits() {
        let f = Self.fit(band: 322)
        XCTAssertEqual(f, MGScopeChipFit(padding: 16, showsIcon: true, detail: Self.detail, wordsWidth: 250, width: 322,
                                         clipsKind: false))
    }

    func testThePaddingStepsDownBeforeTheDetailShortens() {
        let f = Self.fit(band: 321)
        XCTAssertEqual(f.padding, 8)
        XCTAssertEqual(f.detail, Self.detail, "the whole detail at 8 u")
        XCTAssertEqual(f.width, 306)
        XCTAssertEqual(Self.fit(band: 306).detail, Self.detail)
    }

    func testOnlyTheDetailShortensWithAnEllipsis() {
        // 305 px: one character must go, and "…" takes its place: "Sampled · supplied poin…" is 240 px of words.
        let f = Self.fit(band: 305)
        XCTAssertEqual(f.padding, 8)
        XCTAssertTrue(f.showsIcon)
        XCTAssertEqual(f.detail, "supplied poin…")
        XCTAssertEqual(f.wordsWidth, 240)
        XCTAssertLessThanOrEqual(f.width, 305)
        // A cut at a space drops the space before the ellipsis: "supplied…" (190 px of words, 246 px of chip).
        XCTAssertEqual(Self.fit(band: 246).detail, "supplied…")
        XCTAssertEqual(Self.fit(band: 176).detail, "s…")
        // Down to the ellipsis alone ("Sampled · …", 110 px of words, 166 px of chip), then no detail.
        XCTAssertEqual(Self.fit(band: 170).detail, "…")
        let kindOnly = Self.fit(band: 150)
        XCTAssertNil(kindOnly.detail)
        XCTAssertTrue(kindOnly.showsIcon)
        XCTAssertEqual(kindOnly.wordsWidth, 70)
        XCTAssertEqual(kindOnly.width, 126)
    }

    func testTheKindNeverShortensAndTheChipNeverDisappears() {
        // Without the icon the kind alone needs 70 + 16 = 86 px.
        let noIcon = Self.fit(band: 100)
        XCTAssertFalse(noIcon.showsIcon)
        XCTAssertNil(noIcon.detail)
        XCTAssertEqual(noIcon.wordsWidth, 70)
        XCTAssertEqual(noIcon.width, 86)
        XCTAssertFalse(noIcon.clipsKind)
        // Narrower than the kind: the chip takes the band and clips the kind; it is never wider than the band.
        let clipped = Self.fit(band: 60)
        XCTAssertTrue(clipped.clipsKind)
        XCTAssertEqual(clipped.width, 60)
        XCTAssertEqual(clipped.wordsWidth, 70, "the kind is measured whole, never cut")
        XCTAssertEqual(Self.fit(band: -5).width, 0)
    }

    func testAKindWithNoDetail() {
        let f = Self.fit(band: 400, detail: nil)
        XCTAssertEqual(f, MGScopeChipFit(padding: 16, showsIcon: true, detail: nil, wordsWidth: 70, width: 142, clipsKind: false))
    }

    /// Every band from 0 to 400 px: the chip never passes the band, the words never shorten the kind, and the steps
    /// come in order (a wider band never gives less padding or a shorter detail).
    func testEveryBandKeepsTheRule() {
        var last: MGScopeChipFit?
        for band in 0...400 {
            let f = Self.fit(band: Double(band))
            XCTAssertLessThanOrEqual(f.width, Double(band), "band \(band)")
            XCTAssertGreaterThanOrEqual(f.wordsWidth, 70, "band \(band)")
            if !f.clipsKind { XCTAssertLessThanOrEqual(f.wordsWidth + (f.showsIcon ? 40 : 0) + 2 * f.padding, f.width) }
            if let last {
                XCTAssertGreaterThanOrEqual(f.padding, last.padding, "band \(band)")
                XCTAssertGreaterThanOrEqual(f.wordsWidth, last.wordsWidth, "band \(band)")
            }
            last = f
        }
    }
}
