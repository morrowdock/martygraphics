// SPDX-License-Identifier: Apache-2.0
import SwiftUI
import CoreGraphics
import CoreText

/// A checked 2D board and its delivery schedule. Each duration is an exact count of output frames.
public struct MGBoardExport {
    public let scene: MGScene
    public let preset: MGExportPreset
    public let stepFrames: [Range<Int>]
    public let burnCaptions: Bool
    public let textAlternative: String
    public let webVTT: String

    let scope: String?
    let items: [[MGItem]]

    public init(scene: MGScene, preset: MGExportPreset, framesPerStep: [Int]? = nil,
                burnCaptions: Bool? = nil) throws {
        guard !scene.is3D, scene.layer2d == nil, preset.problems.isEmpty else { throw MGError("board.export.input") }
        let count = max(1, scene.steps.count)
        let defaults = scene.steps.map { step in
            let words = step.say.split(whereSeparator: \.isWhitespace).count
            let spokenFrames = Double(words) * Double(preset.fps) / 2.5
            return max(45, Int(spokenFrames.rounded(.up)))
        }
        let durations = framesPerStep ?? (defaults.isEmpty ? [45] : defaults)
        guard durations.count == count, durations.allSatisfy({ (1...86_400).contains($0) }) else {
            throw MGError("board.export.stepFrames")
        }
        var end = 0
        let ranges = durations.map { duration in
            let start = end
            end += duration
            return start..<end
        }
        if let limit = preset.maxSeconds, Double(end) / Double(preset.fps) > limit {
            throw MGError("board.export.duration")
        }

        self.scene = scene
        self.preset = preset
        stepFrames = ranges
        self.burnCaptions = burnCaptions ?? (preset.name == "shorts" || preset.name == "shorts-alpha")
        let scope = MGCanvasRenderer.scopeText(scene)
        self.scope = scope
        let items = ranges.indices.map { MGTimeline.items(scene, step: $0) }
        self.items = items

        var cues: [MGCaptionExport.Cue] = []
        var description = [scene.title, scope ?? "", scene.alt ?? ""]
        for index in ranges.indices {
            let step = scene.steps.indices.contains(index) ? scene.steps[index] : nil
            let words = step?.say ?? ""
            if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let range = ranges[index]
                cues.append(.init(beat: index, startFrame: range.lowerBound, endFrame: range.upperBound,
                                  lines: words.split(whereSeparator: \.isNewline).map(String.init)))
                description.append(words)
            }
            if let alt = step?.alt { description.append(alt) }
            description.append(MGDescribe.board(stepItems: items[index], hiding: []))
        }
        webVTT = MGCaptionExport.webVTT(cues, fps: preset.fps)
        textAlternative = description.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public var frameCount: Int { stepFrames.last?.upperBound ?? 0 }

    public func step(at frame: Int) -> Int? { stepFrames.firstIndex { $0.contains(frame) } }

    struct Layout {
        let size: CGSize
        let board: CGRect
        let safe: CGRect
        let title: CGRect
        let titleLines: [String]
        let scopeSafe: CGRect
        let bar: CGRect
        let unit: CGFloat
        let lines: [[String]]
        let lineHeight: CGFloat
    }

    func layout(theme: MGTheme = .studio) throws -> Layout {
        let size = CGSize(width: preset.width, height: preset.height)
        let unit = min(size.width, size.height) / 1080
        let standard = MGTheme.boardSafeArea(size: size, unit: unit)
        let platform = preset.safeRect
        // Shorts reserve the platform's horizontal action rail. All formats use the design's vertical safe area.
        let shorts = preset.name == "shorts" || preset.name == "shorts-alpha"
        let railSafe = CGRect(x: platform.minX, y: standard.minY, width: platform.width, height: standard.height)
        let safe = shorts ? standard.intersection(railSafe) : standard
        let boardUnit = MGTheme.boardUnit(fit: size)
        let scopeBand: CGFloat = scope == nil ? 0 : 97 * boardUnit
        let portrait = size.height > size.width
        let showTitle = theme.v2 != nil && !scene.title.isEmpty
        let titleHeight: CGFloat = showTitle ? (portrait ? 184 : 96) * unit : 0
        let titleWidth = !portrait && scope != nil ? safe.width * 0.54 : safe.width
        let title = CGRect(x: safe.minX, y: safe.minY, width: titleWidth, height: titleHeight)
        let titleLines: [String]
        if showTitle {
            let points: CGFloat = Self.titlePoints(size: size, unit: unit)
            let base = CTFontCreateWithName(MGCanvasRenderer.boardFonts.display as CFString, points, nil)
            let axes = [NSNumber(value: 0x77676874): NSNumber(value: 700)]
            let attributes = [kCTFontVariationAttribute as String: axes] as CFDictionary
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attributes)
            let font = CTFontCreateWithFontDescriptor(descriptor, points, nil)
            titleLines = Self.wrap(scene.title, font: font, width: titleWidth - 8 * unit, limit: portrait ? 2 : 1)
        } else {
            titleLines = []
        }
        let titleGap: CGFloat = portrait && showTitle && scope != nil ? 16 * unit : 0
        let scopeOffset = portrait ? titleHeight + titleGap : 0
        let scopeSafe: CGRect
        if !portrait, showTitle, scope != nil {
            let chipLeft = title.maxX + 12 * unit
            scopeSafe = CGRect(x: chipLeft, y: safe.minY, width: max(0, safe.maxX - chipLeft), height: safe.height)
        } else {
            scopeSafe = safe.offsetBy(dx: 0, dy: scopeOffset)
        }
        let top = safe.minY + max(titleHeight, scopeOffset + scopeBand)
        let full = CGRect(x: safe.minX, y: top, width: safe.width, height: max(0, safe.maxY - top))
        guard burnCaptions, !scene.steps.isEmpty else {
            return Layout(size: size, board: full, safe: safe, title: title, titleLines: titleLines, scopeSafe: scopeSafe,
                          bar: .zero, unit: unit, lines: [], lineHeight: 0)
        }

        let fontSize: CGFloat = (40 * unit).rounded(.up)
        let baseFont = CTFontCreateWithName(MGCanvasRenderer.boardFonts.display as CFString, fontSize, nil)
        let descriptor = CTFontCopyFontDescriptor(baseFont)
        let axes = [NSNumber(value: 0x77676874): NSNumber(value: 500)]
        let attributes = [kCTFontVariationAttribute as String: axes] as CFDictionary
        let medium = CTFontDescriptorCreateCopyWithAttributes(descriptor, attributes)
        let font = CTFontCreateWithFontDescriptor(medium, fontSize, nil)
        let lineHeight: CGFloat = ceil(fontSize * 1.25)
        let badgeWidth: CGFloat = portrait ? 0 : 264 * unit
        // Leave room for small differences between Core Text advances and SwiftUI glyph overhang.
        let captionWidth: CGFloat = safe.width - badgeWidth - 60 * unit
        if captionWidth < fontSize || safe.height <= 0 {
            throw MGError("board.export.captionLayout")
        }
        let lines = scene.steps.map { Self.wrap($0.say, font: font, width: captionWidth, limit: portrait ? 3 : 2) }
        let longest = lines.map(\.count).max() ?? 0
        let badgeHeight: CGFloat = portrait ? 56 * unit : 0
        let textHeight: CGFloat = CGFloat(longest) * lineHeight
        let barHeight: CGFloat = ceil(max(128 * unit, 56 * unit + textHeight + badgeHeight))
        let bar = CGRect(x: safe.minX, y: safe.maxY - barHeight, width: safe.width, height: barHeight)
        let boardHeight: CGFloat = floor(bar.minY - 25 * unit)
        guard bar.height <= safe.height, boardHeight > top else {
            throw MGError("board.export.captionLayout")
        }
        let board = CGRect(x: safe.minX, y: top, width: safe.width, height: boardHeight - top)
        return Layout(size: size, board: board, safe: safe, title: title, titleLines: titleLines, scopeSafe: scopeSafe,
                      bar: bar, unit: unit, lines: lines, lineHeight: lineHeight)
    }

    /// The `title` role size of the frame (`MGFrameGrid.type`): 84 px in 9:16, 72 px in 1:1 and 16:9 at u = 1.
    static func titlePoints(size: CGSize, unit: CGFloat) -> CGFloat {
        let format = MGFrameGrid.format(width: Double(size.width), height: Double(size.height))
        let type: MGFrameType = MGFrameGrid.type(format, unit: Double(unit))
        return CGFloat(type.title)
    }

    private static func wrap(_ text: String, font: CTFont, width: CGFloat, limit: Int) -> [String] {
        let key = NSAttributedString.Key(kCTFontAttributeName as String)
        let attributed = NSAttributedString(string: text, attributes: [key: font])
        let string = text as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var lines: [String] = []
        var start = 0
        while start < string.length, lines.count < limit {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            let length = count > 0 ? count : string.rangeOfComposedCharacterSequence(at: start).length
            let line = string.substring(with: NSRange(location: start, length: length))
            start += length
            var visible = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if lines.count == limit - 1, start < string.length {
                while !visible.isEmpty {
                    let marked = NSAttributedString(string: visible + "…", attributes: [key: font])
                    let advance = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(marked), nil, nil, nil)
                    if advance <= Double(width) { break }
                    visible.removeLast()
                }
                visible += "…"
            }
            lines.append(visible)
        }
        return lines
    }

    func fittedViewport(_ items: [MGItem], layout: Layout, camera: MGCamera?) -> MGViewport {
        let base = MGViewport(size: layout.size, width: scene.width, height: scene.height, camera: camera)
        let bounds = items.compactMap { MGLayout.bounds($0, in: items, base) }.reduce(CGRect.null) { $0.union($1) }
        guard !bounds.isNull else { return base }
        let padding = 64 * MGTheme.boardUnit(fit: layout.size)
        let target = layout.board.insetBy(dx: min(padding, layout.board.width / 4),
                                          dy: min(padding, layout.board.height / 4))
        let horizontal = target.width / max(1, bounds.width)
        let vertical = target.height / max(1, bounds.height)
        let scale = max(0.001, base.scale * min(1, horizontal, vertical))
        let dx = (bounds.midX - layout.size.width / 2) / base.scale
        let dy = (layout.size.height / 2 - bounds.midY) / base.scale
        let offsetX = (layout.size.width / 2 - target.midX) / scale
        let offsetY = (target.midY - layout.size.height / 2) / scale
        let center = base.center + MGPoint(Double(dx + offsetX), Double(dy + offsetY))
        return MGViewport(size: layout.size, scale: scale, center: center)
    }

    @MainActor public func frame(_ index: Int, theme: MGTheme = .studio) throws -> CGImage {
        try frame(index, layout: layout(theme: theme), theme: theme)
    }

    @MainActor func frame(_ index: Int, layout: Layout, theme: MGTheme, appear: [String: Double] = [:],
                          showsFocus: Bool = true) throws -> CGImage {
        guard let step = step(at: index) else { throw MGError("board.export.frame") }
        let current = scene.steps.indices.contains(step) ? scene.steps[step] : nil
        let time = Double(index) / Double(preset.fps)
        let visible = MGTimeline.frame(scene, items: items[step], time: time)
        let viewport = fittedViewport(visible, layout: layout, camera: current?.camera ?? scene.camera)
        var boardTheme = theme
        boardTheme.transparentCasing = preset.alpha != .none
        let focus = showsFocus ? current?.focus : nil
        var input = MGRenderInput(scene: scene, items: visible, viewport: viewport, theme: boardTheme,
                                  appear: appear, focus: focus, time: time)
        input.allowsFocus = showsFocus
        input.scope = ""
        input.drawsBackground = false
        if theme.v2 != nil { input.labelBounds = layout.board }
        input.textFitSize = layout.size
        let renderInput = input
        let canvas = Canvas { context, _ in
            if preset.alpha == .none {
                context.fill(Path(CGRect(origin: .zero, size: layout.size)), with: .color(theme.backgroundTop))
            }
            var board = context
            board.clip(to: Path(layout.board))
            MGCanvasRenderer.draw(renderInput, in: board)
            if let scope {
                MGCanvasRenderer.drawExportScopeChip(context, input: renderInput, scope: scope, safe: layout.scopeSafe)
            }
            if theme.v2 != nil, !layout.title.isEmpty {
                let points: CGFloat = Self.titlePoints(size: layout.size, unit: layout.unit)
                let font = Font.custom(MGCanvasRenderer.boardFonts.display, fixedSize: points).weight(.bold)
                if preset.alpha != .none {
                    let plate = Path(roundedRect: layout.title, cornerRadius: 12 * layout.unit)
                    context.fill(plate, with: .color(theme.labelFill))
                }
                for (index, line) in layout.titleLines.enumerated() {
                    let y = layout.title.minY + CGFloat(index) * 88 * layout.unit
                    let title = Text(verbatim: line).font(font).foregroundColor(theme.ink)
                    context.draw(title, at: CGPoint(x: layout.title.minX, y: y), anchor: .topLeading)
                }
            }
            if burnCaptions, !layout.bar.isEmpty {
                drawCaption(context, layout: layout, step: step, theme: theme)
            }
        }
        let renderer = ImageRenderer(content: canvas.frame(width: layout.size.width, height: layout.size.height))
        guard let image = renderer.cgImage else { throw MGError("board.export.raster") }
        return image
    }

    private func drawCaption(_ context: GraphicsContext, layout: Layout, step: Int, theme: MGTheme) {
        let unit = layout.unit
        let rect = layout.bar
        let path = Path(roundedRect: rect, cornerRadius: 28 * unit)
        let style = theme.boardV2 ?? MGTheme.studio.boardV2
        context.fill(path, with: .color(style?.surface ?? theme.backgroundTop))
        context.stroke(path, with: .color(style?.rule ?? theme.subtleInk), lineWidth: 2 * unit)
        let left = rect.minX + 28 * unit
        let top = rect.minY + 28 * unit
        let portrait = layout.size.height > layout.size.width
        let mono = Font.custom(MGCanvasRenderer.boardFonts.mono, fixedSize: ceil((layout.size.width > layout.size.height ? 30 : 28) * unit))
        let font = Font.custom(MGCanvasRenderer.boardFonts.display, fixedSize: ceil(40 * unit)).weight(.medium)
        let pill = CGRect(x: left, y: top, width: 152 * unit, height: 40 * unit)
        context.fill(Path(roundedRect: pill, cornerRadius: 18 * unit), with: .color(theme.ink))
        let current = Text(verbatim: "\(step + 1)").foregroundColor(theme.backgroundTop)
        let total = Text(verbatim: "/\(stepFrames.count)").foregroundColor(theme.backgroundTop.opacity(0.60))
        let badge = (current + total).font(mono)
        context.draw(badge, at: CGPoint(x: pill.midX, y: pill.midY))
        let firstTick: CGFloat
        if theme.v2 != nil {
            let center = CGPoint(x: pill.maxX + 24 * unit, y: pill.midY)
            let radius = 12 * unit
            var glyph = Path()
            glyph.move(to: CGPoint(x: center.x, y: center.y - radius))
            glyph.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            glyph.addLine(to: CGPoint(x: center.x, y: center.y + radius))
            glyph.addLine(to: CGPoint(x: center.x - radius, y: center.y))
            glyph.closeSubpath()
            context.fill(glyph, with: .color(theme.ink))
            firstTick = pill.maxX + 50 * unit
        } else {
            firstTick = pill.maxX + 12 * unit
        }
        let tickEnd = portrait ? rect.maxX - 230 * unit : left + 256 * unit
        let tickRoom = tickEnd - firstTick
        let tickCount = theme.v2 == nil ? stepFrames.count : stepFrames.count - 1
        let stride = min(12 * unit, tickRoom / CGFloat(max(1, tickCount)))
        if stride > 0 {
            let width = min(8 * unit, stride * 0.70)
            for tick in stepFrames.indices where theme.v2 == nil || tick != step {
                let index = theme.v2 != nil && tick > step ? tick - 1 : tick
                let x = firstTick + CGFloat(index) * stride
                let box = CGRect(x: x, y: pill.midY - 4 * unit, width: width, height: 8 * unit)
                let color = tick <= step ? theme.ink : (style?.rule ?? theme.subtleInk)
                context.fill(Path(roundedRect: box, cornerRadius: 2 * unit), with: .color(color))
            }
        }
        let wordmark = Text("MartyGraphics").font(mono).foregroundColor(style?.ink3 ?? theme.subtleInk)
        if portrait {
            context.draw(wordmark, at: CGPoint(x: rect.maxX - 28 * unit, y: pill.midY), anchor: .trailing)
        } else {
            context.draw(wordmark, at: CGPoint(x: left, y: top + 48 * unit), anchor: .topLeading)
        }
        let x: CGFloat = left + (portrait ? 0 : 264 * unit)
        let y: CGFloat = top + (portrait ? 56 * unit : 0)
        for (index, line) in layout.lines[step].enumerated() {
            let point = CGPoint(x: x, y: y + CGFloat(index) * layout.lineHeight)
            context.draw(Text(verbatim: line).font(font).foregroundColor(theme.ink), at: point, anchor: .topLeading)
        }
    }

    /// Writes the framed movie, WebVTT and UTF-8 text alternative. Existing files are never overwritten.
    @MainActor public func export(to url: URL, theme: MGTheme = .studio) throws {
        let manager = FileManager.default
        let stem = url.deletingPathExtension()
        let vtt = stem.appendingPathExtension("vtt")
        let alt = stem.appendingPathExtension("txt")
        let endpoints = [url, vtt, alt]
        guard url.isFileURL, url.pathExtension.lowercased() == preset.fileExtension,
              endpoints.allSatisfy({ !manager.fileExists(atPath: $0.path) }) else {
            throw MGError("board.export.destination")
        }
        let layout = try layout(theme: theme)
        let staging = url.deletingLastPathComponent().appendingPathComponent(".mg-board-\(UUID())")
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let partials = endpoints.map { staging.appendingPathComponent($0.lastPathComponent) }
        let writer = try MGMovieWriter(url: partials[0], preset: preset, maxBufferedFrames: 8)
        defer { writer.cancel() }
        for index in 0..<frameCount {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try frame(index, layout: layout, theme: theme)
                try writer.append(image)
            }
        }
        try writer.finish()
        try Task.checkCancellation()
        try webVTT.write(to: partials[1], atomically: true, encoding: .utf8)
        try textAlternative.write(to: partials[2], atomically: true, encoding: .utf8)
        var published: [URL] = []
        do {
            for (partial, endpoint) in zip(partials, endpoints) {
                try manager.moveItem(at: partial, to: endpoint)
                published.append(endpoint)
            }
        } catch {
            for file in published { try? manager.removeItem(at: file) }
            throw error
        }
    }
}
