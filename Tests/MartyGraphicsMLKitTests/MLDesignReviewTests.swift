// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import MartyGraphics
import XCTest
@testable import MartyGraphicsMLKit

final class MLDesignReviewTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples/Explainers")

    func testReviewFramesAndScopeClearance() throws {
        let destination = ProcessInfo.processInfo.environment["MG_ML_REVIEW_DIR"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        if let destination {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        }
        let layouts: [(String, MGMLSize, MGMLComposition)] = [
            ("portrait", .portrait, .fullFrame), ("landscape", .landscape, .fullFrame),
            ("presenter", .landscape, .rightColumn),
        ]
        let names = ["picture-to-numbers", "attention", "generation-loop", "agent-loop", "vision-pipeline"]
        for name in names {
            let source = fixtures.appendingPathComponent("ml-\(name).json")
            let document = try MGMLKit.check(data: Data(contentsOf: source), mlKit: true).get()
            let last = document.frameCount - 1
            for theme in [MGMLTheme.studio, .paper] {
                for (layout, size, composition) in layouts {
                    let id = "ml-\(theme.rawValue)-\(name)-\(layout)"
                    let alpha = try document.frame(last, size: size, theme: theme.palette,
                                                   transparent: true, composition: composition)
                    try assertScopeClearance(alpha, size: size, composition: composition, message: id)
                    guard let destination else { continue }
                    let opaque = try document.frame(last, size: size, theme: theme.palette,
                                                    composition: composition)
                    try MGMLDocument.writePNG(opaque, to: destination.appendingPathComponent(id + ".png"))
                    try MGMLDocument.writePNG(alpha, to: destination.appendingPathComponent(id + "-alpha.png"))
                }
            }
        }
    }

    func testDefaultAndClassicThemeSelectionKeepsFactsAndTiming() throws {
        let source = fixtures.appendingPathComponent("ml-attention.json")
        let data = try Data(contentsOf: source)
        let result = MGMLKit.check(data: data, mlKit: true)
        let document = try result.get()
        let report = MGMLKit.report(result)
        XCTAssertEqual(document.frameCount, 150)
        let automatic = try document.frame(149, size: .landscape)
        let studio = try document.frame(149, size: .landscape, theme: .studio)
        let paper = try document.frame(149, size: .landscape, theme: .paper)
        let classic = try document.frame(149, size: .landscape, theme: .mlClassic)
        let alias = try document.frame(149, size: .landscape, theme: .mlBoard)
        func bytes(_ image: CGImage) throws -> Data { try XCTUnwrap(image.dataProvider?.data) as Data }
        let studioBytes = try bytes(studio)
        let classicBytes = try bytes(classic)
        XCTAssertTrue(try bytes(automatic) == studioBytes)
        XCTAssertTrue(try bytes(paper) != studioBytes)
        XCTAssertTrue(classicBytes != studioBytes)
        XCTAssertTrue(try bytes(alias) == classicBytes)
        XCTAssertEqual(MGMLKit.report(result), report)
    }

    func testClassicPictureFramePinsSourcePixelBytesAndPlacement() throws {
        let source = fixtures.appendingPathComponent("ml-picture-to-numbers.json")
        let document = try MGMLKit.check(data: Data(contentsOf: source), mlKit: true).get()
        let image = try document.frame(0, size: .landscape, theme: .mlClassic, transparent: true)
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        // Frame zero paints the ungridded source at the Classic input-image position.
        let pins: [(Int, Int, [UInt8])] = [
            (282, 269, [140, 193, 221, 255]),
            (489, 477, [109, 63, 46, 255]),
            (569, 492, [193, 128, 79, 255]),
            (20, 20, [0, 0, 0, 0]),
        ]
        for (x, y, expected) in pins {
            let offset = y * image.bytesPerRow + x * 4
            XCTAssertEqual(Array(data[offset..<(offset + 4)]), expected, "Classic frame zero at \(x),\(y)")
        }
    }

    func testGenerationOnlyHighlightsTheNewestGeneratedToken() throws {
        let source = fixtures.appendingPathComponent("ml-generation-loop.json")
        let document = try MGMLKit.check(data: Data(contentsOf: source), mlKit: true).get()
        guard case .generation(let generation) = document.items.first?.content else { return XCTFail("Missing generation") }
        XCTAssertGreaterThanOrEqual(generation.steps.count, 2)
        let frames = (1...generation.steps.count).map { count in
            MLGeneration.introFrames + count * MLGeneration.stepFrames - 1
        }
        for frame in frames {
            let image = try document.frame(frame, size: .landscape, theme: .studio, transparent: true)
            XCTAssertEqual(try amberComponents(image), 1, "generation frame \(frame)")
        }
    }

    /// Count disconnected amber regions. Eight-neighbor traversal includes rounded corners.
    private func amberComponents(_ image: CGImage) throws -> Int {
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        var amber: Set<Int> = []
        let width = image.width
        for y in 0..<image.height {
            let row = y * image.bytesPerRow
            for x in 0..<width {
                let start = row + x * 4
                let red = bytes[start], green = bytes[start + 1], blue = bytes[start + 2]
                if red > 213, (150...212).contains(green), blue < 68 { amber.insert(y * width + x) }
            }
        }
        var count = 0
        while let start = amber.first {
            count += 1
            amber.remove(start)
            var pending = [start]
            while let pixel = pending.popLast() {
                let x = pixel % width
                let y = pixel / width
                for row in max(0, y - 1)...min(image.height - 1, y + 1) {
                    for column in max(0, x - 1)...min(width - 1, x + 1) {
                        let index = row * width + column
                        if amber.remove(index) != nil { pending.append(index) }
                    }
                }
            }
        }
        return count
    }

    private func assertScopeClearance(_ image: CGImage, size: MGMLSize, composition: MGMLComposition,
                                      message: String) throws {
        let layout = try MLBoard(size: size, theme: .studio, transparent: true, composition: composition)
        let scale = Double(min(size.width, size.height)) / MLStyle.shortSide
        let alpha = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(alpha.count, image.bytesPerRow * image.height, message)
        func anyInk(in rows: Range<Int>) -> Bool {
            for y in rows {
                let base = y * image.bytesPerRow
                for x in 0..<image.width where alpha[base + x * 4 + 3] > 0 { return true }
            }
            return false
        }
        let top = Int((layout.scopeTop * scale).rounded(.down))
        // Include a one-unit outline beyond the fill before measuring the empty 24-unit band.
        let end = (layout.scopeTop + layout.scopeHeight + layout.unit) * scale
        let outer = Int(end.rounded(.up))
        let clearance = Int((layout.scopeClearance * scale).rounded())
        XCTAssertTrue(anyInk(in: top..<outer), "Missing scope chip: \(message)")
        XCTAssertFalse(anyInk(in: outer..<(outer + clearance)), "Objects entered the scope keep-out: \(message)")
        XCTAssertTrue(anyInk(in: (outer + clearance)..<image.height), "Missing board content: \(message)")
    }
}
