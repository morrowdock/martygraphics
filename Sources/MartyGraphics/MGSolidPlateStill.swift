// SPDX-License-Identifier: Apache-2.0
import Foundation
import CoreGraphics
import CoreText

// Design v2 phase 3, the drawing half of a plate still (`MGSolidPlateLayout`, in Solid/, holds the layout and the
// checks; this file stays outside Solid/, which is Foundation only): the render on its Studio plate, the title, the
// scope chip, part labels with cased leaders and anchor dots, and the hero readout, in Bricolage Grotesque and DM Mono
// (the bundled fonts). Inside the plate everything uses the Studio tokens, because the plate is Studio in both themes;
// outside it the frame's theme. Pixels only. `draw` refuses a composition whose checks did not all pass.

@_spi(Experimental) public enum MGSolidPlateStill {
    private static let fonts: (display: CTFontDescriptor?, mono: CTFontDescriptor?) = {
        func descriptor(mono: Bool) -> CTFontDescriptor? {
            guard let url = MGTheme.boardFontURL(mono: mono) else { return nil }
            let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
            return list?.first
        }
        return (descriptor(mono: false), descriptor(mono: true))
    }()

    /// The face at `size` pixels: Bricolage Grotesque on its weight axis, or DM Mono; system fallbacks when the bundled
    /// fonts are missing.
    public static func font(_ face: MGPlateFace, size: Double) -> CTFont {
        let s = CGFloat(size)
        if face == .mono {
            if let d = fonts.mono { return CTFontCreateWithFontDescriptor(d, s, nil) }
            return CTFontCreateWithName("Menlo-Regular" as CFString, s, nil)
        }
        let weight: Double = face == .display700 ? 700 : 600
        if let d = fonts.display {
            // OpenType variation axis tag 'wght'.
            let tag = NSNumber(value: 0x77676874) as CFNumber
            let styled = CTFontDescriptorCreateCopyWithVariation(d, tag, CGFloat(weight))
            return CTFontCreateWithFontDescriptor(styled, s, nil)
        }
        return CTFontCreateWithName((face == .display700 ? "Helvetica-Bold" : "Helvetica") as CFString, s, nil)
    }

    /// Tracking of each face in em: titles -0.02, labels -0.005, numbers 0.
    static func tracking(_ face: MGPlateFace) -> Double {
        switch face {
        case .display700: return -0.02
        case .display600: return -0.005
        case .mono: return 0
        }
    }

    static func line(_ text: String, _ face: MGPlateFace, _ size: Double, _ color: [Double]) -> CTLine {
        let kern: Double = tracking(face) * size
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(face, size: size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cg(color),
            NSAttributedString.Key(kCTKernAttributeName as String): NSNumber(value: kern),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    /// The real width of a line of text (CoreText, the bundled fonts): the measure `compose` lays out with.
    public static func measure(_ text: String, _ face: MGPlateFace, _ size: Double) -> Double {
        let l = line(text, face, size, [0, 0, 0])
        return Double(CTLineGetTypographicBounds(l, nil, nil, nil))
    }

    static func cg(_ c: [Double], _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: CGFloat(alpha))
    }

    /// `MGSolidPlateLayout.compose` with CoreText's real text widths.
    public static func compose(document: MGSolidDocument, theme: MGPlateTheme, width: Int, height: Int, title: String,
                               scope: MGPlateScope, readout: MGPlateReadout?, labels: [MGPlateLabelSpec]) -> MGSolidPlateComposition {
        MGSolidPlateLayout.compose(document: document, theme: theme, width: Double(width), height: Double(height), title: title,
                                   scope: scope, readout: readout, labels: labels, measure: measure)
    }

    /// The render of a composition: the Studio look at the full frame size, with the composition's view, pose and
    /// camera, the model clipped to its subject window. Nil when no Metal device is available.
    public static func render(_ c: MGSolidPlateComposition, document: MGSolidDocument) -> CGImage? {
        let r = MGSolidRenderer(document: document, look: .studio)
        r.show(c.view)
        r.highlight([], dimOthers: false)
        r.apply(c.params)
        r.setCamera(c.camera)
        let w = Int(c.frame.width.rounded()), h = Int(c.frame.height.rounded())
        return r.render(width: w, height: h, clip: c.window)
    }

    /// Why `draw` drew nothing: the composition's failed checks (`MGSolidPlateReport.failures`), or `context` when no
    /// bitmap could be made.
    public struct Refusal: Error, Equatable, Sendable {
        public var failures: [String]
    }

    /// Draws a composition over its render: the frame, the plate, the chrome, the labels and the readout. Only a
    /// composition whose every check passed is drawn; otherwise this throws `Refusal` with the failed checks, so an
    /// unchecked anchor, leader or label never reaches pixels.
    public static func draw(_ c: MGSolidPlateComposition, render: CGImage) throws -> CGImage {
        guard c.report.ok else { throw Refusal(failures: c.report.failures) }
        let w = Int(c.frame.width.rounded()), h = Int(c.frame.height.rounded())
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Refusal(failures: ["context"]) }
        let full = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        let frame = c.theme.palette
        let plate = MGPlatePalette.studio
        let fr = c.frame
        // The backdrop: Studio shows the render's own backdrop across the frame; Paper shows its stage with the render on
        // a Studio plate. Drawn before the flip, so the image lands upright.
        if c.theme == .studio {
            ctx.draw(render, in: full)
        } else {
            ctx.setFillColor(cg(frame.stage))
            ctx.fill(full)
            ctx.saveGState()
            let radius = CGFloat(fr.plateRadius)
            let box = CGRect(x: CGFloat(fr.plate.x), y: CGFloat(fr.height - fr.plate.maxY), width: CGFloat(fr.plate.width),
                             height: CGFloat(fr.plate.height))
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
            ctx.draw(render, in: full)
            ctx.restoreGState()
        }
        // Everything else in top-left coordinates; text is drawn with an unflipped text matrix.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        drawTitle(ctx, c, frame)
        drawChip(ctx, c, frame)
        for l in c.labels { drawLeader(ctx, l, fr.unit, plate) }
        for l in c.labels { drawLabel(ctx, l, fr, plate) }
        if let r = c.readout, let box = fr.readout {
            drawReadout(ctx, r, box, fr, fr.readoutInPlate ? plate : frame)
        }
        guard let image = ctx.makeImage() else { throw Refusal(failures: ["context"]) }
        return image
    }

    /// Draws `line` with its left end at `x` and its baseline centred in the band `top ..< top + height`.
    static func drawLine(_ ctx: CGContext, _ l: CTLine, x: Double, top: Double, height: Double) {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(l, &ascent, &descent, &leading)
        let a = Double(ascent), d = Double(descent)
        let baseline: Double = top + (height - (a + d)) / 2 + a
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(baseline))
        CTLineDraw(l, ctx)
        ctx.restoreGState()
    }

    static func drawTitle(_ ctx: CGContext, _ c: MGSolidPlateComposition, _ p: MGPlatePalette) {
        let t = c.frame.type
        for (i, s) in c.frame.titleLines.enumerated() {
            let top: Double = c.frame.title.y + Double(i) * t.titleLine
            drawLine(ctx, line(s, .display700, t.title, p.ink), x: c.frame.title.x, top: top, height: t.titleLine)
        }
    }

    static func drawChip(_ ctx: CGContext, _ c: MGSolidPlateComposition, _ p: MGPlatePalette) {
        let fr = c.frame, u = fr.unit, t = fr.type
        let box = CGRect(x: CGFloat(fr.chip.x), y: CGFloat(fr.chip.y), width: CGFloat(fr.chip.width), height: CGFloat(fr.chip.height))
        let r: CGFloat = box.height / 2
        let pill = CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.addPath(pill)
        ctx.setFillColor(cg(p.surface))
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: box.insetBy(dx: CGFloat(u), dy: CGFloat(u)), cornerWidth: r - CGFloat(u),
                           cornerHeight: r - CGFloat(u), transform: nil))
        ctx.setStrokeColor(cg(p.rule))
        ctx.setLineWidth(CGFloat(2 * u))
        ctx.strokePath()
        // Icon: a check in a circle (solved) or a half-filled circle.
        let d: Double = t.caption
        let ix: Double = fr.chip.x + 16 * u
        let iy: Double = fr.chip.y + (fr.chip.height - d) / 2
        let icon = CGRect(x: CGFloat(ix), y: CGFloat(iy), width: CGFloat(d), height: CGFloat(d))
        let stroke: CGFloat = CGFloat(max(2, 0.09 * d))
        if c.scope.solved {
            ctx.setStrokeColor(cg(p.good))
            ctx.setLineWidth(stroke)
            ctx.strokeEllipse(in: icon.insetBy(dx: stroke / 2, dy: stroke / 2))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: CGPoint(x: CGFloat(ix + 0.28 * d), y: CGFloat(iy + 0.52 * d)))
            ctx.addLine(to: CGPoint(x: CGFloat(ix + 0.44 * d), y: CGFloat(iy + 0.68 * d)))
            ctx.addLine(to: CGPoint(x: CGFloat(ix + 0.73 * d), y: CGFloat(iy + 0.36 * d)))
            ctx.strokePath()
        } else {
            ctx.setStrokeColor(cg(p.ink))
            ctx.setLineWidth(stroke)
            ctx.strokeEllipse(in: icon.insetBy(dx: stroke / 2, dy: stroke / 2))
            ctx.addArc(center: CGPoint(x: icon.midX, y: icon.midY), radius: icon.width / 2 - stroke / 2,
                       startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
            ctx.closePath()
            ctx.setFillColor(cg(p.ink))
            ctx.fillPath()
        }
        var x: Double = ix + d + 10 * u
        let kind = line(c.scope.kind, .display600, t.caption, p.ink)
        drawLine(ctx, kind, x: x, top: fr.chip.y, height: fr.chip.height)
        x += measure(c.scope.kind, .display600, t.caption)
        let rest = line(" · " + c.scope.detail, .mono, t.caption, p.ink2)
        drawLine(ctx, rest, x: x, top: fr.chip.y, height: fr.chip.height)
    }

    static func path(_ points: [MGVec2]) -> CGPath {
        let p = CGMutablePath()
        guard let first = points.first else { return p }
        p.move(to: CGPoint(x: CGFloat(first.x), y: CGFloat(first.y)))
        for q in points.dropFirst() { p.addLine(to: CGPoint(x: CGFloat(q.x), y: CGFloat(q.y))) }
        return p
    }

    /// A leader: `thin` (3 u) in `ink2` over a 3 u `stage` casing on each side, round caps and joins; the 7 u anchor dot
    /// in `ink` over its casing.
    static func drawLeader(_ ctx: CGContext, _ l: MGPlateLabel, _ u: Double, _ p: MGPlatePalette) {
        let leader = path(l.leader)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(leader)
        ctx.setStrokeColor(cg(p.stage))
        ctx.setLineWidth(CGFloat(9 * u))
        ctx.strokePath()
        ctx.addPath(leader)
        ctx.setStrokeColor(cg(p.ink2))
        ctx.setLineWidth(CGFloat(3 * u))
        ctx.strokePath()
        let r: Double = MGSolidPlateLayout.dotRadius * u
        let ring: Double = r + 3 * u
        let a = l.anchor
        ctx.setFillColor(cg(p.stage))
        ctx.fillEllipse(in: CGRect(x: CGFloat(a.x - ring), y: CGFloat(a.y - ring), width: CGFloat(2 * ring), height: CGFloat(2 * ring)))
        ctx.setFillColor(cg(p.ink))
        ctx.fillEllipse(in: CGRect(x: CGFloat(a.x - r), y: CGFloat(a.y - r), width: CGFloat(2 * r), height: CGFloat(2 * r)))
    }

    /// A label: the words in `label` role and `ink`, the detail under them in `caption` role and `ink2`, aligned to the
    /// leader's side. A plated label gets a `surface2` plate with a 3 u casing first.
    static func drawLabel(_ ctx: CGContext, _ l: MGPlateLabel, _ fr: MGSolidPlateFrame, _ p: MGPlatePalette) {
        let u = fr.unit, t = fr.type
        if l.plated {
            let box = CGRect(x: CGFloat(l.box.x - 12 * u), y: CGFloat(l.box.y - 8 * u), width: CGFloat(l.box.width + 24 * u),
                             height: CGFloat(l.box.height + 16 * u))
            let radius = CGFloat(10 * u)
            ctx.addPath(CGPath(roundedRect: box.insetBy(dx: CGFloat(-3 * u), dy: CGFloat(-3 * u)), cornerWidth: radius + CGFloat(3 * u),
                               cornerHeight: radius + CGFloat(3 * u), transform: nil))
            ctx.setFillColor(cg(p.stage))
            ctx.fillPath()
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(cg(p.surface2))
            ctx.fillPath()
        }
        let words = line(l.text, .display600, t.label, p.ink)
        let wordsWidth: Double = measure(l.text, .display600, t.label)
        let x0: Double = l.align == .right ? l.box.maxX - wordsWidth : l.box.x
        drawLine(ctx, words, x: x0, top: l.box.y, height: t.labelLine)
        if let detail = l.detail {
            let d = line(detail, .mono, t.caption, p.ink2)
            let dw: Double = measure(detail, .mono, t.caption)
            let x1: Double = l.align == .right ? l.box.maxX - dw : l.box.x
            drawLine(ctx, d, x: x1, top: l.box.y + t.labelLine, height: t.captionLine)
        }
    }

    /// The result chip: `highlightWash` fill, a 3 u `stage` casing and a 3 u `highlightRing` outside it, radius 10 u; the
    /// symbol in Bricolage 600 and the value in DM Mono, both in `ink`.
    static func drawReadout(_ ctx: CGContext, _ r: MGPlateReadout, _ box: MGAnnotationRect, _ fr: MGSolidPlateFrame, _ p: MGPlatePalette) {
        let u = fr.unit, t = fr.type
        let rect = CGRect(x: CGFloat(box.x), y: CGFloat(box.y), width: CGFloat(box.width), height: CGFloat(box.height))
        for layer in MGFrameGrid.readoutLayers(unit: u) {
            let grow = CGFloat(layer.outset)
            let radius = CGFloat(layer.radius)
            let color: [Double]
            switch layer.layer {
            case .ring: color = p.highlightRing
            case .casing: color = p.stage
            case .wash: color = p.highlightWash
            }
            ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: -grow, dy: -grow), cornerWidth: radius, cornerHeight: radius,
                               transform: nil))
            ctx.setFillColor(cg(color))
            ctx.fillPath()
        }
        var x: Double = box.x + 20 * u
        drawLine(ctx, line(r.symbol, .display600, t.value, p.ink), x: x, top: box.y, height: box.height)
        x += measure(r.symbol, .display600, t.value) + 14 * u
        drawLine(ctx, line(r.value, .mono, t.value, p.ink), x: x, top: box.y, height: box.height)
    }
}
