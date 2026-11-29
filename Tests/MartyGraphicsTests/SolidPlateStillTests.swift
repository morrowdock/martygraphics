// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// Design v2 phase 3 review stills: the robot-joint gearbox on a Studio plate, in both themes and three formats, laid
/// out with CoreText's real text widths. Every still passes the plate checks (anchors, occlusion, crossings, plates,
/// occupancy, keep-out, safe area, type floor) before its pixels are checked. With `MG_SOLID_PLATE_DIR` set, the stills
/// and their check reports are written there for review (the design-review workflow).
final class SolidPlateStillTests: XCTestCase {
    struct Pixels {
        let width: Int, height: Int
        let bytes: [UInt8]
        init?(_ image: CGImage) {
            let w = image.width, h = image.height
            var data = [UInt8](repeating: 0, count: w * h * 4)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            let drawn: Bool = data.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
                return true
            }
            guard drawn else { return nil }
            width = w; height = h; bytes = data
        }
        /// sRGB 0...1 at pixel (x, y), origin top-left.
        func rgb(_ x: Double, _ y: Double) -> [Double] {
            let px = min(width - 1, max(0, Int(x))), py = min(height - 1, max(0, Int(y)))
            let i = (py * width + px) * 4
            return [Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255, Double(bytes[i + 2]) / 255]
        }
    }

    static func near(_ a: [Double], _ b: [Double], _ tolerance: Double = 0.04) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    static func luma(_ c: [Double]) -> Double { 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] }

    static func writePNG(_ image: CGImage, _ url: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "png", code: 1)
        }
        CGImageDestinationAddImage(d, image, nil)
        guard CGImageDestinationFinalize(d) else { throw NSError(domain: "png", code: 2) }
    }

    /// A label that cannot be anchored is never drawn: `draw` refuses the whole composition and says why. Needs no
    /// Metal device (the render is a blank image).
    func testDrawRefusesACompositionWithAnUnanchoredLabel() throws {
        let doc = try SolidPlateFixture.document()
        var specs = SolidPlateFixture.labels(doc)
        specs.append(MGPlateLabelSpec(id: "ghost", text: "Nothing here", parts: ["no-such-part"]))
        let c = MGSolidPlateStill.compose(document: doc, theme: .paper, width: 1920, height: 1080, title: SolidPlateFixture.title,
                                          scope: SolidPlateFixture.scope(doc), readout: SolidPlateFixture.readout(doc), labels: specs)
        XCTAssertFalse(c.report.ok)
        XCTAssertFalse(c.labels.contains { $0.id == "ghost" })
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let blank = try XCTUnwrap(CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        XCTAssertThrowsError(try MGSolidPlateStill.draw(c, render: blank)) { error in
            let refusal = error as? MGSolidPlateStill.Refusal
            XCTAssertEqual(refusal?.failures, c.report.failures)
            XCTAssertTrue(refusal?.failures.contains("placed 4 of 5 labels") == true, "\(String(describing: refusal))")
        }
    }

    func testGearboxPlateStillsPassTheirChecksAndDrawWhereTheyAreLaidOut() throws {
        let destination = ProcessInfo.processInfo.environment["MG_SOLID_PLATE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let destination { try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true) }
        let doc = try SolidPlateFixture.document()
        let specs = SolidPlateFixture.labels(doc)
        let readout = SolidPlateFixture.readout(doc)
        let scope = SolidPlateFixture.scope(doc)
        var rendered = 0
        var summary: [String] = []
        for s in SolidPlateFixture.sizes {
            for theme in MGPlateTheme.allCases {
                let id = "solid-\(theme.rawValue)-gearbox-\(s.name)"
                let c = MGSolidPlateStill.compose(document: doc, theme: theme, width: Int(s.width), height: Int(s.height),
                                                  title: SolidPlateFixture.title, scope: scope, readout: readout, labels: specs)
                XCTAssertTrue(c.report.ok, "\(id): \(c.report.failures)")
                XCTAssertEqual(c.labels.count, specs.count, id)
                let parts = c.labels.map { "\($0.id)=\($0.part)" }.joined(separator: " ")
                summary.append("\(id): occupancy \(String(format: "%.3f", c.report.occupancy)), crossings \(c.report.crossings), "
                               + "occluded \(c.report.occluded.count), off part \(c.report.offPart.count), plated \(c.report.plated.count), "
                               + "rays \(c.report.rays), anchors \(parts)")
                guard let raw = MGSolidPlateStill.render(c, document: doc) else { continue }
                let still = try MGSolidPlateStill.draw(c, render: raw)
                rendered += 1
                XCTAssertEqual(still.width, Int(s.width), id)
                XCTAssertEqual(still.height, Int(s.height), id)
                let px = try XCTUnwrap(Pixels(still), id)
                let fr = c.frame, u = fr.unit
                let frameTokens = theme.palette, plateTokens = MGPlatePalette.studio
                // The drawing shows the render exactly where the layout puts it. The backdrop's brightness is the look's
                // (its pool is at least 0.26 of the frame's long side wide, so in portrait it reaches the side edges);
                // the test compares against the render instead of assuming a dark edge.
                let source = try XCTUnwrap(Pixels(raw), id)
                let edge = (x: fr.plate.x + 6 * u, y: fr.plate.y + fr.plate.height / 2)
                XCTAssertTrue(Self.near(px.rgb(edge.x, edge.y), source.rgb(edge.x, edge.y), 0.03), "\(id): render inside the plate")
                let margin = (x: fr.safe.x / 2, y: fr.plate.y + fr.plate.height / 2)
                if theme == .paper {
                    // Paper outside the plate (the side margin) and at the plate's rounded corner.
                    XCTAssertTrue(Self.near(px.rgb(margin.x, margin.y), frameTokens.stage), "\(id): margin")
                    XCTAssertTrue(Self.near(px.rgb(fr.plate.x + 2, fr.plate.y + 2), frameTokens.stage), "\(id): plate corner")
                    XCTAssertFalse(Self.near(px.rgb(edge.x, edge.y), frameTokens.stage, 0.1), "\(id): plate shows paper")
                } else {
                    // Studio: the render's backdrop fills the frame behind the chrome.
                    XCTAssertTrue(Self.near(px.rgb(margin.x, margin.y), source.rgb(margin.x, margin.y), 0.03), "\(id): studio backdrop")
                }
                for l in c.labels {
                    // The anchor dot in Studio ink, and its casing ring in Studio stage.
                    XCTAssertTrue(Self.near(px.rgb(l.anchor.x, l.anchor.y), plateTokens.ink, 0.08), "\(id): \(l.id) dot")
                    // Sampled on the side away from the leader, which leaves the dot toward its label.
                    let ring: Double = (MGSolidPlateLayout.dotRadius + 1.5) * u
                    let away: MGVec2 = (l.anchor - l.leader[1]).normalized
                    let q: MGVec2 = l.anchor + away * ring
                    XCTAssertTrue(Self.near(px.rgb(q.x, q.y), plateTokens.stage, 0.08), "\(id): \(l.id) dot casing")
                }
                if let box = fr.readout {
                    let tokens = fr.readoutInPlate ? plateTokens : frameTokens
                    XCTAssertTrue(Self.near(px.rgb(box.x + 4 * u, box.y + 4 * u), tokens.highlightWash), "\(id): readout wash")
                    XCTAssertTrue(Self.near(px.rgb(box.x - 4.5 * u, box.y + box.height / 2), tokens.highlightRing), "\(id): readout ring")
                }
                // The scope chip's surface just inside its outline, and ink somewhere on the title's first line.
                XCTAssertTrue(Self.near(px.rgb(fr.chip.x + fr.chip.height / 2, fr.chip.y + 4 * u), frameTokens.surface), "\(id): chip")
                let titleInk = stride(from: fr.title.x, to: fr.title.maxX, by: 2).contains {
                    Self.near(px.rgb($0, fr.title.y + fr.type.titleLine / 2), frameTokens.ink, 0.1)
                }
                XCTAssertTrue(titleInk, "\(id): title ink")
                if let destination {
                    try Self.writePNG(still, destination.appendingPathComponent(id + ".png"))
                }
            }
        }
        if let destination {
            try Data((summary.joined(separator: "\n") + "\n").utf8).write(to: destination.appendingPathComponent("solid-plate-checks.txt"))
        }
        print(summary.joined(separator: "\n"))
        if rendered == 0 { throw XCTSkip("no Metal device: the plate checks ran, the stills were not rendered") }
    }
}
