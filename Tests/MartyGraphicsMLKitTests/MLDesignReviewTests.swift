// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
@_spi(Experimental) import MartyGraphics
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

    func testAgentAndStagedVisionEachUseOneAmberFocus() throws {
        let agent = try fixture("agent-loop")
        for frame in [0, agent.frameCount - 1] {
            let image = try agent.frame(frame, size: .landscape, theme: .studio, transparent: true)
            XCTAssertEqual(try amberComponents(image, includingRejectOrange: true), 1, "agent frame \(frame)")
        }

        let vision = try fixture("vision-pipeline")
        let plain = try vision.frame(9, size: .landscape, theme: .studio, transparent: true)
        XCTAssertEqual(try amberComponents(plain), 0)
        let staged = try fixture("vision-pipeline") { $0["stageFocus"] = true }
        // Nine frames into each stage the outline reaches full opacity.
        for frame in [9, 49, 89] {
            let image = try staged.frame(frame, size: .landscape, theme: .studio, transparent: true)
            XCTAssertEqual(try amberComponents(image), 1, "vision frame \(frame)")
        }
    }

    func testAttentionCutoffTiesKeepRowOrderAndRenderTheOverflowNote() throws {
        let document = try fixture("attention") {
            $0["scores"] = [2, 1, 0, 0, 0] + Array(repeating: -1, count: 10)
        }
        let actual = try document.frame(document.frameCount - 1, size: .landscape, theme: .studio, transparent: true)
        let expected = try MLBoard(size: .landscape, theme: .studio, transparent: true)
        let unit = expected.unit
        let x = expected.panel.minX + expected.panel.width * 0.60 + 20 * unit
        let y = expected.panel.minY + 120 * unit
        let width = expected.panel.maxX - x - 12 * unit
        let rows = [
            "1  Row 1, col 1  44.02%", "2  Row 1, col 2  16.19%",
            "3  Row 1, col 3  5.96%", "and 2 more tied",
        ]
        // Render the expected labels independently, in the summary region only.
        for (index, label) in rows.enumerated() {
            let centerY = y + (57 + Double(index) * 40) * unit
            expected.text(label, x: x, y: centerY, size: expected.smallText, maxWidth: width,
                          face: .mono, alignment: .left)
        }
        let reference = try XCTUnwrap(expected.context.makeImage())
        let scale = Double(actual.height) / MLStyle.shortSide
        let left = Int((x * scale).rounded(.down))
        let top = Int(((y + 38 * unit) * scale).rounded(.down))
        let bottom = Int(((y + 200 * unit) * scale).rounded(.up))
        func readout(_ image: CGImage) throws -> Data {
            let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
            var result = Data()
            for row in top..<bottom {
                let start = row * image.bytesPerRow + left * 4
                let end = row * image.bytesPerRow + image.width * 4
                result.append(pixels[start..<end])
            }
            return result
        }
        let referencePixels = try readout(reference)
        XCTAssertTrue(referencePixels.contains(where: { $0 > 0 }))
        XCTAssertTrue(try readout(actual) == referencePixels, "the rendered readout must preserve row order and include the tie note")
    }

    private func fixture(_ name: String, edit: ((inout [String: Any]) -> Void)? = nil) throws -> MGMLDocument {
        let source = fixtures.appendingPathComponent("ml-\(name).json")
        let original = try Data(contentsOf: source)
        guard let edit else { return try MGMLKit.check(data: original, mlKit: true).get() }
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var items = try XCTUnwrap(root["items"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        edit(&items[0])
        root["items"] = items
        let data = try JSONSerialization.data(withJSONObject: root)
        return try MGMLKit.check(data: data, mlKit: true).get()
    }

    /// Count disconnected amber regions. Eight-neighbor traversal includes rounded corners.
    private func amberComponents(_ image: CGImage, includingRejectOrange: Bool = false) throws -> Int {
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        var amber: Set<Int> = []
        let width = image.width
        for y in 0..<image.height {
            let row = y * image.bytesPerRow
            for x in 0..<width {
                let start = row + x * 4
                let red = bytes[start], green = bytes[start + 1], blue = bytes[start + 2]
                let focus = red > 213 && (150...212).contains(green) && blue < 68
                let reject = includingRejectOrange && red > 218 && (105...149).contains(green) && blue < 45
                if focus || reject { amber.insert(y * width + x) }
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

    func testFooterBandsStayClearAndScopeFitsItsSingleLine() throws {
        let agent = try fixture("agent-loop")
        let vision = try fixture("vision-pipeline")
        let scope = "Simplified attention · illustrative scores"
        let layouts: [(MGMLSize, MGMLComposition)] = [
            (.portrait, .fullFrame), (.landscape, .fullFrame), (.landscape, .rightColumn),
        ]
        for (size, composition) in layouts {
            for document in [agent, vision] {
                let board = try MLBoard(size: size, theme: .studio, transparent: true, composition: composition)
                let chip = board.scopeChip(scope)
                // The chip follows `MGScopeChipFit` (two faces, 16 u padding when it fits, then 8 u, then a shortened
                // detail). Its drawn words, icon and side padding all fit inside it; the kind is whole, never clipped;
                // and the chip stays inside the header.
                let fit = board.scopeFit(scope)
                let icon = fit.showsIcon ? board.scopeIconSize + board.scopeIconGap : 0
                XCTAssertFalse(fit.clipsKind, "the kind is drawn whole")
                XCTAssertGreaterThanOrEqual(fit.padding, MGScopeChipFit.tightPadding * board.unit)
                XCTAssertLessThanOrEqual(fit.wordsWidth + icon + 2 * fit.padding, chip.width)
                XCTAssertLessThanOrEqual(chip.maxX, board.headerArea.maxX)
                let item = try XCTUnwrap(document.items.first)
                switch item.content {
                case .agent(let state): board.agent(state)
                case .vision(let state): board.vision(state, frame: document.frameCount - 1)
                default: return XCTFail("Unexpected footer fixture")
                }
                let gap = try XCTUnwrap(board.footerClearanceBand)
                let image = try XCTUnwrap(board.context.makeImage())
                let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
                let scale = Double(min(size.width, size.height)) / MLStyle.shortSide
                // Skip the antialiased boundary pixel of each adjacent area.
                let start = Int((gap.lowerBound * scale).rounded(.up)) + 1
                let end = Int((gap.upperBound * scale).rounded(.down)) - 1
                XCTAssertGreaterThan(end, start)
                let sample = bytes[(start * image.bytesPerRow)..<(end * image.bytesPerRow)]
                XCTAssertTrue(sample.allSatisfy { $0 == 0 }, "Diagram and footer must be separated")
            }
        }
    }

    func testNarrowRGBCellsStackAtTheTypeFloorWithoutOverlapping() throws {
        let board = try MLBoard(size: .landscape, theme: .studio, transparent: true)
        let expected = try MLBoard(size: .landscape, theme: .studio, transparent: true)
        let channels = [["255", "254", "253"], ["100", "200", "123"]]
        for (index, rgb) in channels.enumerated() {
            let cell = CGRect(x: 200 + Double(index) * 80, y: 220, width: 72, height: 94)
            let fullWidth = board.textWidth(rgb.joined(separator: " "), size: board.smallText, face: .mono)
            XCTAssertGreaterThan(fullWidth, cell.width)
            board.pixelChannels(rgb, in: cell)
            let pitch = expected.smallText * 1.15
            for (line, channel) in rgb.enumerated() {
                let y = cell.midY + Double(line - 1) * pitch
                expected.singleLine(channel, x: cell.midX, y: y, size: expected.smallText)
            }
        }
        func pixels(_ board: MLBoard) throws -> Data {
            let image = try XCTUnwrap(board.context.makeImage())
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let expectedPixels = try pixels(expected)
        XCTAssertTrue(expectedPixels.contains(where: { $0 > 0 }))
        XCTAssertTrue(try pixels(board) == expectedPixels, "All RGB channels must fit without touching the adjacent cell")
    }

    func testWideTokenChipsWrapInsideTheCard() throws {
        let board = try MLBoard(size: .landscape, theme: .studio, transparent: true)
        let card = CGRect(x: 230, y: 210, width: 86, height: 150)
        let token = "a token wider than the entire card"
        XCTAssertGreaterThan(board.chipWidth(token), card.width)
        let used = board.tokens([token, "yes"], in: card, role: .accent)
        XCTAssertGreaterThan(used, MLStyle.tokenHeight)
        XCTAssertLessThanOrEqual(used, card.height)
        let image = try XCTUnwrap(board.context.makeImage())
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        let scale = Double(image.height) / MLStyle.shortSide
        let left = Int((card.minX * scale).rounded(.down))
        let right = Int((card.maxX * scale).rounded(.up))
        let top = Int((card.minY * scale).rounded(.down))
        let bottom = Int((card.maxY * scale).rounded(.up))
        var activeRows = 0
        for y in 0..<image.height {
            let row = y * image.bytesPerRow
            for x in 0..<image.width where bytes[row + x * 4 + 3] != 0 {
                guard (left..<right).contains(x), (top..<bottom).contains(y) else {
                    return XCTFail("A token painted outside the card at \(x), \(y)")
                }
                activeRows += 1
                break
            }
            let outsideRight = bytes[(row + right * 4)..<(row + image.width * 4)]
            XCTAssertTrue(outsideRight.allSatisfy { $0 == 0 }, "A token crossed the right edge at row \(y)")
        }
        XCTAssertGreaterThan(activeRows, Int(MLStyle.tokenHeight * scale), "Both token rows must render")
    }

    func testReviewCardTitleContentAndCaptionSlotsDoNotOverlap() throws {
        let vision = try fixture("vision-pipeline")
        let picture = try fixture("picture-to-numbers")
        let layouts: [(MGMLSize, MGMLComposition)] = [
            (.portrait, .fullFrame), (.landscape, .fullFrame), (.landscape, .rightColumn),
        ]
        for (size, composition) in layouts {
            for document in [vision, picture] {
                let board = try MLBoard(size: size, theme: .studio, transparent: true, composition: composition)
                let item = try XCTUnwrap(document.items.first)
                let frame = document.frameCount - 1
                switch item.content {
                case .vision(let diagram):
                    board.vision(diagram, frame: frame)
                    XCTAssertEqual(board.reviewedCards.count, 7)
                case .picture(let diagram):
                    board.picture(diagram, frame: frame)
                    XCTAssertEqual(board.reviewedCards.count, 1)
                default: return XCTFail("Unexpected card fixture")
                }
                for slot in board.reviewedCards {
                    XCTAssertTrue(board.panel.insetBy(dx: -0.01, dy: -0.01).contains(slot.card))
                    if let gap = board.footerClearanceBand {
                        XCTAssertLessThanOrEqual(slot.card.maxY, gap.lowerBound + 0.01)
                    }
                    XCTAssertTrue(slot.card.contains(slot.title))
                    XCTAssertTrue(slot.card.contains(slot.content))
                    XCTAssertFalse(slot.title.intersects(slot.content))
                    if let caption = slot.caption {
                        XCTAssertTrue(slot.card.contains(caption))
                        XCTAssertFalse(slot.title.intersects(caption))
                        XCTAssertFalse(slot.content.intersects(caption))
                    }
                }
            }
        }
    }

    func testLandscapePictureRGBTextHasTwelveUnitSideInsets() throws {
        let document = try fixture("picture-to-numbers")
        guard case .picture(let picture) = document.items.first?.content else {
            return XCTFail("Missing picture fixture")
        }
        let board = try MLBoard(size: .landscape, theme: .studio, transparent: true)
        board.picture(picture, frame: document.frameCount - 1)
        XCTAssertEqual(board.smallText, 30 * board.unit, accuracy: 0.001)
        XCTAssertFalse(board.reviewedPixelCells.isEmpty)
        let minimum = 12 * board.unit
        for (cell, channels) in board.reviewedPixelCells {
            let label = channels.joined(separator: " ")
            let width = board.textWidth(label, size: board.smallText, face: .mono)
            let inset = (Double(cell.width) - width) / 2
            XCTAssertGreaterThanOrEqual(inset, minimum - 0.001, "Landscape RGB readout: \(label)")
        }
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
