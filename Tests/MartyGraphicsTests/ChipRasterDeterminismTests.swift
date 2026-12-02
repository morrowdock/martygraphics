// SPDX-License-Identifier: Apache-2.0
import CryptoKit
import Foundation
import SwiftUI
import XCTest
@_spi(Experimental) @testable import MartyGraphics

/// Repro for run-to-run scope-chip raster changes (tools/parity/README.md, "Chip raster determinism"). Draws the
/// board scope-chip review stills (Studio, then Paper; a 170 × 278 pane and a 320 × 568 phone; a short and a long
/// scope) `MG_CHIP_DETERMINISM_ROUNDS` times (default 6) in one process, through `ImageRenderer.cgImage` at scale 1 as
/// the review stills and `MGBoardExport` do. It writes to `MG_CHIP_DETERMINISM_OUT/run-<pid>/`: `hashes.json` (the
/// sha256 of every frame's 8-bit sRGB bytes), `frames.txt` (per still, the hash of each round) and one PNG per distinct
/// frame, for `tools/parity/chip_tolerance.py`. Run it in 2–3 processes and compare. Skipped unless
/// `MG_CHIP_DETERMINISM_OUT` is set, so a plain `swift test` writes nothing.
final class ChipRasterDeterminismTests: XCTestCase {
    struct Entry: Encodable { let still: String; let round: Int; let sha256: String }
    struct Report: Encodable { let pid: Int32; let os: String; let rounds: Int; let entries: [Entry] }
    typealias Still = (name: String, size: CGSize, input: MGRenderInput)

    @MainActor func testChipRasterHashes() throws {
        let env: [String: String] = ProcessInfo.processInfo.environment
        guard let out: String = env["MG_CHIP_DETERMINISM_OUT"], !out.isEmpty else {
            throw XCTSkip("Set MG_CHIP_DETERMINISM_OUT to write chip raster hashes (tools/parity/README.md).")
        }
        let rounds: Int = max(1, Int(env["MG_CHIP_DETERMINISM_ROUNDS"] ?? "") ?? 6)
        let pid: Int32 = ProcessInfo.processInfo.processIdentifier
        let dir: URL = URL(fileURLWithPath: out, isDirectory: true).appendingPathComponent("run-\(pid)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stills: [Still] = try Self.stills()
        var entries: [Entry] = []
        var frames: [String: [String]] = [:]
        for round in 0..<rounds {
            for still in stills {
                let image: CGImage = try Self.raster(still)
                XCTAssertEqual(image.width, Int(still.size.width), still.name)
                let sha: String = try Self.sha256(image)
                entries.append(Entry(still: still.name, round: round, sha256: sha))
                if !(frames[still.name] ?? []).contains(sha) {
                    let file: URL = dir.appendingPathComponent("\(still.name)-\(sha.prefix(12)).png")
                    try NativeWebParityFrameTests.writePNG(image, to: file)
                }
                frames[still.name, default: []].append(sha)
            }
        }
        let os: String = ProcessInfo.processInfo.operatingSystemVersionString
        let encoder: JSONEncoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let report: Report = Report(pid: pid, os: os, rounds: rounds, entries: entries)
        try encoder.encode(report).write(to: dir.appendingPathComponent("hashes.json"))
        let lines: [String] = stills.map { (still: Still) -> String in
            let shas: [String] = (frames[still.name] ?? []).map { (sha: String) -> String in String(sha.prefix(12)) }
            return still.name + " " + shas.joined(separator: " ")
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dir.appendingPathComponent("frames.txt"))
    }

    /// The scope-chip review stills of 11-29, in their order: the chip alone on an empty board (`items = []`).
    @MainActor static func stills() throws -> [Still] {
        let json: String = #"{"v":1,"title":"Pane text","items":[{"id":"caption","k":"text","at":[6,4],"text":"TABLE"}]}"#
        let scene: MGScene = try MGParser.scene(data: Data(json.utf8)).get()
        let sizes: [(String, CGSize)] = [("pane170", CGSize(width: 170, height: 278)),
                                         ("phone320", CGSize(width: 320, height: 568))]
        let scopes: [(String, String)] = [("short", "Demo scope"),
                                          ("long", "Sampled · supplied points from the lab notebook")]
        var out: [Still] = []
        for (themeName, theme) in [("studio", MGTheme.studio), ("paper", MGTheme.paper)] {
            for (sizeName, size) in sizes {
                for (scopeName, scope) in scopes {
                    var input: MGRenderInput = MGExplainerBoard.input(scene, view: MGExplainerBeatView(), size: size,
                                                                      theme: theme)
                    input.items = []
                    input.scope = scope
                    out.append((name: "\(themeName)-\(sizeName)-\(scopeName)", size: size, input: input))
                }
            }
        }
        return out
    }

    /// One still as 8-bit sRGB, through `ImageRenderer.cgImage` at scale 1.
    @MainActor static func raster(_ still: Still) throws -> CGImage {
        let input: MGRenderInput = still.input
        let canvas: Canvas<EmptyView> = Canvas { (context: inout GraphicsContext, _: CGSize) -> Void in
            MGCanvasRenderer.draw(input, in: context)
        }
        let renderer = ImageRenderer(content: canvas.frame(width: still.size.width, height: still.size.height))
        renderer.scale = 1
        guard let image: CGImage = renderer.cgImage else { throw MGError("chip.raster") }
        return try NativeWebParityFrameTests.srgb8(image)
    }

    static func sha256(_ image: CGImage) throws -> String {
        guard let data: CFData = image.dataProvider?.data else { throw MGError("chip.bytes") }
        let digest: SHA256.Digest = SHA256.hash(data: data as Data)
        return digest.map { (byte: UInt8) -> String in String(format: "%02x", byte) }.joined()
    }
}
