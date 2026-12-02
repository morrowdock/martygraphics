// SPDX-License-Identifier: Apache-2.0
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// Native half of the native↔web frame parity harness (tools/parity/README.md). Draws every case of
/// tools/parity/cases.json with `MGCanvasRenderer` as the board draws it (step items at `time`, the full-board
/// viewport, the case theme and focus motion) and writes `<id>.png` and `manifest.json` to `MG_PARITY_OUT`.
/// Skipped unless `MG_PARITY_OUT` is set, so a plain `swift test` writes nothing.
final class NativeWebParityFrameTests: XCTestCase {
    struct Motion: Decodable { let kind: String; let frame: Double? }
    struct Case: Decodable { let id: String; let scene: String; let step: Int; let time: Double; let theme: String; let motion: Motion }
    struct Spec: Decodable { let width: Int; let height: Int; let cases: [Case] }
    struct Frame: Encodable { let id: String; let file: String; let width: Int; let height: Int }
    struct Manifest: Encodable { let renderer: String; let commit: String; let os: String; let frames: [Frame] }

    @MainActor func testWriteNativeParityFrames() throws {
        let env: [String: String] = ProcessInfo.processInfo.environment
        guard let out: String = env["MG_PARITY_OUT"], !out.isEmpty else {
            throw XCTSkip("Set MG_PARITY_OUT to write the native parity frames (tools/parity/README.md).")
        }
        let root: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let specData: Data = try Data(contentsOf: root.appendingPathComponent("tools/parity/cases.json"))
        let spec: Spec = try JSONDecoder().decode(Spec.self, from: specData)
        let dir: URL = URL(fileURLWithPath: out, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let size: CGSize = CGSize(width: spec.width, height: spec.height)
        var frames: [Frame] = []
        for item in spec.cases {
            let image: CGImage = try Self.render(item, root: root, size: size)
            XCTAssertEqual(image.width, spec.width, item.id)
            XCTAssertEqual(image.height, spec.height, item.id)
            let file: String = item.id + ".png"
            try Self.writePNG(image, to: dir.appendingPathComponent(file))
            frames.append(Frame(id: item.id, file: file, width: image.width, height: image.height))
        }
        let manifest: Manifest = Manifest(renderer: "native", commit: env["MG_PARITY_COMMIT"] ?? "unknown",
                                          os: ProcessInfo.processInfo.operatingSystemVersionString, frames: frames)
        let encoder: JSONEncoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
    }

    /// The same frame as `render_web.mjs`: `MGTimeline.items` of the step at `time`, the step camera (else the scene
    /// camera) fitted to the whole canvas, and the case's focus motion. Scale 1: the PNG is `size` pixels.
    @MainActor static func render(_ item: Case, root: URL, size: CGSize) throws -> CGImage {
        let bytes: Data = try Data(contentsOf: root.appendingPathComponent(item.scene))
        let scene: MGScene = try MGParser.scene(data: bytes).get()
        let theme: MGTheme = item.theme == "paper" ? .paper : .studio
        let shown: [MGItem] = MGTimeline.frame(scene, items: MGTimeline.items(scene, step: item.step), time: item.time)
        let step: MGStep? = scene.steps.indices.contains(item.step) ? scene.steps[item.step] : nil
        let camera: MGCamera? = step?.camera ?? scene.camera
        let viewport: MGViewport = MGViewport(size: size, width: scene.width, height: scene.height, camera: camera)
        var input: MGRenderInput = MGRenderInput(scene: scene, items: shown, viewport: viewport, theme: theme,
                                                 focus: step?.focus, time: item.time)
        input.focusMotion = try motion(item.motion)
        let frame: MGRenderInput = input
        let canvas: Canvas<EmptyView> = Canvas { (context: inout GraphicsContext, _: CGSize) -> Void in
            MGCanvasRenderer.draw(frame, in: context)
        }
        let width: CGFloat = size.width
        let height: CGFloat = size.height
        let sized = canvas.frame(width: width, height: height)
        let renderer = ImageRenderer(content: sized)
        renderer.scale = 1
        guard let image: CGImage = renderer.cgImage else { throw MGError("parity.raster") }
        return try srgb8(image)
    }

    static func motion(_ motion: Motion) throws -> MGFocusMotion {
        if motion.kind == "settled" { return .settled }
        guard motion.kind == "full" || motion.kind == "reduce", let frame: Double = motion.frame else {
            throw MGError("parity.motion")
        }
        return MGFocusMotion.at(frame / MGFocusMotion.fps, reduceMotion: motion.kind == "reduce")
    }

    /// Redraws into an 8-bit sRGB context, so the PNG holds sRGB bytes whatever the renderer's working format.
    static func srgb8(_ image: CGImage) throws -> CGImage {
        let space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        let made: CGContext? = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: space, bitmapInfo: info)
        guard let ctx: CGContext = made else { throw MGError("parity.context") }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let out: CGImage = ctx.makeImage() else { throw MGError("parity.context") }
        return out
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let type: CFString = UTType.png.identifier as CFString
        guard let dest: CGImageDestination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            throw MGError("parity.png")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw MGError("parity.png") }
    }
}
