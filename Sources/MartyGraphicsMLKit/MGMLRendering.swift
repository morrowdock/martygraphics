// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import CoreText
import Foundation
@_spi(Experimental) import MartyGraphics
import SwiftUI

public enum MGMLSize: String, CaseIterable, Sendable {
    case landscape = "1920x1080"
    case square = "1080x1080"
    case portrait = "1080x1920"

    public var width: Int { self == .landscape ? 1920 : 1080 }
    public var height: Int { self == .portrait ? 1920 : 1080 }
}

public enum MGMLComposition: Sendable {
    case fullFrame
    /// On a landscape canvas, reserve the left 45% for an editor's camera.
    case rightColumn
}

extension MGMLDocument {
    public static let framesPerSecond = 30

    public var frameCount: Int { items.reduce(0) { $0 + $1.content.frameCount } }

    /// Draws a checked frame. The alpha option keeps the canvas clear for compositing.
    public func frame(_ index: Int, size: MGMLSize, theme: MGTheme = .studio, transparent: Bool = false) throws -> CGImage {
        try frame(index, size: size, theme: theme, transparent: transparent, composition: .fullFrame)
    }

    public func frame(_ index: Int, size: MGMLSize, theme: MGTheme = .studio, transparent: Bool = false,
                      composition: MGMLComposition) throws -> CGImage {
        let frame = try locate(index)
        return try draw(frame.item, at: frame.offset, size: size, theme: theme, transparent: transparent,
                        composition: composition)
    }

    func locate(_ index: Int) throws -> (item: MLItem, offset: Int) {
        guard index >= 0 else { throw MGMLReason.frame }
        var offset = index
        for item in items {
            if offset < item.content.frameCount { return (item, offset) }
            offset -= item.content.frameCount
        }
        throw MGMLReason.frame
    }

    func draw(_ item: MLItem, at frame: Int, size: MGMLSize, theme: MGTheme, transparent: Bool,
              composition: MGMLComposition) throws -> CGImage {
        let board = try MLBoard(size: size, theme: theme, transparent: transparent, composition: composition)
        if board.modern != nil {
            let scope: String
            switch item.content {
            case .attention: scope = MLAttention.label
            case .picture: scope = "Simplified · decoded pixels"
            case .meaningMap(let map): scope = "Simplified · " + map.label
            case .probabilities: scope = "Simplified · candidate scores"
            default: scope = "Simplified"
            }
            board.header(title: title, scope: scope)
        } else {
            board.text(title, x: board.panel.midX, y: board.panel.minY + MLStyle.titleOffset,
                       size: MLStyle.title, maxWidth: board.panel.width)
        }
        board.context.saveGState()
        if board.modern != nil { board.context.clip(to: board.panel) }
        switch item.content {
        case .vision(let vision): board.vision(vision, frame: frame)
        case .probabilities(let probabilities): board.probabilities(probabilities, frame: frame)
        case .agent(let agent): board.agent(agent)
        case .picture(let picture): board.picture(picture, frame: frame)
        case .meaningMap(let map): board.meaningMap(map, frame: frame)
        case .generation(let generation): board.generation(generation, frame: frame)
        case .attention(let attention): board.attention(attention, frame: frame)
        }
        board.context.restoreGState()
        guard let image = board.context.makeImage() else { throw MGMLReason.raster }
        return image
    }
}

extension MLItem.Content {
    var frameCount: Int {
        switch self {
        case .vision(let vision): return vision.frameCount
        case .agent: return 90
        case .meaningMap: return 150
        case .generation(let generation): return generation.frameCount
        case .attention: return MLAttention.frameCount
        case .picture(let picture): return picture.frameCount
        case .probabilities(let probabilities): return probabilities.frameCount
        }
    }

    /// A key for consecutive frames with identical pixels, to avoid redrawing static holds.
    func imageKey(_ offset: Int) -> Int {
        switch self {
        case .vision(let vision): return vision.imageKey(offset)
        case .probabilities(let probabilities): return probabilities.imageKey(offset)
        case .picture(let picture): return picture.imageKey(offset)
        case .meaningMap: return offset >= 63 ? 99 : max(0, offset - 12) / 4
        case .generation(let generation): return generation.imageKey(offset)
        case .attention: return min(max(offset, MLAttention.revealFrame),
                                    MLAttention.revealFrame + MLAttention.transitionFrames)
        default: return 0
        }
    }
}

extension MLProbabilities {
    static let introFrames = 30
    static let stageFrames = 42
    static let transitionFrames = 15

    var frameCount: Int { Self.introFrames + Self.stageFrames * distributions.count }

    func imageKey(_ frame: Int) -> Int {
        guard frame >= Self.introFrames else { return 0 }
        let start = frame - (frame - Self.introFrames) % Self.stageFrames
        return min(frame, start + Self.transitionFrames)
    }

    func displayed(at frame: Int) -> (stage: Distribution, values: [Double], selection: Bool)? {
        guard frame >= Self.introFrames else { return nil }
        let index = (frame - Self.introFrames) / Self.stageFrames
        let stage = distributions[index]
        let offset = (frame - Self.introFrames) % Self.stageFrames
        let previous = distributions[max(0, index - 1)]
        let unit = min(1, Double(offset + 1) / Double(Self.transitionFrames))
        let progress = unit * unit * (3 - 2 * unit)
        let values = unit == 1 ? stage.probabilities : zip(previous.probabilities, stage.probabilities).map { start, end in
            (1 - progress) * start + progress * end
        }
        return (unit == 1 ? stage : previous, values, index == distributions.count - 1 && unit == 1)
    }
}

public enum MGMLTheme: String, CaseIterable, Sendable {
    case studio, paper, classic

    public var palette: MGTheme {
        switch self {
        case .studio: return .studio
        case .paper: return .paper
        case .classic: return .mlClassic
        }
    }
}

extension MGTheme {
    /// The ML explainer palette uses the portfolio's dark stage colors.
    public static let mlClassic: MGTheme = {
        func rgb(_ value: UInt32) -> Color {
            Color(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
        }
        var theme = MGTheme.board
        theme.backgroundTop = rgb(0x1A1312)
        theme.backgroundBottom = rgb(0x07080C)
        theme.ink = rgb(0xFBEFE8)
        theme.subtleInk = rgb(0xCFB1A7)
        theme.palette[.accent] = rgb(0xFFD9CB)
        theme.palette[.muted] = rgb(0xCFB1A7)
        return theme
    }()

    /// The original ML palette, retained for existing exports that select it explicitly.
    public static let mlBoard = mlClassic
}

enum MLTextFace {
    case label, heading, mono

    private static let fonts: (display: CTFontDescriptor?, mono: CTFontDescriptor?) = {
        guard let path = ProcessInfo.processInfo.environment["MARTY_ML_FONT_DIR"] else { return (nil, nil) }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        func descriptor(_ name: String) -> CTFontDescriptor? {
            (CTFontManagerCreateFontDescriptorsFromURL(directory.appendingPathComponent(name) as CFURL)
                as? [CTFontDescriptor])?.first
        }
        return (descriptor("BricolageGrotesque.ttf"), descriptor("DMMono-Regular.ttf"))
    }()

    private static let bundled: (display: CTFontDescriptor?, mono: CTFontDescriptor?) = {
        func descriptor(mono: Bool) -> CTFontDescriptor? {
            guard let url = MGTheme.boardFontURL(mono: mono) else { return nil }
            let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
            return descriptors?.first
        }
        return (descriptor(mono: false), descriptor(mono: true))
    }()

    func font(size: Double, modern: Bool) -> CTFont {
        let fonts = modern ? Self.bundled : Self.fonts
        if self == .mono, let descriptor = fonts.mono {
            return CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
        if self != .mono, let descriptor = fonts.display {
            // OpenType variation axis tag 'wght'.
            let styled = CTFontDescriptorCreateCopyWithVariation(descriptor, NSNumber(value: 0x77676874) as CFNumber,
                                                                 self == .heading ? 600 : 500)
            return CTFontCreateWithFontDescriptor(styled, size, nil)
        }
        let fallback = self == .mono ? "Menlo-Regular" : self == .heading ? "Helvetica-Bold" : "Helvetica"
        return CTFontCreateWithName(fallback as CFString, size, nil)
    }
}

enum MLTextAlignment { case left, center, right }

final class MLBoard {
    let context: CGContext
    let panel: CGRect
    let size: MGMLSize
    private let theme: MGTheme
    let headerArea: CGRect
    let usesTextPlates: Bool
    private(set) var footerClearanceBand: Range<Double>?
    private(set) var reviewedCards: [CardLayout] = []
    var reviewedPixelCells: [(CGRect, [String])] = []
    let unit: Double
    var modern: MGTheme.V2? { theme.boardV2 }
    var stage: CGColor { Self.color(theme.backgroundTop) }
    var surface: CGColor { modern.map { Self.color($0.surface) } ?? Self.color(theme.labelFill) }
    var rule: CGColor { modern.map { Self.color($0.rule) } ?? subtle }
    var highlight: CGColor { modern.map { Self.color($0.highlightRing) } ?? color(.yellow) }
    let ink: CGColor
    let subtle: CGColor
    private var colors: [MGColorRole: CGColor] = [:]

    init(size: MGMLSize, theme: MGTheme, transparent: Bool, composition: MGMLComposition = .fullFrame) throws {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw MGMLReason.raster }
        self.context = context
        self.size = size
        self.theme = theme
        usesTextPlates = transparent && theme.boardV2 != nil
        ink = Self.color(theme.ink)
        subtle = Self.color(theme.subtleInk)
        let scale = Double(min(size.width, size.height)) / MLStyle.shortSide
        let width = Double(size.width) / scale, height = Double(size.height) / scale
        let inset = size == .portrait ? 64.0 / scale : MLStyle.inset
        let top = size == .portrait ? 220.0 / scale : 0
        let bottom = size == .portrait ? 1500.0 / scale : height
        let left = size == .landscape && composition == .rightColumn ? width * 0.45 + inset : inset
        let legacyPanel = CGRect(x: left, y: top, width: width - inset - left, height: bottom - top)
        let pixelSize = CGSize(width: size.width, height: size.height)
        let pixelUnit = MGTheme.boardUnit(fit: pixelSize)
        unit = pixelUnit / scale
        if theme.boardV2 != nil {
            let presenter = size == .landscape && composition == .rightColumn
            let safe = MGTheme.boardSafeArea(size: pixelSize, unit: pixelUnit, presenter: presenter)
            let area = safe.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            headerArea = area
            panel = CGRect(x: area.minX, y: area.minY + 136 * unit,
                           width: area.width, height: area.height - 136 * unit)
        } else {
            headerArea = legacyPanel
            panel = legacyPanel
        }
        let canvas = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        if transparent {
            context.clear(canvas)
        } else if theme.boardV2 != nil {
            context.setFillColor(Self.color(theme.backgroundTop))
            context.fill(canvas)
        } else if let gradient = CGGradient(colorsSpace: space, colors: [
            Self.color(theme.backgroundTop), Self.color(theme.backgroundBottom)
        ] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
        }
        context.translateBy(x: 0, y: CGFloat(size.height))
        context.scaleBy(x: scale, y: -scale)
    }

    private static func color(_ color: Color) -> CGColor {
        let resolved = color.resolve(in: EnvironmentValues())
        return CGColor(srgbRed: CGFloat(resolved.red), green: CGFloat(resolved.green),
                       blue: CGFloat(resolved.blue), alpha: CGFloat(resolved.opacity))
    }

    func color(_ role: MGColorRole) -> CGColor {
        if let color = colors[role] { return color }
        let color = Self.color(theme.color(role))
        colors[role] = color
        return color
    }

    private func attributed(_ label: String, size: Double, face: MLTextFace, color: CGColor,
                            tracking: Double = 0) -> NSAttributedString {
        NSAttributedString(string: label, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): face.font(size: size, modern: modern != nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): tracking
        ])
    }

    func textWidth(_ label: String, size: Double, face: MLTextFace, tracking: Double = 0) -> Double {
        let content = attributed(label, size: size, face: face, color: ink, tracking: tracking)
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(content), nil, nil, nil)
    }

    private func textLines(_ label: String, size: Double, face: MLTextFace, width: Double,
                           color: CGColor, tracking: Double) -> [CTLine] {
        let content = attributed(label, size: size, face: face, color: color, tracking: tracking)
        let typesetter = CTTypesetterCreateWithAttributedString(content)
        var lines: [CTLine] = []
        var offset = 0
        while offset < content.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, width + 0.01))
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count)))
            offset += count
        }
        return lines
    }

    private func paint(_ line: CTLine, x: Double, y: Double, alignment: MLTextAlignment) {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil) - CTLineGetTrailingWhitespaceWidth(line)
        let left = x - (alignment == .left ? 0 : alignment == .right ? width : width / 2)
        context.saveGState()
        context.translateBy(x: left, y: y + (ascent - descent) / 2)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func textPlate(lines: [CTLine], x: Double, y: Double, pitch: Double, alignment: MLTextAlignment) {
        guard usesTextPlates, !lines.isEmpty else { return }
        let width = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        let height = Double(lines.count) * pitch
        let leading = alignment == .left ? x : alignment == .right ? x - width : x - width / 2
        let pad = 3 * unit
        let box = CGRect(x: leading - pad, y: y - height / 2 - pad,
                         width: width + 2 * pad, height: height + 2 * pad)
        fill(box, color: stage.copy(alpha: 0.85) ?? stage, radius: 4 * unit)
    }

    func singleLine(_ label: String, x: Double, y: Double, size: Double, face: MLTextFace = .mono,
                    maxWidth: Double? = nil) {
        let content = attributed(label, size: size, face: face, color: ink)
        let line = CTLineCreateWithAttributedString(content)
        if let maxWidth, CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth {
            let ellipsis = attributed("…", size: size, face: face, color: ink)
            let marker = CTLineCreateWithAttributedString(ellipsis)
            guard let truncated = CTLineCreateTruncatedLine(line, maxWidth, .end, marker) else { return }
            paint(truncated, x: x, y: y, alignment: .center)
        } else {
            paint(line, x: x, y: y, alignment: .center)
        }
    }

    func text(_ label: String, x: Double, y: Double, size: Double, maxWidth: Double, color: CGColor? = nil,
              face: MLTextFace? = nil, alignment: MLTextAlignment = .center, tracking: Double = 0,
              lineSpacing: Double = 1.12) {
        let face = face ?? (size >= MLStyle.heading ? .heading : .label)
        let naturalWidth = textWidth(label, size: size, face: face, tracking: tracking)
        let minimum = modern == nil ? MLStyle.minimumText : smallText
        let fittedSize = max(minimum, size * min(1, maxWidth / max(1, naturalWidth)))
        let lines = textLines(label, size: fittedSize, face: face, width: maxWidth,
                              color: modern != nil ? ink : (color ?? ink), tracking: tracking)
        let pitch = fittedSize * lineSpacing
        textPlate(lines: lines, x: x, y: y, pitch: pitch, alignment: alignment)
        for (index, line) in lines.enumerated() {
            let center = y + (Double(index) - Double(lines.count - 1) / 2) * pitch
            paint(line, x: x, y: center, alignment: alignment)
        }
    }

    /// Wrap footer copy inside its own band and return the remaining diagram rectangle.
    func footer(_ captions: [String]) -> CGRect {
        let width = panel.width - 32 * unit
        let lines = captions.flatMap {
            textLines($0, size: smallText, face: .label, width: width, color: ink, tracking: 0)
        }
        let pitch = smallText * 1.4
        let y = panel.maxY - 12 * unit - Double(lines.count) * pitch
        let center = y + Double(lines.count) * pitch / 2
        textPlate(lines: lines, x: panel.midX, y: center, pitch: pitch, alignment: .center)
        for (index, line) in lines.enumerated() {
            paint(line, x: panel.midX, y: y + (Double(index) + 0.5) * pitch, alignment: .center)
        }
        let bottom = y - 24 * unit
        footerClearanceBand = bottom..<(y - 3 * unit)
        return CGRect(x: panel.minX, y: panel.minY, width: panel.width, height: bottom - panel.minY)
    }

    struct CardLayout {
        let card: CGRect
        let title: CGRect
        let content: CGRect
        let caption: CGRect?
    }

    func cardTextHeight(_ label: String, width: Double, size: Double, face: MLTextFace) -> Double {
        let natural = textWidth(label, size: size, face: face)
        let fitted = max(smallText, size * min(1, width / max(1, natural)))
        let count = textLines(label, size: fitted, face: face, width: width, color: ink, tracking: 0).count
        return Double(count) * fitted * 1.2 + 6 * unit
    }

    /// Reserve measured title and caption slots and return the rectangle left for artwork or chips.
    func contentCard(_ box: CGRect, title: String, caption: String? = nil) -> CardLayout {
        let inset = 12 * unit
        let width = box.width - 2 * inset
        let titleHeight = cardTextHeight(title, width: width, size: MLStyle.heading, face: .heading)
        let titleBox = CGRect(x: box.minX + inset, y: box.minY + unit, width: width, height: titleHeight)
        let captionBox = caption.map { label in
            let height = cardTextHeight(label, width: width, size: smallText, face: .mono)
            return CGRect(x: box.minX + inset, y: box.maxY - unit - height, width: width, height: height)
        }
        let top = titleBox.maxY + unit
        let captionTop: Double = captionBox.map { Double($0.minY) } ?? Double(box.maxY)
        let bottom = captionTop - unit
        let area = CGRect(x: box.minX + inset, y: top, width: width, height: max(0, bottom - top))
        let layout = CardLayout(card: box, title: titleBox, content: area, caption: captionBox)
        reviewedCards.append(layout)
        card(box)
        text(title, x: titleBox.midX, y: titleBox.midY, size: MLStyle.heading,
             maxWidth: width, face: .heading, lineSpacing: 1.2)
        if let caption, let captionBox {
            text(caption, x: captionBox.midX, y: captionBox.midY, size: smallText,
                 maxWidth: width, face: .mono, lineSpacing: 1.2)
        }
        return layout
    }

    func fill(_ rect: CGRect, color: CGColor, radius: Double = 0) {
        context.setFillColor(color)
        if radius > 0 {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        } else {
            context.fill(rect)
        }
    }

    func card(_ rect: CGRect, role: MGColorRole = .accent, emphasized: Bool = false, focused: Bool = false, radius: Double = MLStyle.radius, review: Bool = false) {
        if modern != nil {
            fill(rect, color: surface, radius: radius)
            let outline = focused ? highlight : emphasized ? ink : rule
            stroke(rect, color: outline, width: 2 * unit, radius: radius)
            return
        }
        let tint = color(role)
        let opacity = review ? 0.22 : emphasized ? MLStyle.emphasisOpacity : MLStyle.cardOpacity
        fill(rect, color: tint.copy(alpha: opacity) ?? tint, radius: radius)
        context.setStrokeColor(tint.copy(alpha: review ? 1 : emphasized ? 0.9 : opacity * 3) ?? tint)
        context.setLineWidth(review ? 2 : 1)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.strokePath()
    }

    func stroke(_ rect: CGRect, color: CGColor, width: Double, radius: Double = 0) {
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.strokePath()
    }

    var smallText: Double { (size == .landscape ? 30 : 28) * unit }
    var scopeTop: Double { headerArea.minY + 66 * unit }
    var scopeHeight: Double { 44 * unit }
    var scopeClearance: Double { 24 * unit }

    func header(title: String, scope: String) {
        let area = headerArea
        // Keep long titles within the title slot even when they wrap for the presenter.
        context.saveGState()
        context.clip(to: CGRect(x: area.minX, y: area.minY, width: area.width, height: 64 * unit))
        text(title, x: area.minX, y: area.minY + 30 * unit, size: 42 * unit,
             maxWidth: area.width, alignment: .left)
        context.restoreGState()

        let fit: MGScopeChipFit = scopeFit(scope)
        let chip: CGRect = scopeChip(scope)
        let radius: Double = scopeHeight / 2
        fill(chip, color: surface, radius: radius)
        stroke(chip, color: rule, width: 2 * unit, radius: radius)
        // Icon (`MGGlyph`) at the left padding when it fits, then the words (`scopeLine`), as `MGScopeChipFit` set them.
        let kind: String = MGGlyph.scopeParts(scope).kind
        let middle: Double = Double(chip.midY)
        var wordsX: Double = Double(chip.minX) + fit.padding
        if fit.showsIcon {
            let size: Double = scopeIconSize
            let icon = CGRect(x: wordsX, y: middle - size / 2, width: size, height: size)
            let glyph: MGGlyph = MGGlyph.scopeIcon(kind: kind)
            let iconColor: CGColor = glyph == .solved ? color(.good) : ink
            glyph.draw(in: context, box: icon, color: iconColor)
            wordsX += size + scopeIconGap
        }
        context.saveGState()
        if fit.clipsKind { context.clip(to: chip.insetBy(dx: CGFloat(fit.padding), dy: 0)) }
        paint(scopeLine(kind: kind, detail: fit.detail), x: wordsX, y: middle, alignment: .left)
        context.restoreGState()
    }

    var scopeIconSize: Double { smallText }
    var scopeIconGap: Double { 10 * unit }

    /// The scope chip's words in two faces, as on the board and the plate: the kind in Bricolage 600 `ink`, then
    /// " · " and the detail in DM Mono `ink2`. A nil detail gives the kind alone.
    func scopeLine(kind: String, detail: String?) -> CTLine {
        let first: NSAttributedString = attributed(kind, size: smallText, face: .heading, color: ink)
        let words = NSMutableAttributedString(attributedString: first)
        if let detail {
            words.append(attributed(" · " + detail, size: smallText, face: .mono, color: subtle))
        }
        return CTLineCreateWithAttributedString(words)
    }

    /// How the scope chip fits the header right of its 1 u inset (`MGScopeChipFit`): 16 u side padding when it fits,
    /// then 8 u, then a shortened detail. The kind is never shortened and the chip never passes the header's edge.
    func scopeFit(_ scope: String) -> MGScopeChipFit {
        let parts = MGGlyph.scopeParts(scope)
        let band: Double = Double(headerArea.width) - unit
        return MGScopeChipFit.fit(detail: parts.detail, band: band, unit: unit, iconSize: scopeIconSize,
                                  iconGap: scopeIconGap) { detail in
            let line: CTLine = self.scopeLine(kind: parts.kind, detail: detail)
            return Double(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
    }

    func scopeChip(_ scope: String) -> CGRect {
        let width: Double = scopeFit(scope).width
        let x: Double = Double(headerArea.minX) + unit
        return CGRect(x: x, y: scopeTop, width: width, height: scopeHeight)
    }

    /// Width of a status label: the drawn ✓ or ✕, its gap and the word (`status`).
    func statusWidth(_ word: String, size: Double) -> Double {
        MGGlyph.statusSize(textSize: size) + MGGlyph.statusGap(textSize: size) + textWidth(word, size: size, face: .heading)
    }

    /// A status word with its ✓ or ✕ drawn before it (`MGGlyph`, never a font character): the glyph 0.72 × the text
    /// size with a 0.3 × gap, centred on the word's cap-height midline. The glyph takes `tint`; the word follows the
    /// board's text colour. `x` is the centre, or the left edge with `.left`.
    func status(_ glyph: MGGlyph, _ word: String, x: Double, y: Double, size: Double, maxWidth: Double,
                tint: CGColor, alignment: MLTextAlignment = .center) {
        let d: Double = MGGlyph.statusSize(textSize: size)
        let gap: Double = MGGlyph.statusGap(textSize: size)
        let room: Double = max(1, maxWidth - d - gap)
        let wordWidth: Double = min(room, textWidth(word, size: size, face: .heading))
        let total: Double = d + gap + wordWidth
        let left: Double = alignment == .left ? x : x - total / 2
        let middle: Double = capMidline(y: y, size: size, face: .heading)
        glyph.draw(in: context, box: CGRect(x: left, y: middle - d / 2, width: d, height: d), color: tint)
        text(word, x: left + d + gap, y: y, size: size, maxWidth: room, face: .heading, alignment: .left)
    }

    /// The colour of a status glyph and its arrow (`MGGlyph.statusRole`): ✓ green, ✕ red.
    func statusTint(_ glyph: MGGlyph) -> CGColor { color(glyph.statusRole ?? .muted) }

    /// The cap-height midline of one line of `face` at `size` set centred on `y` (as `paint` sets it, y down): the
    /// baseline is at y + (ascent − descent) / 2, the midline half the cap height above it.
    func capMidline(y: Double, size: Double, face: MLTextFace) -> Double {
        let font: CTFont = face.font(size: size, modern: modern != nil)
        let ascent: Double = Double(CTFontGetAscent(font))
        let descent: Double = Double(CTFontGetDescent(font))
        let cap: Double = Double(CTFontGetCapHeight(font))
        let baseline: Double = y + (ascent - descent) / 2
        return baseline - cap / 2
    }

    func line(_ points: [CGPoint], color: CGColor, width: Double = MLStyle.stroke) {
        guard let first = points.first else { return }
        context.setStrokeColor(color)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.move(to: first)
        context.addLines(between: points)
        context.strokePath()
    }

    func arrow(_ points: [CGPoint], role: MGColorRole = .muted, tint customTint: CGColor? = nil) {
        guard points.count >= 2, let end = points.last else { return }
        let tint = customTint ?? color(role)
        line(points, color: tint)
        let before = points[points.count - 2]
        let angle = atan2(end.y - before.y, end.x - before.x)
        let dx = cos(angle), dy = sin(angle)
        let base = CGPoint(x: end.x - 12 * dx, y: end.y - 12 * dy)
        let halfWidth = 7.0 / 1.5
        context.setFillColor(tint)
        context.move(to: end)
        context.addLine(to: CGPoint(x: base.x - halfWidth * dy, y: base.y + halfWidth * dx))
        context.addLine(to: CGPoint(x: base.x + halfWidth * dy, y: base.y - halfWidth * dx))
        context.closePath()
        context.fillPath()
    }

    private static let chipGap = 8.0
    private static let chipPadding = 22.0 / 1.5

    func chipWidth(_ token: String) -> Double {
        let size = modern == nil ? MLStyle.detail : smallText
        return ceil(textWidth(token, size: size, face: .label)) + 2 * Self.chipPadding
    }

    func tokenGroupWidth(_ tokens: [String]) -> Double {
        tokens.reduce(0) { $0 + chipWidth($1) } + Double(tokens.count - 1) * Self.chipGap
    }

    @discardableResult
    func tokens(_ tokens: [String], in rect: CGRect, role: MGColorRole) -> Double {
        let gap = Self.chipGap, padding = Self.chipPadding
        let inset = modern == nil ? 0 : unit
        let available = max(0, rect.width - 2 * inset)
        var rows: [[(label: String, width: Double)]] = [[]]
        var used = 0.0
        for token in tokens {
            let width = min(available, chipWidth(token))
            if used + gap + width > available, used > 0 {
                rows.append([])
                used = 0
            }
            rows[rows.count - 1].append((token, width))
            used += used == 0 ? width : gap + width
        }
        for (index, row) in rows.enumerated() {
            let width = row.reduce(0) { $0 + $1.width } + Double(row.count - 1) * gap
            var x = rect.midX - width / 2
            for (token, width) in row {
                let chip = CGRect(x: x, y: rect.minY + inset + Double(index) * (MLStyle.tokenHeight + gap),
                                  width: width, height: MLStyle.tokenHeight)
                card(chip, role: role)
                if modern != nil {
                    let innerWidth = max(0, width - 2 * min(padding, width * 0.1))
                    context.saveGState()
                    context.clip(to: chip)
                    singleLine(token, x: chip.midX, y: chip.midY, size: smallText, face: .label,
                               maxWidth: innerWidth)
                    context.restoreGState()
                } else {
                    text(token, x: chip.midX, y: chip.midY, size: MLStyle.detail, maxWidth: width - 2 * padding)
                }
                x += width + gap
            }
        }
        return Double(rows.count) * (MLStyle.tokenHeight + gap) - gap + 2 * inset
    }

    static func number(_ value: Double, precision: String = "%.4g") -> String {
        String(format: precision, locale: Locale(identifier: "en_US_POSIX"), value == 0 ? 0 : value)
    }
}
