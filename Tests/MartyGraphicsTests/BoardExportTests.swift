// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@_spi(Experimental) @testable import MartyGraphics

final class BoardExportTests: XCTestCase {
    func testClassicExportTitleLeavesTheBoardRectUnchanged() throws {
        let export = try MGBoardExport(scene: scene(), preset: .lesson, burnCaptions: false)
        let layout = try export.layout(theme: .classic)
        XCTAssertTrue(layout.title.isEmpty)
        XCTAssertEqual(layout.board, CGRect(x: 96, y: 161, width: 1728, height: 855))
    }

    /// The export's chrome layout against the fixture the web port also checks (tools/web-renderer/parity/chrome.json,
    /// `export`): scenes whose title and captions take a known number of lines in any font ("One.", a caption with a
    /// line feed, a one-word title), so the safe area, title band, scope band, caption bar and board are fixed numbers.
    func testExportLayoutMatchesTheSharedFixture() throws {
        struct Rect: Decodable { let x: Double, y: Double, width: Double, height: Double }
        struct Layout: Decodable { let safe: Rect, title: Rect, scopeSafe: Rect, bar: Rect, board: Rect, lineHeight: Double }
        struct Case: Decodable {
            let name: String, preset: String, theme: String, burnCaptions: Bool, scene: String
            let lineCounts: [Int], titleLines: Int, layout: Layout
        }
        struct Table: Decodable { let cases: [Case] }
        struct Fixture: Decodable { let export: Table }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("tools/web-renderer/parity/chrome.json"))
        let cases: [Case] = try JSONDecoder().decode(Fixture.self, from: data).export.cases
        XCTAssertGreaterThanOrEqual(cases.count, 5)
        for c in cases {
            let scene = try MGParser.scene(data: Data(c.scene.utf8)).get()
            let preset = try XCTUnwrap(MGExportPreset.named(c.preset), c.name)
            let theme: MGTheme = c.theme == "classic" ? .classic : (c.theme == "paper" ? .paper : .studio)
            let layout = try MGBoardExport(scene: scene, preset: preset, burnCaptions: c.burnCaptions).layout(theme: theme)
            let pairs: [(CGRect, Rect, String)] = [(layout.safe, c.layout.safe, "safe"), (layout.title, c.layout.title, "title"),
                                                   (layout.scopeSafe, c.layout.scopeSafe, "scopeSafe"),
                                                   (layout.bar, c.layout.bar, "bar"), (layout.board, c.layout.board, "board")]
            for (got, want, what) in pairs {
                XCTAssertEqual(Double(got.minX), want.x, accuracy: 1e-9, "\(c.name) \(what) x")
                XCTAssertEqual(Double(got.minY), want.y, accuracy: 1e-9, "\(c.name) \(what) y")
                XCTAssertEqual(Double(got.width), want.width, accuracy: 1e-9, "\(c.name) \(what) width")
                XCTAssertEqual(Double(got.height), want.height, accuracy: 1e-9, "\(c.name) \(what) height")
            }
            XCTAssertEqual(Double(layout.lineHeight), c.layout.lineHeight, accuracy: 1e-9, c.name)
            XCTAssertEqual(layout.lines.map(\.count), c.lineCounts, c.name)
            XCTAssertEqual(layout.titleLines.count, c.titleLines, c.name)
        }
    }

    @MainActor func testPhaseFiveFullChromeReview() throws {
        let json = """
        {"v":1,"title":"Compare two measurements","world":{"w":12,"h":8},
        "items":[{"id":"plot","k":"plot","at":[2,2],"w":8,"h":4,"xr":[0,4],"yr":[0,4],"pts":[[0,0],[2,2],[4,3]],"label":"Measured series"},
        {"id":"readout","k":"text","at":[6,7.25],"text":"Measured value: 3 N"},
        {"id":"status","k":"text","at":[6,1],"text":"✓ Accepted     ✕ Outside range"}],
        "steps":[{"say":"Compare the measurements at the two marked positions.","focus":"plot"}]}
        """
        let scene = try MGParser.scene(data: Data(json.utf8)).get()
        for preset in [MGExportPreset.shorts, .lesson] {
            let export = try MGBoardExport(scene: scene, preset: preset, burnCaptions: true)
            let layout = try export.layout()
            XCTAssertEqual(layout.title.minY, layout.safe.minY)
            XCTAssertEqual(layout.title.height, preset.name == "shorts" ? 184 : 96)
            if preset.name == "shorts" {
                XCTAssertEqual(layout.titleLines.count, 2)
                XCTAssertEqual(layout.titleLines.joined(separator: " "), scene.title)
                XCTAssertEqual(layout.scopeSafe.minY - layout.title.maxY, 16)
            } else {
                XCTAssertGreaterThanOrEqual(layout.scopeSafe.minX - layout.title.maxX, 12)
            }
            let readout = try XCTUnwrap(scene.item("readout"))
            XCTAssertEqual(MGCanvasRenderer.focusOpacity(readout, focusID: "plot", theme: .paper), 1)
            XCTAssertFalse(layout.title.intersects(layout.board))
            XCTAssertFalse(layout.board.intersects(layout.bar))
            var theme = MGTheme.studio
            theme.fitBoardTypography(layout.size)
            let size = MGCanvasRenderer.labelPointSize(theme)
            let request = MGLayout.LabelRequest(id: "arrow", anchor: CGPoint(x: layout.board.midX, y: layout.board.minY + 12),
                                                direction: CGVector(dx: 0, dy: -1),
                                                size: CGSize(width: 8 * size, height: 1.25 * size), clearance: 12)
            var options = MGLabelLayout.Options()
            options.keepInsideBounds = true
            let placement = MGLabelLayout.place([request], obstacles: [], bounds: layout.board, options: options)
            let label = try XCTUnwrap(placement["arrow"]).box
            XCTAssertTrue(layout.board.contains(label))
            if preset.name == "shorts" {
                let progress = Double(30 - 25) / 12
                let drawOn = try export.frame(30, layout: layout, theme: .studio, appear: ["plot": progress], showsFocus: false)
                try save(drawOn, name: "phase5-shorts-studio-draw-on-f30")
                try save(export.frame(0, theme: .studio), name: "phase5-shorts-studio-reduced-motion")
                try save(export.frame(0, theme: .paper), name: "phase5-shorts-paper-reduced-motion")
                let alternate = json.replacingOccurrences(of: "Compare two measurements", with: "Compare two plotted values")
                let descenders = try MGParser.scene(data: Data(alternate.utf8)).get()
                let descenderExport = try MGBoardExport(scene: descenders, preset: preset, burnCaptions: true)
                let descenderLayout = try descenderExport.layout()
                XCTAssertEqual(descenderLayout.titleLines.count, 2)
                XCTAssertEqual(descenderLayout.titleLines.joined(separator: " "), descenders.title)
                XCTAssertEqual(descenderLayout.scopeSafe.minY - descenderLayout.title.maxY, 16)
                try save(descenderExport.frame(0, theme: .studio), name: "phase5-shorts-studio-title-descenders")
            }
        }
    }

    func testDefaultHoldFollowsCaptionLength() throws {
        let words = Array(repeating: "go", count: 30).joined(separator: " ")
        let source = """
        {"v":1,"world":{"w":12,"h":8},"items":[{"id":"v","k":"text","at":[6,4],"text":"Measured value"}],
        "steps":[{"say":"\(words)"},{"say":"Done."}]}
        """
        let scene = try MGParser.scene(data: Data(source.utf8)).get()
        // A narrow safe area exercises the line cap with a caption the parser accepts.
        var preset = MGExportPreset.shorts
        preset.safeArea.left = 0.38
        preset.safeArea.right = 0.38
        let export = try MGBoardExport(scene: scene, preset: preset)
        XCTAssertEqual(export.stepFrames, [0..<360, 360..<405])
        XCTAssertTrue(export.webVTT.contains(words))
        let lines = try export.layout().lines[0]
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines.last?.hasSuffix("…") == true)
    }

    @MainActor func testAlphaBoardCornerIsTransparent() throws {
        for preset in [MGExportPreset.shortsAlpha, .lessonAlpha] {
            let export = try MGBoardExport(scene: scene(), preset: preset)
            let image = try export.frame(0)
            let corner = try pixels(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertEqual(corner.last, 0, preset.name)
        }
    }

    private func scene() throws -> MGScene {
        let source = """
        {"v":1,"title":"Checked sample","world":{"w":12,"h":8},"items":[
        {"id":"p","k":"plot","at":[6,4],"w":6,"h":4,"xr":[0,10],"yr":[0,5],"pts":[[0,0],[10,5]]},
        {"id":"v","k":"text","at":[6,7],"text":"Measured value: 42 N"}],
        "steps":[{"say":"Read the supplied samples & compare the measured value across the horizontal scale. The caption wraps within the available width.","focus":"p"},
        {"say":"Compare the measured value with the next sample."}]}
        """
        return try MGParser.scene(data: Data(source.utf8)).get()
    }

    func testFrameAndCueBoundariesAndTextAlternative() throws {
        let scene = try scene()
        let export = try MGBoardExport(scene: scene, preset: .shorts, framesPerStep: [31, 14])
        XCTAssertTrue(export.burnCaptions)
        XCTAssertEqual(export.stepFrames, [0..<31, 31..<45])
        XCTAssertEqual(export.frameCount, 45)
        XCTAssertNil(export.step(at: -1))
        XCTAssertEqual(export.step(at: 0), 0)
        XCTAssertEqual(export.step(at: 30), 0)
        XCTAssertEqual(export.step(at: 31), 1)
        XCTAssertEqual(export.step(at: 44), 1)
        XCTAssertNil(export.step(at: 45))
        XCTAssertTrue(export.webVTT.contains("00:00:00.000 --> 00:00:01.033"))
        XCTAssertTrue(export.webVTT.contains("00:00:01.033 --> 00:00:01.500"))
        XCTAssertTrue(export.webVTT.contains("&amp;"))
        for text in ["Checked sample", export.scope ?? "", "Read the supplied samples", "Compare the measured value", "42 N"] {
            XCTAssertFalse(text.isEmpty)
            XCTAssertTrue(export.textAlternative.contains(text), text)
        }
        XCTAssertThrowsError(try MGBoardExport(scene: scene, preset: .shorts, framesPerStep: [4, 0]))
        XCTAssertFalse(try MGBoardExport(scene: scene, preset: .x).burnCaptions)
        XCTAssertFalse(try MGBoardExport(scene: scene, preset: .lesson).burnCaptions)
    }

    @MainActor func testExplicitDimensionsAndTiming() throws {
        var preset = MGExportPreset.lesson
        preset.width = 754
        preset.height = 466
        preset.fps = 24
        let export = try MGBoardExport(scene: scene(), preset: preset, framesPerStep: [24, 12], burnCaptions: false)
        XCTAssertEqual(export.stepFrames, [0..<24, 24..<36])
        XCTAssertTrue(export.webVTT.contains("00:00:01.000 --> 00:00:01.500"))
        let image = try export.frame(24)
        XCTAssertEqual(image.width, 754)
        XCTAssertEqual(image.height, 466)
        XCTAssertThrowsError(try export.frame(36))
    }

    @MainActor func testReviewFramesAndCaptionClearance() throws {
        let scene = try scene()
        for preset in [MGExportPreset.x, .lesson, .shorts] {
            let on = try MGBoardExport(scene: scene, preset: preset, framesPerStep: [31, 14], burnCaptions: true)
            let off = try MGBoardExport(scene: scene, preset: preset, framesPerStep: [31, 14], burnCaptions: false)
            XCTAssertEqual(on.webVTT, off.webVTT)
            let layout = try on.layout()
            XCTAssertGreaterThan(try off.layout().board.maxY, layout.board.maxY)
            XCTAssertGreaterThanOrEqual(layout.bar.minY - layout.board.maxY, 25 * layout.unit)
            if preset.name == "shorts" { XCTAssertGreaterThan(layout.lines[0].count, 1) }
            let designSafe = MGTheme.boardSafeArea(size: layout.size, unit: layout.unit)
            XCTAssertEqual(layout.bar.maxY, designSafe.maxY)
            let isShorts = preset.name == "shorts"
            let left = isShorts ? max(designSafe.minX, preset.safeRect.minX) : designSafe.minX
            let right = isShorts ? min(designSafe.maxX, preset.safeRect.maxX) : designSafe.maxX
            XCTAssertEqual(layout.bar.minX, left)
            XCTAssertEqual(layout.bar.maxX, right)

            for export in [on, off] {
                let fit = try export.layout()
                XCTAssertTrue(fit.safe.contains(fit.board))
                XCTAssertNotNil(export.scope)
                XCTAssertGreaterThanOrEqual(fit.board.minY - fit.safe.minY, 97 * fit.unit)
                let items = MGTimeline.items(scene, step: 0)
                let viewport = export.fittedViewport(items, layout: fit, camera: nil)
                let bounds = items.compactMap { MGLayout.bounds($0, in: items, viewport) }
                XCTAssertFalse(bounds.isEmpty)
                for rect in bounds {
                    let painted = rect.insetBy(dx: -24 * fit.unit, dy: -24 * fit.unit)
                    XCTAssertTrue(fit.board.contains(painted), "\(preset.name): \(painted) outside \(fit.board)")
                }
            }

            let enabled = try on.frame(30)
            let disabled = try off.frame(30, layout: layout, theme: .studio)
            XCTAssertEqual(enabled.width, preset.width)
            XCTAssertEqual(enabled.height, preset.height)
            let boardAndGap = CGRect(x: 0, y: 0, width: preset.width, height: Int(layout.bar.minY) - 2)
            let enabledBoard = try pixels(enabled, in: boardAndGap)
            let disabledBoard = try pixels(disabled, in: boardAndGap)
            XCTAssertEqual(enabledBoard, disabledBoard, "Caption must leave the board and scope pixels unchanged in \(preset.name)")
            let bar = layout.bar.insetBy(dx: 4, dy: 4).integral
            let enabledCaption = try pixels(enabled, in: bar)
            let disabledCaption = try pixels(disabled, in: bar)
            XCTAssertNotEqual(enabledCaption, disabledCaption, "Caption must paint inside its safe band")
            let next = try on.frame(31)
            XCTAssertNotEqual(try pixels(next, in: bar), enabledCaption, "The caption changes on the first frame of the next step")
            try save(enabled, name: "\(preset.name)-captions-on")
            try save(off.frame(30), name: "\(preset.name)-captions-off")
        }
    }

    private func pixels(_ image: CGImage, in rect: CGRect) throws -> Data {
        let crop = try XCTUnwrap(image.cropping(to: rect))
        let stride = crop.width * 4
        let context = try XCTUnwrap(CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                            bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds = CGRect(x: 0, y: 0, width: crop.width, height: crop.height)
        context.draw(crop, in: bounds)
        return Data(bytes: try XCTUnwrap(context.data), count: stride * crop.height)
    }

    private func save(_ image: CGImage, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["MG_EXPORT_REVIEW_DIR"] else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name + ".png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
