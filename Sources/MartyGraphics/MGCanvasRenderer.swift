// SPDX-License-Identifier: Apache-2.0
import SwiftUI
import CoreText

/// Everything one 2D frame needs. Built by `MartyGraphicsView` each tick; pure input, so snapshots are reproducible.
public struct MGRenderInput {
    public var scene: MGScene
    public var items: [MGItem]
    public var viewport: MGViewport
    /// Reference pane size for typography when the viewport is cropped during a slide.
    var textFitSize: CGSize? = nil
    var drawsBackground = true
    var allowsFocus = true
    var labelBounds: CGRect?
    public var theme: MGTheme = .studio
    /// Draw-on progress per item id, 0...1. Missing means fully drawn.
    public var appear: [String: Double] = [:]
    public var focus: String?
    /// Items to point at (selection / "look here"): glow rings.
    public var emphasis: Set<String> = []
    /// Numbered markers (item id → n) matching an object list, so list and picture correspond.
    public var markers: [String: Int] = [:]
    public var time: Double = 0
    /// Emphasised table rows (0-based, header included) and cells (row × columns + column), by table id: an
    /// explainer beat's `highlight` of `t.r2` or `t.r1c0`. Presentation only; empty by default.
    public var tableRows: [String: Set<Int>] = [:]
    public var tableCells: [String: Set<Int>] = [:]
    /// Opacity per item id, 0...1 (a step transition fading items in or out, `MGStepTransition`); missing means
    /// opaque. It multiplies the item's marks and its label. A board using `.bounded` sets it.
    public var opacity: [String: Double] = [:]
    /// Optional checked scope supplied by the render host. An empty string hides the chip.
    public var scope: String? = nil
    /// The draw-on motion for bodies and nodes. Bounded pops settle exactly at their final size.
    public var transitionStyle: MGTransitionStyle = .bounded
    /// Where the v2 focus choreography stands (`MGFocusMotion`): settled unless the live board is changing step, so
    /// exports and snapshots draw the settled focus.
    var focusMotion: MGFocusMotion = .settled
    /// The focus of the step the board is leaving, whose ring and wash fade out (`MGFocusMotion.leaving`).
    var leavingFocus: String? = nil
    /// True when `focus` already is the focus to draw (`MGCanvasRenderer.resolvedFocus` of the step the board shows),
    /// as the live board's choreography sets it: the renderer then does not look for a highlight among the drawn
    /// items, which during a step change still hold the leaving step's fading highlight.
    var focusResolved = false
    /// Selection uses the same resolved positions and viewport that are handed to the renderer.
    func hit(_ point: CGPoint, among selectable: Set<String>? = nil) -> MGItem? {
        MGLayout.hit(point, items: items, viewport: viewport, among: selectable)
    }
    public init(scene: MGScene, items: [MGItem], viewport: MGViewport, theme: MGTheme = .studio, appear: [String: Double] = [:], focus: String? = nil, time: Double = 0) {
        self.scene = scene; self.items = items; self.viewport = viewport; self.theme = theme; self.appear = appear; self.focus = focus; self.time = time
    }
}

/// SwiftUI Canvas renderer for 2D scenes: neon-on-dark board, glowing vectors drawn on from the body's edge,
/// collision-free labels and focus treatments. No state; `MartyGraphicsView` owns time and steps.
public enum MGCanvasRenderer {
    static let layer: [MGKind: Int] = [.axes: 0, .plot: 0, .bars: 0, .incline: 1, .line: 1, .orbit: 1, .path: 2, .rope: 2, .spring: 3,
                                       .pulley: 3, .edge: 3, .body: 4, .node: 4, .array: 4, .vector: 5, .highlight: 6, .text: 7, .table: 4, .region: 0,
                                       .function: 0, .field: 0, .curve: 0]

    /// Math text (MGMathText) typeset centred at `at`: each run drawn with its baseline where the layout puts it
    /// (variables and lower-case Greek italic, the rest upright, scripts smaller), and the layout's strokes (fraction
    /// bars, root signs, tall parentheses, absolute-value bars) in the item's colour. `MGMathText.fit` keeps it inside
    /// a canvas `canvas` wide: scaled down as a whole to fit, never below `MGMathText.minimumSize`, and clipped at the
    /// right margin below that. Returns the drawn box (the clipped one when clipped), which `MGLayout.bounds` matches.
    static func mathText(_ ctx: GraphicsContext, _ math: MGMathText, at: CGPoint, canvas: CGSize, color: Color, opacity: Double) -> CGRect {
        var resolved: [String: GraphicsContext.ResolvedText] = [:]
        func run(_ text: String, _ size: Double, _ italic: Bool) -> GraphicsContext.ResolvedText {
            let key = "\(italic ? 1 : 0) \(size) \(text)"
            if let r = resolved[key] { return r }
            var t = Text(text).font(.system(size: CGFloat(size), weight: .regular, design: .serif))
            if italic { t = t.italic() }
            let r = ctx.resolve(t.foregroundColor(color))
            resolved[key] = r
            return r
        }
        let room = CGSize(width: 2000, height: 400)
        let layout = math.layout(size: MGMathText.boardSize) { text, size, italic in Double(run(text, size, italic).measure(in: room).width) }
        let fit = MGMathText.fit(width: layout.width, centre: Double(at.x), canvas: Double(canvas.width))
        let scale = CGFloat(fit.scale)
        let origin = CGPoint(x: CGFloat(fit.left), y: at.y + CGFloat(layout.ascent - layout.descent) * scale / 2)
        let box = CGRect(x: origin.x, y: origin.y - CGFloat(layout.ascent) * scale, width: CGFloat(fit.width),
                         height: CGFloat(layout.ascent + layout.descent) * scale)
        var c = ctx; c.opacity *= opacity
        if fit.clipped { c.clip(to: Path(box.insetBy(dx: 0, dy: -4))) }
        // Layout coordinates from here: the baseline's left end at the origin, scaled as a whole.
        c.translateBy(x: origin.x, y: origin.y)
        c.scaleBy(x: scale, y: scale)
        for r in layout.runs {
            let t = run(r.text, r.size, r.italic)
            c.draw(t, at: CGPoint(x: CGFloat(r.x), y: CGFloat(r.y) - t.firstBaseline(in: room)), anchor: .topLeading)
        }
        for s in layout.strokes where s.points.count > 1 {
            var path = Path()
            path.addLines(s.points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
            c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: CGFloat(s.width), lineCap: .round, lineJoin: .round))
        }
        return box
    }

    /// Draw order rank of an item (lower first).
    static func rank(_ item: MGItem) -> Int { layer[item.kind] ?? 0 }

    /// Items in draw order: by rank, then in the given order (an explicit stable order, so equal ranks never swap).
    static func ordered(_ items: [MGItem]) -> [MGItem] {
        items.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    public static func draw(_ input: MGRenderInput, in ctx: GraphicsContext) { draw(input, in: ctx, layer: .all) }

    /// Draws one frame, or one layer of it (`MGCanvasLayer`): `.base(ids)` under `.live(ids)` composites to the frame
    /// that `.all` draws, so a host can keep the base (the board, the grid and the static items below every moving
    /// item, `MGCanvasLayers`) and redraw only the live layer while motion plays.
    public static func draw(_ input: MGRenderInput, in ctx: GraphicsContext, layer selection: MGCanvasLayer) {
        if let plan = input.scene.layer2d {
            guard selection.drawsBoard else { return }
            let frame = input.time.isFinite ? min(plan.durationFrames - 1, max(0, Int((min(60, max(0, input.time)) * 30).rounded(.down)))) : 0
            if let image = try? MGProgrammaticVideo.frame(frame, in: plan) {
                ctx.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: input.viewport.size))
            }
            return
        }
        let vp = input.viewport
        let size = vp.size
        var theme = input.theme
        let fit = input.textFitSize ?? size
        let unit = MGTheme.boardUnit(fit: fit)
        if theme.v2 != nil { theme.fitBoardTypography(fit) }
        // Board.
        let rect = CGRect(origin: .zero, size: size)
        if selection.drawsBoard, input.drawsBackground, theme.v2 != nil {
            ctx.fill(Path(rect), with: .color(theme.backgroundTop))
        } else if selection.drawsBoard, input.drawsBackground {
            ctx.fill(Path(roundedRect: rect, cornerRadius: 0),
                     with: .linearGradient(Gradient(colors: [theme.backgroundTop, theme.backgroundBottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            if !input.scene.is3D { grid(ctx, vp, input.scene, theme) }
        }

        let byID = Dictionary(input.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var labels: [MGLayout.LabelRequest] = []
        var labelStyle: [String: (String, Color, Double)] = [:]
        var obstacles: [CGRect] = []
        if selection.drawsOverlays, let chip = drawScopeChip(ctx, input, theme, size, unit) {
            obstacles.append(chip)
        }
        let orderedItems = ordered(input.items)
        // The focus choreography (`focusFrame`): marks dim as `motion.dim` goes to 1; the ring, the wash and a focused
        // vector's treatment start with the ring (`ringID`); the old ring and wash fade out.
        let focus: FocusFrame = focusFrame(input, orderedItems, byID, theme)
        let ringID: String? = focus.ringID
        let firstPlotID = orderedItems.first(where: { $0.kind == .plot })?.id

        let fan = vectorFan(input.items)

        for item in orderedItems {
            let transitionOpacity = min(1, max(0, input.opacity[item.id] ?? 1))
            let dimming: Double = focusOpacity(item, focusID: focus.dimsFor, theme: theme, progress: focus.motion.dim)
            let fade: Double = transitionOpacity * dimming
            guard fade > 0.001 else { continue }
            let drawn = selection.draws(item.id)
            // The base layer skips everything else; the live layer still lays out a base item's label and obstacle.
            if !drawn && !selection.drawsOverlays { continue }
            var ctx = ctx
            if fade < 1 { ctx.opacity *= fade }
            if !drawn { ctx.clip(to: Path()) }
            if drawn { drawFocusWash(ctx, item, focus, input.items, vp, theme, unit) }
            let p = ease(input.appear[item.id] ?? 1)
            let color = theme.color(item.color)
            // A selected/emphasised object's own label takes the emphasis colour (the object keeps its semantic colour),
            // so ring and words read as one.
            let labelColor = theme.v2 == nil && input.emphasis.contains(item.id) ? theme.color(.yellow) : color
            func label(_ text: String?, at anchor: CGPoint, dir: CGVector, alpha: Double = 1) {
                guard let text, !text.isEmpty, alpha * fade > 0.01 else { return }
                let s = ctx.resolve(Text(text).font(boardFont(theme, size: 13, weight: .semibold, label: true))).measure(in: CGSize(width: 400, height: 60))
                // Whole-point sizes: with the placer's whole-point origins every label edge sits on the pixel grid.
                let size = CGSize(width: (s.width + 14).rounded(.up), height: (s.height + 8).rounded(.up))
                let needsClearance = item.kind == .vector || item.kind == .plot
                let clearance: CGFloat = theme.v2 != nil && needsClearance ? 12 * unit : 0
                labels.append(.init(id: item.id + "#" + String(labels.count), anchor: anchor, direction: dir,
                                    size: size, clearance: clearance))
                labelStyle[labels.last!.id] = (text, labelColor, alpha * fade)
            }
            switch item.kind {
            case .body:
                drawBody(ctx, item, vp, theme, color, p, unit, input, &obstacles, label)
            case .incline:
                drawIncline(ctx, item, vp, theme, color, input, &obstacles, label)
            case .line:
                drawLine(ctx, item, vp, color, p)
            case .vector:
                drawVector(ctx, item, vp, theme, color, p, unit, byID, ringID, fan, label)
            case .axes:
                drawAxes(ctx, item, vp, theme, color)
            case .plot:
                let series = theme.v2 != nil && item.id == firstPlotID ? theme.color(.blue) : color
                plot(ctx, item, vp, theme, series, p, unit: unit)
                if let o = item.pts.first { label(item.label, at: vp.point(o + MGPoint(item.n("w") / 2, item.n("h"))), dir: CGVector(dx: 0, dy: -1)) }
                let plotBounds = MGLayout.bounds(item, in: input.items, vp) ?? .null
                let gap: CGFloat = theme.v2 == nil ? 0 : 12 * unit
                obstacles.append(plotBounds.insetBy(dx: -gap, dy: -gap))
            case .spring:
                drawSpring(ctx, item, vp, theme, color, input, &obstacles, label)
            case .pulley:
                drawPulley(ctx, item, vp, theme, color)
            case .rope:
                var path = Path(); path.addLines(item.pts.map(vp.point))
                ctx.stroke(path, with: .color(theme.ink.opacity(0.75)), lineWidth: 2)
            case .orbit:
                drawOrbit(ctx, item, vp, color, p, label)
            case .path:
                drawPath(ctx, item, vp, theme, color, p)
            case .text:
                let start = obstacles.count
                drawText(ctx, item, vp, theme, color, p, &obstacles)
                if theme.v2 != nil {
                    let gap = 12 * unit
                    for index in start..<obstacles.count {
                        obstacles[index] = obstacles[index].insetBy(dx: -gap, dy: -gap)
                    }
                }
            case .highlight:
                drawHighlight(ctx, item, vp, theme, color, p, unit, input, byID, label)
            case .bars:
                bars(ctx, item, vp, theme, p)
                obstacles.append(MGLayout.bounds(item, in: input.items, vp) ?? .null)
            case .array:
                array(ctx, item, vp, theme, color, p)
                obstacles.append(MGLayout.bounds(item, in: input.items, vp) ?? .null)
                if let l = item.label, let c = item.pts.first {
                    label(l, at: vp.point(c + MGPoint(0, item.n("cell", 1) / 2)), dir: CGVector(dx: 0, dy: -1))
                }
            case .region:
                guard item.pts.count >= 3 else { continue }
                var shape = Path(); shape.addLines(item.pts.map(vp.point)); shape.closeSubpath()
                var zone = ctx; zone.opacity *= p
                zone.fill(shape, with: .color(color.opacity(0.20)))
                zone.stroke(shape, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 1.8, dash: item.has("dashed") ? [6, 5] : []))
                if let r = MGLayout.bounds(item, in: input.items, vp) { label(item.label, at: CGPoint(x: r.midX, y: r.minY), dir: CGVector(dx: 0, dy: -1)) }
            case .table:
                drawTable(ctx, item, vp, theme, color, p, input, &obstacles)
            case .function:
                functionGraph(ctx, item, vp, theme, color, p)
                if let o = item.pts.first { label(item.label, at: vp.point(o + MGPoint(item.n("w") / 2, item.n("h"))), dir: CGVector(dx: 0, dy: -1)) }
                obstacles.append(MGLayout.bounds(item, in: input.items, vp) ?? .null)
            case .field:
                vectorField(ctx, item, vp, theme, color, p)
                if let o = item.pts.first { label(item.label, at: vp.point(o + MGPoint(item.n("w") / 2, item.n("h"))), dir: CGVector(dx: 0, dy: -1)) }
                obstacles.append(MGLayout.bounds(item, in: input.items, vp) ?? .null)
            case .curve:
                planarCurve(ctx, item, vp, theme, color, p)
                if let o = item.pts.first { label(item.label, at: vp.point(o + MGPoint(item.n("w") / 2, item.n("h"))), dir: CGVector(dx: 0, dy: -1)) }
                obstacles.append(MGLayout.bounds(item, in: input.items, vp) ?? .null)
            case .node:
                drawNode(ctx, item, vp, theme, color, p, input, &obstacles)
            case .edge:
                drawEdge(ctx, item, vp, color, p, byID, label)
            }
        }
        // The base layer ends with the items: rings, markers, the focus ring and labels belong to the live layer.
        guard selection.drawsOverlays else { return }

        drawOverlayMarks(ctx, input, vp, theme, unit, byID, focus, &obstacles)
        drawLabels(ctx, theme, input.labelBounds ?? rect, labels, labelStyle, obstacles,
                   keepInside: input.labelBounds != nil)
    }

    static func drawExportScopeChip(_ ctx: GraphicsContext, input: MGRenderInput, scope: String, safe: CGRect) {
        var scoped = input
        scoped.scope = scope
        var theme = input.theme
        let size = input.viewport.size
        let unit = MGTheme.boardUnit(fit: size)
        theme.textScale = 2 * unit
        _ = drawScopeChip(ctx, scoped, theme, size, unit, safeArea: safe)
    }

    private static func drawScopeChip(_ ctx: GraphicsContext, _ input: MGRenderInput, _ theme: MGTheme,
                                      _ size: CGSize, _ unit: CGFloat, safeArea: CGRect? = nil) -> CGRect? {
        guard let style = theme.v2, let scope = input.scope ?? scopeText(input.scene), !scope.isEmpty else { return nil }
        let portrait: Bool = size.height > size.width
        let safe: CGRect = safeArea ?? MGTheme.boardSafeArea(size: size, unit: unit)
        // The 2 u outline is centred on the pill's edge, so 1 u of it lies outside the fill: the fill fits a band 1 u
        // inside the safe area's sides and top. Edges, not `insetBy`: a short pane's safe area can be 0 tall (9:16 at
        // 170 × 278), and `insetBy` would then give `CGRect.null`, which places the chip at infinity.
        let bandMinX: CGFloat = safe.minX + unit
        let bandMaxX: CGFloat = safe.maxX - unit
        let bandTop: CGFloat = safe.minY + unit
        let bandWidth: CGFloat = max(0, bandMaxX - bandMinX)
        // The plate's chip metrics (`MGFrameGrid`): 1.85 × the `caption` size tall, the icon at the caption size and a
        // 10 u gap before the words. The width follows `MGScopeChipFit`: 16 u side padding when it fits, then 8 u,
        // then a shortened detail; the kind is never shortened and the chip never leaves the safe area.
        let parts = MGGlyph.scopeParts(scope)
        let caption: CGFloat = max(1, (15 * theme.textScale).rounded())
        let iconGap: CGFloat = 10 * unit
        let words = ScopeChipWords(ctx: ctx, theme: theme, kind: parts.kind, unit: unit)
        let fit: MGScopeChipFit = MGScopeChipFit.fit(detail: parts.detail, band: Double(bandWidth), unit: Double(unit),
                                                     iconSize: Double(caption), iconGap: Double(iconGap),
                                                     measure: { Double(words.width(words.resolve($0))) })
        let left: CGFloat = bandMinX.rounded(.up)
        let snapped: CGFloat = bandMaxX.rounded(.down) - left // whole pixels inside the band
        let width: CGFloat = min(CGFloat(fit.width), max(0, snapped))
        let height = CGFloat(MGFrameGrid.scopeChipHeight(caption: Double(caption)))
        let right: CGFloat = (bandMaxX - width).rounded(.down)
        let x: CGFloat = portrait ? left : max(left, right)
        let chip = CGRect(x: x, y: bandTop.rounded(.up), width: width, height: height)
        let pill = Path(roundedRect: chip, cornerRadius: height / 2)
        ctx.fill(pill, with: .color(style.surface))
        ctx.stroke(pill, with: .color(style.rule), lineWidth: 2 * unit)
        let padding = CGFloat(fit.padding)
        var wordsX: CGFloat = chip.minX + padding
        if fit.showsIcon {
            let icon = CGRect(x: wordsX, y: chip.midY - caption / 2, width: caption, height: caption)
            let glyph = MGGlyph.scopeIcon(kind: parts.kind)
            let iconColor: Color = glyph == .solved ? theme.color(.good) : theme.ink
            drawGlyph(ctx, glyph, in: icon, color: iconColor)
            wordsX = icon.maxX + iconGap
        }
        var text = ctx
        if fit.clipsKind { text.clip(to: Path(chip.insetBy(dx: padding, dy: 0))) }
        text.draw(words.resolve(fit.detail), at: CGPoint(x: wordsX, y: chip.midY), anchor: .leading)
        let keepOut: CGFloat = (24 + 1) * unit // space.md plus the chip outline
        return chip.insetBy(dx: -keepOut, dy: -keepOut)
    }

    /// The scope chip's words: the kind in Bricolage 600 `ink`, then " · detail" in DM Mono `ink2`.
    private struct ScopeChipWords {
        let ctx: GraphicsContext
        let kind: Text
        let mono: Font
        let detailColor: Color
        let singleLine: CGSize

        init(ctx: GraphicsContext, theme: MGTheme, kind: String, unit: CGFloat) {
            self.ctx = ctx
            let display: Font = MGCanvasRenderer.boardFont(theme, size: 15, weight: .semibold)
            self.kind = Text(verbatim: kind).font(display).foregroundColor(theme.ink)
            self.mono = MGCanvasRenderer.boardFont(theme, size: 15, mono: true)
            self.detailColor = theme.subtleInk
            self.singleLine = CGSize(width: 10_000, height: 60 * unit)
        }

        func resolve(_ detail: String?) -> GraphicsContext.ResolvedText {
            guard let detail else { return ctx.resolve(kind) }
            let rest: Text = Text(verbatim: " · " + detail).font(mono).foregroundColor(detailColor)
            return ctx.resolve(kind + rest)
        }

        func width(_ text: GraphicsContext.ResolvedText) -> CGFloat { text.measure(in: singleLine).width }
    }

    /// Draws an `MGGlyph` in `box` at the glyph set's one stroke weight.
    static func drawGlyph(_ ctx: GraphicsContext, _ glyph: MGGlyph, in box: CGRect, color: Color) {
        let paths = glyph.paths(in: box)
        let size = Double(min(box.width, box.height))
        let width = CGFloat(MGGlyph.strokeWidth(size: size))
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        ctx.stroke(Path(paths.stroke), with: .color(color), style: style)
        if let fill = paths.fill { ctx.fill(Path(fill), with: .color(color)) }
    }

    private static func vectorFan(_ items: [MGItem]) -> [String: CGFloat] {
        // Parallel arrows on one body fan out sideways so they never hide each other.
        var fan: [String: CGFloat] = [:]
        let fanned: [(MGItem, Int)] = items.compactMap { item in
            guard item.kind == .vector, item.ref != nil, let angle = fanAngle(item.n("angle")) else { return nil }
            return (item, angle)
        }
        let groups = Dictionary(grouping: fanned) { "\($0.0.ref!)|\($0.1)" }.mapValues { $0.map(\.0) }
        for (_, group) in groups where group.count > 1 {
            let center: CGFloat = CGFloat(group.count - 1) / 2
            for (index, vector) in group.enumerated() {
                fan[vector.id] = (CGFloat(index) - center) * 11
            }
        }
        return fan
    }

    private typealias ItemLabel = (String?, CGPoint, CGVector, Double) -> Void

    private static func drawBody(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                 _ color: Color, _ p: Double, _ unit: CGFloat, _ input: MGRenderInput, _ obstacles: inout [CGRect], _ label: ItemLabel) {
        guard let c = item.pts.first.map(vp.point) else { return }
        // The draw-on pop follows the selected transition style.
        let pop = CGFloat(MGBoardTransition.pop(input.transitionStyle, p))
        let side = vp.length(item.n("size", 1)) * max(0.01, pop)
        var body = ctx
        body.translateBy(x: c.x, y: c.y); body.rotate(by: .degrees(-item.n("angle")))
        let r = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
        let shape = item.has("ball") ? Path(ellipseIn: r) : Path(roundedRect: r, cornerRadius: side * 0.14)
        body.drawLayer { l in
            if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.55), radius: 10)) }
            let shading: GraphicsContext.Shading
            if theme.v2 != nil {
                shading = .color(color.opacity(0.25))
            } else if item.has("ball") {
                let gradient = Gradient(colors: [color.opacity(0.95), color.opacity(0.55)])
                let center = CGPoint(x: -side * 0.18, y: -side * 0.2)
                shading = .radialGradient(gradient, center: center, startRadius: 1, endRadius: side * 0.7)
            } else {
                let gradient = Gradient(colors: [color.opacity(0.95), color.opacity(0.6)])
                shading = .linearGradient(gradient, startPoint: CGPoint(x: 0, y: -side / 2),
                                          endPoint: CGPoint(x: 0, y: side / 2))
            }
            l.fill(shape, with: shading)
        }
        let outline = theme.v2 != nil ? theme.color(.blue) : Color.white.opacity(0.35)
        let outlineWidth = theme.v2 != nil ? MGTheme.V2.regular * unit : 1.5
        body.stroke(shape, with: .color(outline), lineWidth: outlineWidth)
        let box = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        obstacles.append(box)
        if let text = item.label {
            let t = ctx.resolve(Text(text).font(boardFont(theme, size: 13, weight: .bold)).foregroundColor(theme.v2 != nil ? theme.ink : .white))
            let m = t.measure(in: CGSize(width: 300, height: 40))
            if m.width < side * (item.has("ball") ? 0.72 : 0.9), m.height < side * 0.7 { ctx.draw(t, at: c) } else { label(text, CGPoint(x: c.x, y: box.maxY), CGVector(dx: 0, dy: 1), 1) }
        }
    }

    private static func drawIncline(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                    _ color: Color, _ input: MGRenderInput, _ obstacles: inout [CGRect], _ label: ItemLabel) {
        guard let o = item.pts.first else { return }
        let b = item.n("base"), h = b * tan(item.n("angle") * .pi / 180)
        var tri = Path(); tri.move(to: vp.point(o)); tri.addLine(to: vp.point(o + MGPoint(b, 0))); tri.addLine(to: vp.point(o + MGPoint(b, h))); tri.closeSubpath()
        let shading: GraphicsContext.Shading
        if theme.v2 != nil {
            shading = .color(color.opacity(0.22))
        } else {
            let gradient = Gradient(colors: [color.opacity(0.32), color.opacity(0.12)])
            shading = .linearGradient(gradient, startPoint: vp.point(o + MGPoint(b, h)), endPoint: vp.point(o))
        }
        ctx.fill(tri, with: shading)
        ctx.stroke(tri, with: .color(color.opacity(0.85)), lineWidth: 2)
        if item.n("angle") > 1 {
            var arc = Path(); let c = vp.point(o)
            arc.addArc(center: c, radius: vp.length(min(1.2, b * 0.25)), startAngle: .degrees(0), endAngle: .degrees(-item.n("angle")), clockwise: true)
            ctx.stroke(arc, with: .color((theme.v2 != nil ? theme.subtleInk : theme.color(.yellow)).opacity(0.8)), lineWidth: 1.5)
        }
        label(item.label, vp.point(o + MGPoint(b * 0.55, h * 0.55)), CGVector(dx: -0.6, dy: -1), 1)
        obstacles.append(MGLayout.bounds(item, in: input.items, vp) ?? .null)
    }

    private static func drawLine(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ color: Color,
                                 _ p: Double) {
        guard item.pts.count == 2 else { return }
        let a = vp.point(item.pts[0]), b = vp.point(item.pts[1])
        var path = Path(); path.move(to: a); path.addLine(to: b)
        let path2 = path.trimmedPath(from: 0, to: p)
        if item.has("ground") {
            ctx.stroke(path2, with: .color(color.opacity(0.9)), lineWidth: 3)
            let n = hatchCount(length: hypot(b.x - a.x, b.y - a.y)) ?? 0
            if n > 0, p >= 1 {
                var hatch = Path(); let len = hypot(b.x - a.x, b.y - a.y), ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
                let nx = uy, ny = -ux  // screen normal: below a left-to-right line
                for k in 0...n { let s = CGFloat(k) * 14; let q = CGPoint(x: a.x + ux * s, y: a.y + uy * s)
                    hatch.move(to: q); hatch.addLine(to: CGPoint(x: q.x - nx * 8 - ux * 6, y: q.y - ny * 8 - uy * 6)) }
                ctx.stroke(hatch, with: .color(color.opacity(0.35)), lineWidth: 1)
            }
        } else {
            ctx.stroke(path2, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: item.has("dashed") ? [6, 5] : []))
        }
    }

    private static func drawVector(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                   _ color: Color, _ p: Double, _ unit: CGFloat, _ byID: [String: MGItem], _ focusID: String?, _ fan: [String: CGFloat], _ label: ItemLabel) {
        guard let from = item.pts.first, item.n("len") > 0 else { return }
        let angle = item.n("angle"), body = item.ref.flatMap { byID[$0] }
        let center = vp.point(from)
        var start = MGLayout.shaftStart(center: center, angle: angle, body: body, vp)
        let full = vp.length(item.n("len"))
        let len = full * CGFloat(p)
        let dx = CGFloat(cos(angle * .pi / 180)), dy = -CGFloat(sin(angle * .pi / 180))
        if let shift = fan[item.id] { start = CGPoint(x: start.x - dy * shift, y: start.y + dx * shift) }
        let tip = CGPoint(x: start.x + dx * len, y: start.y + dy * len)
        let dashed = item.has("dashed")
        let focused = theme.v2 != nil && focusID == item.id
        let width: CGFloat
        if theme.v2 != nil {
            width = (focused ? MGTheme.V2.heavy : MGTheme.V2.regular) * unit
        } else {
            width = dashed ? 2 : 3.2
        }
        // A focused vector: `heavy` in `highlightRing` (Studio amber, Paper ink) over the 3 u casing.
        let arrowColor = focused ? (theme.v2?.highlightRing ?? color) : color
        let casing: Color? = theme.v2 == nil ? nil : theme.backgroundTop
        arrow(ctx, from: start, to: tip, color: arrowColor, dashed: dashed, width: width,
              glow: theme.v2 == nil, casing: casing, casingWidth: 3 * unit, knockout: theme.transparentCasing)
        label(item.label, tip, CGVector(dx: dx, dy: dy), p > 0.6 ? (p - 0.6) / 0.4 : 0)
    }

    private static func drawAxes(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                 _ color: Color) {
        guard let o = item.pts.first else { return }
        let origin = vp.point(o), xEnd = vp.point(o + MGPoint(item.n("w"), 0)), yEnd = vp.point(o + MGPoint(0, item.n("h")))
        arrow(ctx, from: origin, to: xEnd, color: color, dashed: false, width: 1.5, glow: false)
        arrow(ctx, from: origin, to: yEnd, color: color, dashed: false, width: 1.5, glow: false)
        if item.list.count == 2 {
            small(ctx, theme, item.list[0], at: CGPoint(x: xEnd.x - 4, y: xEnd.y + 14), color: theme.subtleInk, anchor: .trailing)
            small(ctx, theme, item.list[1], at: CGPoint(x: yEnd.x + 10, y: yEnd.y + 4), color: theme.subtleInk, anchor: .leading)
        }
    }

    private static func drawSpring(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                   _ color: Color, _ input: MGRenderInput, _ obstacles: inout [CGRect], _ label: ItemLabel) {
        guard item.pts.count == 2 else { return }
        if let coils = coilCount(item) {
            coil(ctx, from: vp.point(item.pts[0]), to: vp.point(item.pts[1]), coils: coils, amplitude: vp.length(0.28), color: color, theme: theme)
        }
        obstacles.append((MGLayout.bounds(item, in: input.items, vp) ?? .null).insetBy(dx: 0, dy: -vp.length(0.3)))
        let mid = vp.point(item.pts[0].lerp(item.pts[1], 0.5))
        label(item.label, CGPoint(x: mid.x, y: mid.y - vp.length(0.3)), CGVector(dx: 0, dy: -1), 1)
    }

    private static func drawPulley(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                   _ color: Color) {
        guard let c = item.pts.first.map(vp.point) else { return }
        let r = vp.length(item.n("r"))
        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        let shading: GraphicsContext.Shading
        if theme.v2 != nil {
            shading = .color(color.opacity(0.22))
        } else {
            let gradient = Gradient(colors: [color.opacity(0.5), color.opacity(0.15)])
            shading = .radialGradient(gradient, center: c, startRadius: 0, endRadius: r)
        }
        ctx.fill(disc, with: shading)
        ctx.stroke(disc, with: .color(color), lineWidth: 2.5)
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(theme.ink))
    }

    private static func drawOrbit(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ color: Color,
                                  _ p: Double, _ label: ItemLabel) {
        guard let c = item.pts.first.map(vp.point) else { return }
        let r = vp.length(item.n("r"))
        let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.stroke(ring.trimmedPath(from: 0, to: p), with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
        label(item.label, CGPoint(x: c.x, y: c.y - r), CGVector(dx: 0.4, dy: -1), 1)
    }

    private static func drawPath(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                 _ color: Color, _ p: Double) {
        guard item.pts.count > 1 else { return }
        var path = Path(); path.addLines(item.pts.map(vp.point))
        ctx.drawLayer { l in
            if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.6), radius: 5)) }
            l.stroke(path.trimmedPath(from: 0, to: p), with: .color(color.opacity(0.9)),
                     style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: item.has("dashed") ? [6, 6] : []))
        }
    }

    private static func drawText(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                 _ color: Color, _ p: Double, _ obstacles: inout [CGRect]) {
        guard let at = item.pts.first.map(vp.point), let s = item.text else { return }
        let opacity = p
        if item.has("callout") {
            let t = ctx.resolve(Text(s).font(boardFont(theme, size: 15, weight: .semibold)).foregroundColor(theme.ink))
            let m = t.measure(in: CGSize(width: vp.size.width * 0.8, height: 200))
            let box = CGRect(x: at.x - m.width / 2 - 12, y: at.y - m.height / 2 - 7, width: m.width + 24, height: m.height + 14)
            var c = ctx; c.opacity *= opacity
            c.fill(Path(roundedRect: box, cornerRadius: 12), with: .color(theme.labelFill))
            c.stroke(Path(roundedRect: box, cornerRadius: 12), with: .color(color.opacity(0.9)), lineWidth: 1.5)
            c.fill(Path(CGRect(x: box.minX + 6, y: box.minY + 7, width: 3, height: box.height - 14)), with: .color(color))
            c.draw(t, in: CGRect(x: at.x - m.width / 2 + 2, y: at.y - m.height / 2, width: m.width + 2, height: m.height))
            obstacles.append(box)
        } else if item.has("math"), let math = try? MGMathText.parse(s) {
            obstacles.append(mathText(ctx, math, at: at, canvas: vp.size, color: color, opacity: opacity))
        } else if item.has("code") {
            // Monospaced and left-aligned at `at`, so indented lines stack into a readable listing.
            let t = ctx.resolve(Text(s).font(boardFont(theme, size: 14, weight: .medium, mono: true)).foregroundColor(theme.v2 != nil ? theme.ink : color))
            var c = ctx; c.opacity *= opacity; c.draw(t, at: at, anchor: .leading)
            let m = t.measure(in: CGSize(width: 600, height: 100))
            obstacles.append(CGRect(x: at.x, y: at.y - m.height / 2, width: m.width, height: m.height))
        } else {
            let title = item.has("title")
            let font = boardFont(theme, size: title ? 20 : 14, weight: title ? .bold : .medium)
            let ink = theme.v2 != nil ? theme.ink : color
            let t = ctx.resolve(Text(s).font(font).foregroundColor(ink))
            var c = ctx; c.opacity *= opacity; c.draw(t, at: at)
            let m = t.measure(in: CGSize(width: 600, height: 100))
            obstacles.append(CGRect(x: at.x - m.width / 2, y: at.y - m.height / 2, width: m.width, height: m.height))
        }
    }

    private static func drawHighlight(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                      _ color: Color, _ p: Double, _ unit: CGFloat, _ input: MGRenderInput, _ byID: [String: MGItem], _ label: ItemLabel) {
        guard let target = item.ref.flatMap({ byID[$0] }), let r = MGLayout.bounds(target, in: input.items, vp) else { return }
        let pulse = 0.55 + 0.45 * sin(input.time * 4)
        let padding = theme.v2 != nil ? 10 * unit : 10
        let box = r.insetBy(dx: -padding, dy: -padding)
        let shape = target.kind == .node || target.has("ball") ? Path(ellipseIn: box) : Path(roundedRect: box, cornerRadius: 12)
        if theme.v2 == nil {
            ctx.drawLayer { l in
                l.opacity = p
                l.addFilter(.shadow(color: color.opacity(0.9), radius: 12))
                if target.kind != .node { l.fill(shape, with: .color(color.opacity(0.10))) }
                l.stroke(shape, with: .color(color.opacity(pulse)), lineWidth: 2.5)
            }
        }
        label(item.label, CGPoint(x: box.midX, y: box.minY), CGVector(dx: 0, dy: -1), 1)
    }

    private static func drawTable(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                  _ color: Color, _ p: Double, _ input: MGRenderInput, _ obstacles: inout [CGRect]) {
        // A table with no data row is not drawn (`MGItem.isEmptyTable`): no header-only grid before its first fill.
        guard !item.isEmptyTable else { return }
        table(ctx, item, vp, theme, color, p, rows: input.tableRows[item.id] ?? [], cells: input.tableCells[item.id] ?? [])
        if let r = MGLayout.bounds(item, in: input.items, vp) {
            obstacles.append(r)
            if let l = item.label {
                // The caption fades in with the grid instead of appearing before any row.
                var caption = ctx; caption.opacity *= p
                caption.draw(Text(l).font(boardFont(theme, size: 13, weight: .bold)).foregroundColor(theme.ink), at: CGPoint(x: r.minX + 2, y: r.minY - 12), anchor: .leading)
            }
        }
    }

    private static func drawNode(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme,
                                 _ color: Color, _ p: Double, _ input: MGRenderInput, _ obstacles: inout [CGRect]) {
        guard let c = item.pts.first.map(vp.point) else { return }
        let r = vp.length(item.n("r", 0.5)) * CGFloat(MGBoardTransition.pop(input.transitionStyle, p))   // draw-on pop
        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.drawLayer { l in
            if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.5), radius: 8)) }
            let shading: GraphicsContext.Shading
            if let style = theme.v2 {
                shading = .color(style.objectFill)
            } else {
                let gradient = Gradient(colors: [color.opacity(0.55), color.opacity(0.22)])
                shading = .radialGradient(gradient, center: c, startRadius: 0, endRadius: r)
            }
            l.fill(disc, with: shading)
        }
        ctx.stroke(disc, with: .color(color), lineWidth: 2)
        if let s = item.text { ctx.draw(Text(s).font(boardFont(theme, size: max(10, min(18, r * 0.8)), weight: .bold, design: .rounded)).foregroundColor(theme.ink), at: c) }
        obstacles.append(CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private static func drawEdge(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ color: Color,
                                 _ p: Double, _ byID: [String: MGItem], _ label: ItemLabel) {
        guard let a = item.ref.flatMap({ byID[$0] }), let b = item.ref2.flatMap({ byID[$0] }),
              let pa = a.pts.first.map(vp.point), let pb = b.pts.first.map(vp.point) else { return }
        let d = hypot(pb.x - pa.x, pb.y - pa.y)
        guard d > 1 else { return }
        let ux = (pb.x - pa.x) / d, uy = (pb.y - pa.y) / d
        let ra = vp.length(a.n("r", 0.5)), rb = vp.length(b.n("r", 0.5)) + (item.has("dir") ? 2 : 0)
        let s = CGPoint(x: pa.x + ux * ra, y: pa.y + uy * ra)
        let e = CGPoint(x: s.x + (pb.x - ux * rb - s.x) * CGFloat(p), y: s.y + (pb.y - uy * rb - s.y) * CGFloat(p))
        if item.has("dir") { arrow(ctx, from: s, to: e, color: color, dashed: false, width: 2, glow: false) }
        else { var path = Path(); path.move(to: s); path.addLine(to: e); ctx.stroke(path, with: .color(color), lineWidth: 2) }
        label(item.label, CGPoint(x: (s.x + e.x) / 2, y: (s.y + e.y) / 2), CGVector(dx: -uy, dy: ux), 1)
    }

    private static func drawOverlayMarks(_ ctx: GraphicsContext, _ input: MGRenderInput, _ vp: MGViewport,
                                         _ theme: MGTheme, _ unit: CGFloat, _ byID: [String: MGItem],
                                         _ focus: FocusFrame, _ obstacles: inout [CGRect]) {
        // Emphasis rings, then numbered markers (object list ↔ board), drawn under labels.
        for id in input.emphasis.sorted() {
            guard let target = byID[id], let r = MGLayout.bounds(target, in: input.items, vp) else { continue }
            let box = r.insetBy(dx: -9, dy: -9)
            let outline = Path(roundedRect: box, cornerRadius: 10)
            if theme.v2 != nil {
                guard id != focus.ringID else { continue }
                ctx.stroke(outline, with: .color(theme.backgroundTop), lineWidth: 5)
                ctx.stroke(outline, with: .color(theme.ink), lineWidth: 2)
                continue
            }
            let glow = theme.color(.yellow)
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: glow.opacity(0.9), radius: 10))
                l.stroke(outline, with: .color(glow.opacity(0.9)), lineWidth: 2.5)
            }
        }
        for (id, n) in input.markers.sorted(by: { $0.value < $1.value }) {
            guard let target = byID[id], let r = MGLayout.bounds(target, in: input.items, vp) else { continue }
            let c = markerSpot(target, r, vp, body: target.ref.flatMap { byID[$0] })
            obstacles.append(CGRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24))   // labels steer around markers
            let disc = Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20))
            let ring = theme.v2 == nil && input.emphasis.contains(id) ? theme.color(.yellow) : theme.subtleInk
            ctx.fill(disc, with: .color(theme.labelFill))
            ctx.stroke(disc, with: .color(ring), lineWidth: 1.5)
            ctx.draw(Text("\(n)").font(boardFont(theme, size: 11, weight: .bold, design: .rounded)).foregroundColor(theme.ink), at: c)
        }
        // Focus rings (step focus), drawn under labels so text stays readable.
        if let style = theme.v2 {
            drawFocusRings(ctx, input, vp, theme, style, unit, byID, focus)
        } else if theme.v2 == nil, let f = input.focus, let target = byID[f], target.kind != .highlight, let r = MGLayout.bounds(target, in: input.items, vp) {
            let pulse = 0.35 + 0.35 * (0.5 + 0.5 * sin(input.time * 3.2))
            let box = r.insetBy(dx: -8, dy: -8)
            ctx.stroke(Path(roundedRect: box, cornerRadius: 10), with: .color(theme.ink.opacity(pulse)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        }
    }

    private static func drawLabels(_ ctx: GraphicsContext, _ theme: MGTheme, _ rect: CGRect,
                                   _ labels: [MGLayout.LabelRequest], _ labelStyle: [String: (String, Color, Double)],
                                   _ obstacles: [CGRect], keepInside: Bool) {
        // Collision-free placement; a label pushed away from its anchor gets a leader back to it (`MGLabelLayout`).
        var options = MGLabelLayout.Options()
        options.keepInsideBounds = keepInside
        let placed = MGLabelLayout.place(labels, obstacles: obstacles, bounds: rect.insetBy(dx: 4, dy: 4), options: options)
        for r in labels {
            guard let placement = placed[r.id], let (text, color, alpha) = labelStyle[r.id] else { continue }
            var c = ctx; c.opacity = alpha
            if let l = placement.leader {
                var line = Path(); line.move(to: l.from); line.addLine(to: l.to)
                c.stroke(line, with: .color(color.opacity(0.75)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                c.fill(Path(ellipseIn: CGRect(x: l.from.x - 2, y: l.from.y - 2, width: 4, height: 4)), with: .color(color.opacity(0.9)))
            }
            let box = placement.box
            c.fill(Path(roundedRect: box, cornerRadius: 7), with: .color(theme.labelFill))
            // A 1-point border inset by half a point: on whole-point boxes it covers whole pixels at 1x, 2x and 3x.
            c.stroke(Path(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6.5), with: .color(color.opacity(0.55)), lineWidth: 1)
            c.draw(Text(text).font(boardFont(theme, size: 13, weight: .semibold, label: true)).foregroundColor(theme.ink), at: CGPoint(x: box.midX, y: box.midY))
        }
    }

    static let boardFonts: (display: String, mono: String) = {
        func register(mono: Bool, fallback: String) -> String {
            guard let url = MGTheme.boardFontURL(mono: mono) else { return fallback }
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  let descriptor = descriptors.first else { return fallback }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return CTFontCopyPostScriptName(CTFontCreateWithFontDescriptor(descriptor, 13, nil)) as String
        }
        return (register(mono: false, fallback: "HelveticaNeue"),
                register(mono: true, fallback: "Menlo-Regular"))
    }()

    private static func boardFont(_ theme: MGTheme, size: CGFloat, weight: Font.Weight = .regular,
                                  mono: Bool = false, design: Font.Design = .default, label: Bool = false) -> Font {
        guard theme.v2 != nil else { return .system(size: size, weight: weight, design: mono ? .monospaced : design) }
        let name = mono ? boardFonts.mono : boardFonts.display
        let fontSize = label ? labelPointSize(theme) : max(1, (size * theme.textScale).rounded())
        return .custom(name, fixedSize: fontSize).weight(weight)
    }

    static func labelPointSize(_ theme: MGTheme) -> CGFloat {
        max(1, theme.labelFloor, (theme.labelSize * theme.labelScale).rounded())
    }

    /// The opacity of `item` while `focusID` is the focus: structure keeps full strength, every other mark goes to the
    /// theme's `dim`, `progress` of the way (`MGFocusMotion.dim`; 1 when settled).
    static func focusOpacity(_ item: MGItem, focusID: String?, theme: MGTheme, progress: Double = 1) -> Double {
        guard let style = theme.v2, let focusID, focusID != item.id else { return 1 }
        switch item.kind {
        case .axes, .incline, .line, .plot, .function, .field, .curve, .highlight, .text:
            return 1
        default:
            let p: Double = min(1, max(0, progress))
            return 1 - (1 - style.dim) * p
        }
    }

    /// The focus ring's path around `target`: 10 u outside its bounds, an ellipse for nodes and balls, else a rounded
    /// rectangle. Nil for a vector or a plot, which show focus by their own treatment.
    static func focusShape(_ target: MGItem, _ items: [MGItem], _ vp: MGViewport, _ unit: CGFloat) -> Path? {
        guard target.kind != .vector, target.kind != .plot, let r = MGLayout.bounds(target, in: items, vp) else { return nil }
        let box = r.insetBy(dx: -10 * unit, dy: -10 * unit)
        if target.kind == .node || target.has("ball") { return Path(ellipseIn: box) }
        return Path(roundedRect: box, cornerRadius: 10 * unit)
    }

    /// The ring path of `target`'s focus: `focusShape`, or for a plot a 10 u circle on the plotted point near three
    /// quarters of its trace (`plotFocusPoint`) once the plot has drawn on (`appear` 1). Nil for a vector, which
    /// shows focus by its own treatment.
    static func ringShape(_ target: MGItem, _ input: MGRenderInput, _ vp: MGViewport, _ unit: CGFloat) -> Path? {
        guard target.kind == .plot else { return focusShape(target, input.items, vp, unit) }
        let drawnOn: Double = input.appear[target.id] ?? 1
        guard drawnOn >= 1, let point = plotFocusPoint(target, vp) else { return nil }
        let radius: CGFloat = 10 * unit
        let box = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        return Path(ellipseIn: box)
    }

    /// The plot's frame in view coordinates.
    static func plotFrame(_ item: MGItem, _ vp: MGViewport) -> CGRect? {
        guard let o = item.pts.first else { return nil }
        let w: Double = item.n("w")
        let h: Double = item.n("h")
        let origin: CGPoint = vp.point(o + MGPoint(0, h))
        let size = CGSize(width: vp.length(w), height: vp.length(h))
        return CGRect(origin: origin, size: size)
    }

    /// The plotted points of `item` in `frame` (`MGGraph.plotTrace`), nil unless every one is finite.
    static func plotPoints(_ item: MGItem, _ frame: CGRect) -> [CGPoint]? {
        guard let trace = MGGraph.plotTrace(item) else { return nil }
        let mapped: [CGPoint] = trace.map { q in
            let x: CGFloat = frame.minX + frame.width * CGFloat(q.x)
            let y: CGFloat = frame.maxY - frame.height * CGFloat(q.y)
            return CGPoint(x: x, y: y)
        }
        return mapped.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) ? mapped : nil
    }

    /// Where a focused plot's ring sits: the plotted point near three quarters of the trace.
    static func plotFocusPoint(_ item: MGItem, _ vp: MGViewport) -> CGPoint? {
        guard let frame = plotFrame(item, vp), let mapped = plotPoints(item, frame), !mapped.isEmpty else { return nil }
        let index: Int = Int((Double(mapped.count - 1) * 0.75).rounded())
        return mapped[index]
    }

    /// The focus a frame draws for `items` with the step's `focus`: the target of the last highlight that points at an
    /// item on the board and is visible in `opacity`, else `focus`. With `allowsHighlight` false only `focus` counts.
    /// The live board resolves the step it leaves and the step it shows with this, so the ring and wash that fade out
    /// are the ones that were drawn.
    static func resolvedFocus(_ items: [MGItem], focus: String?, opacity: [String: Double] = [:],
                              allowsHighlight: Bool = true) -> String? {
        guard allowsHighlight else { return focus }
        var ids: Set<String> = []
        for item in items { ids.insert(item.id) }
        let highlight: MGItem? = items.last { item in
            guard item.kind == .highlight, let ref = item.ref, ids.contains(ref) else { return false }
            let shown: Double = opacity[item.id] ?? 1
            return shown > 0.001
        }
        return highlight?.ref ?? focus
    }

    /// Where the v2 focus of one frame stands: the focus (`id`), the id that dims the other marks (`dimsFor`, nil when
    /// the focus is not on the board), the motion, the focus whose ring and wash show (`ringID`, from the ring's start)
    /// and the old focus fading out (`leavingID`).
    struct FocusFrame {
        var id: String?
        var dimsFor: String?
        var motion: MGFocusMotion
        var ringID: String?
        var leavingID: String?
    }

    static func focusFrame(_ input: MGRenderInput, _ ordered: [MGItem], _ byID: [String: MGItem],
                           _ theme: MGTheme) -> FocusFrame {
        let id: String?
        if input.focusResolved {
            id = input.focus
        } else {
            id = resolvedFocus(ordered, focus: input.focus, opacity: input.opacity, allowsHighlight: input.allowsFocus)
        }
        let onBoard: Bool = id.flatMap { byID[$0] } != nil
        let motion: MGFocusMotion = theme.v2 == nil ? .settled : input.focusMotion
        let ringID: String? = motion.ring > 0 ? id : nil
        var leavingID: String? = nil
        if theme.v2 != nil, motion.leaving > 0, let old = input.leavingFocus, old != id, byID[old] != nil {
            leavingID = old
        }
        return FocusFrame(id: id, dimsFor: onBoard ? id : nil, motion: motion, ringID: ringID, leavingID: leavingID)
    }

    /// The focus wash under `item`, inside its ring: the new focus's at `motion.wash`, the old focus's at
    /// `motion.leaving`. Plots and vectors have none.
    static func drawFocusWash(_ ctx: GraphicsContext, _ item: MGItem, _ focus: FocusFrame, _ items: [MGItem],
                              _ vp: MGViewport, _ theme: MGTheme, _ unit: CGFloat) {
        guard let style = theme.v2 else { return }
        let amount: Double
        if item.id == focus.ringID {
            amount = focus.motion.wash
        } else if item.id == focus.leavingID {
            amount = focus.motion.leaving
        } else {
            return
        }
        guard amount > 0, let shape = focusShape(item, items, vp, unit) else { return }
        var wash = ctx
        wash.opacity *= amount
        wash.fill(shape, with: .color(style.highlightWash))
    }

    /// The old focus ring fading out (`motion.leaving`) and the new one drawing on or fading in (`motion.ring`).
    private static func drawFocusRings(_ ctx: GraphicsContext, _ input: MGRenderInput, _ vp: MGViewport,
                                       _ theme: MGTheme, _ style: MGTheme.V2, _ unit: CGFloat,
                                       _ byID: [String: MGItem], _ focus: FocusFrame) {
        let motion: MGFocusMotion = focus.motion
        if let old = focus.leavingID, let target = byID[old], let shape = ringShape(target, input, vp, unit) {
            drawFocusRing(ctx, shape, theme, style, unit: unit, progress: motion.leaving)
        }
        if let id = focus.ringID, let target = byID[id], let shape = ringShape(target, input, vp, unit) {
            drawFocusRing(ctx, shape, theme, style, unit: unit, progress: motion.ring, drawsOn: motion.ringDrawsOn)
        }
    }

    static func scopeText(_ scene: MGScene) -> String? {
        if scene.template == "bst" { return "Simplified · binary search tree" }
        if scene.items.contains(where: { $0.kind == .plot }) { return "Sampled · supplied points" }
        return nil
    }

    // MARK: pieces

    /// Where an object's number sits, always touching its object: arrows beside their midpoint, a slope just above the
    /// middle of its surface, everything else at its top-left corner.
    static func markerSpot(_ item: MGItem, _ r: CGRect, _ vp: MGViewport, body: MGItem? = nil) -> CGPoint {
        if item.kind == .incline, let o = item.pts.first {
            let th = item.n("angle"), b = item.n("base"), len = b / max(cos(th * .pi / 180), 1e-6)
            return vp.point(o + MGPoint.polar(th, len * 0.38) + MGPoint.polar(th + 90, 0.45))
        }
        if item.kind == .vector, let from = item.pts.first {
            // Along the drawn shaft (which starts at the body's edge), 60% of the way, offset to the arrow's left.
            let a = item.n("angle") * .pi / 180, dx = CGFloat(cos(a)), dy = -CGFloat(sin(a))
            let start = MGLayout.shaftStart(center: vp.point(from), angle: item.n("angle"), body: body, vp)
            let along = vp.length(item.n("len")) * 0.6
            return CGPoint(x: start.x + dx * along + dy * 15, y: start.y + dy * along - dx * 15)
        }
        return CGPoint(x: r.minX + 2, y: r.minY + 2)
    }

    /// Draw-on easing (cubic ease-out, bounded).
    static func ease(_ p: Double) -> Double { MGEasing.Curve.easeOut.at(p) }

    static func grid(_ ctx: GraphicsContext, _ vp: MGViewport, _ scene: MGScene, _ theme: MGTheme) {
        var dots = Path()
        let stepWorld = max(1, (scene.width / 24).rounded())
        var x = 0.0
        while x <= scene.width {
            var y = 0.0
            // Dot centres on whole points, so every 2-point dot covers whole pixels at 1x, 2x and 3x.
            while y <= scene.height {
                let p = vp.point(MGPoint(x, y))
                dots.addEllipse(in: CGRect(x: p.x.rounded() - 1, y: p.y.rounded() - 1, width: 2, height: 2)); y += stepWorld
            }
            x += stepWorld
        }
        ctx.fill(dots, with: .color(theme.grid))
    }

    /// An arrow with `MGArrowGeometry`: the head scales with the line and never outgrows a short arrow (draw-on starts
    /// at length 0), the shaft ends under the head, and a dashed shaft ends on a whole dash.
    static func arrow(_ ctx: GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color, dashed: Bool,
                      width: CGFloat, glow: Bool = true, casing: Color? = nil, casingWidth: CGFloat = 0, knockout: Bool = false) {
        guard let g = MGArrowGeometry.make(from: a, to: b, width: width) else { return }
        var shaft = Path(); shaft.move(to: g.tail); shaft.addLine(to: g.shaftEnd)
        var tip = Path()
        tip.move(to: g.tip); tip.addLine(to: g.left); tip.addLine(to: g.right)
        tip.closeSubpath()
        let phase = dashed ? MGArrowGeometry.dashPhase(length: g.shaftLength, dash: 7, gap: 5) : 0
        if knockout, casing != nil {
            var clear = ctx
            clear.blendMode = .destinationOut
            if g.drawsShaft {
                let outline = StrokeStyle(lineWidth: width + 2 * casingWidth, lineCap: .round,
                                          dash: dashed ? [7, 5] : [], dashPhase: phase)
                clear.stroke(shaft, with: .color(.white), style: outline)
            }
            clear.stroke(tip, with: .color(.white), style: StrokeStyle(lineWidth: 2 * casingWidth, lineJoin: .round))
        }
        ctx.drawLayer { l in
            if glow { l.addFilter(.shadow(color: color.opacity(0.75), radius: 6)) }
            if let casing, !knockout {
                if g.drawsShaft {
                    let outline = StrokeStyle(lineWidth: width + 2 * casingWidth, lineCap: .round,
                                              dash: dashed ? [7, 5] : [], dashPhase: phase)
                    l.stroke(shaft, with: .color(casing), style: outline)
                }
                l.stroke(tip, with: .color(casing), style: StrokeStyle(lineWidth: 2 * casingWidth, lineJoin: .round))
            }
            if g.drawsShaft {
                l.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [7, 5] : [], dashPhase: phase))
            }
            l.fill(tip, with: .color(color))
        }
    }

    static func small(_ ctx: GraphicsContext, _ theme: MGTheme, _ s: String, at p: CGPoint, color: Color, anchor: UnitPoint = .center) {
        guard !s.isEmpty else { return }
        ctx.draw(Text(s).font(boardFont(theme, size: 12, weight: .medium)).foregroundColor(color), at: p, anchor: anchor)
    }

    private static func axisTick(_ ctx: GraphicsContext, _ theme: MGTheme, _ value: String, at point: CGPoint,
                                 anchor: UnitPoint) {
        if theme.v2 == nil {
            small(ctx, theme, value, at: point, color: theme.subtleInk, anchor: anchor)
            return
        }
        let size = max(1, theme.labelFloor, (14 * theme.labelScale).rounded())
        let font = Font.custom(boardFonts.mono, fixedSize: size)
        ctx.draw(Text(verbatim: value).font(font).foregroundColor(theme.subtleInk), at: point, anchor: anchor)
    }

    // Items built through the public API skip the parser. These conversions return nil instead of trapping and use
    // only the parser's own rules, so parsed items draw exactly as before.

    /// Fan-out group angle in whole degrees, 0...360; nil for a non-finite angle.
    static func fanAngle(_ angle: Double) -> Int? {
        Int(exactly: ((angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)).rounded())
    }
    /// Ground hatch marks for a line of `length` points: one per 14 points; nil when the count is not a valid `Int`.
    static func hatchCount(length: CGFloat) -> Int? {
        Int(exactly: (Double(length) / 14).rounded(.down))
    }
    /// Spring coils, default 8. A blended value between two accepted counts is truncated as before; a value outside
    /// the parser's `MGLimits.springCoils` range draws no coil.
    static func coilCount(_ item: MGItem) -> Int? {
        let coils = item.n("coils", 8)
        guard MGLimits.springCoils.contains(coils) else { return nil }
        return Int(exactly: coils.rounded(.towardZero))
    }
    /// Cell slot of an array pointer, rounded as before; nil when it is not a valid `Int`. A blended pointer may sit
    /// past the target list, so the slot is not range-checked here.
    static func pointerSlot(_ index: Double) -> Int? { Int(exactly: index.rounded()) }

    static func coil(_ ctx: GraphicsContext, from a: CGPoint, to b: CGPoint, coils: Int, amplitude: CGFloat, color: Color, theme: MGTheme) {
        let d = hypot(b.x - a.x, b.y - a.y); guard d > 1 else { return }
        let ux = (b.x - a.x) / d, uy = (b.y - a.y) / d, nx = -uy, ny = ux
        let lead = d * 0.08, body = d - 2 * lead, n = max(3, coils) * 2
        var path = Path(); path.move(to: a)
        path.addLine(to: CGPoint(x: a.x + ux * lead, y: a.y + uy * lead))
        for k in 1...n {
            let s = lead + body * CGFloat(k) / CGFloat(n + 1)
            let side: CGFloat = k % 2 == 0 ? -1 : 1
            path.addLine(to: CGPoint(x: a.x + ux * s + nx * amplitude * side, y: a.y + uy * s + ny * amplitude * side))
        }
        path.addLine(to: CGPoint(x: b.x - ux * lead, y: b.y - uy * lead)); path.addLine(to: b)
        ctx.drawLayer { l in
            if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.5), radius: 4)) }
            l.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }

    /// The focus ring: `heavy` in `highlightRing` (ink in Paper) over a 3 u `stage` casing. `progress` is the drawn
    /// length when `drawsOn` (tail to tip, round caps), else the ring's opacity.
    private static func drawFocusRing(_ ctx: GraphicsContext, _ path: Path, _ theme: MGTheme,
                                      _ style: MGTheme.V2, unit: CGFloat, progress: Double = 1, drawsOn: Bool = false) {
        guard progress > 0 else { return }
        var ring = ctx
        var shape = path
        if drawsOn, progress < 1 {
            shape = path.trimmedPath(from: 0, to: CGFloat(progress))
        } else if progress < 1 {
            ring.opacity *= progress
        }
        let casing = StrokeStyle(lineWidth: (MGTheme.V2.heavy + 6) * unit, lineCap: .round, lineJoin: .round)
        if theme.transparentCasing {
            var clear = ring
            clear.blendMode = .destinationOut
            clear.stroke(shape, with: .color(.white), style: casing)
        } else {
            ring.stroke(shape, with: .color(theme.backgroundTop), style: casing)
        }
        let heavy = StrokeStyle(lineWidth: MGTheme.V2.heavy * unit, lineCap: .round, lineJoin: .round)
        ring.stroke(shape, with: .color(style.highlightRing), style: heavy)
    }

    static func plot(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ color: Color,
                     _ p: Double, unit: CGFloat) {
        guard let o = item.pts.first else { return }
        let w = item.n("w"), h = item.n("h")
        let lineWidth: CGFloat = theme.v2 != nil ? 2.8 * unit : 2.8
        let frame = CGRect(origin: vp.point(o + MGPoint(0, h)), size: CGSize(width: vp.length(w), height: vp.length(h)))
        if theme.v2 == nil {
            ctx.fill(Path(roundedRect: frame, cornerRadius: 6), with: .color(theme.labelFill.opacity(0.5)))
        }
        var g = Path()
        for k in 1..<4 {
            // 1-point grid lines on the half-point grid: whole pixels at 1x, 2x and 3x.
            let fx = (frame.minX + frame.width * CGFloat(k) / 4).rounded(.down) + 0.5
            let fy = (frame.minY + frame.height * CGFloat(k) / 4).rounded(.down) + 0.5
            g.move(to: CGPoint(x: fx, y: frame.minY)); g.addLine(to: CGPoint(x: fx, y: frame.maxY))
            g.move(to: CGPoint(x: frame.minX, y: fy)); g.addLine(to: CGPoint(x: frame.maxX, y: fy))
        }
        ctx.stroke(g, with: .color(theme.grid.opacity(1.5)), lineWidth: 1)
        if theme.v2 == nil {
            ctx.stroke(Path(roundedRect: frame, cornerRadius: 6), with: .color(theme.subtleInk.opacity(0.5)), lineWidth: 1)
        }
        let x0 = item.n("x0"), x1 = item.n("x1"), y0 = item.n("y0"), y1 = item.n("y1")
        // The line only when every point has a finite place (MGGraph.plotTrace, shared with the audio graph); the
        // screen check only guards against overflow.
        if let trace = MGGraph.plotTrace(item) {
            let mapped = trace.map { q in CGPoint(x: frame.minX + frame.width * CGFloat(q.x), y: frame.maxY - frame.height * CGFloat(q.y)) }
            if mapped.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
                var line = Path(); line.addLines(mapped)
                var clip = ctx; clip.clip(to: Path(frame.insetBy(dx: -2, dy: -2)))
                clip.drawLayer { l in
                    if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.7), radius: 5)) }
                    l.stroke(line.trimmedPath(from: 0, to: p), with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            }
        }
        let f = { (v: Double) in MGPhysics.format(v, unit: "") }
        let tickBaseline = frame.maxY + (theme.v2 == nil ? 9 : 16 * unit)
        axisTick(ctx, theme, f(x0), at: CGPoint(x: frame.minX, y: tickBaseline), anchor: .leading)
        axisTick(ctx, theme, f(x1), at: CGPoint(x: frame.maxX, y: tickBaseline), anchor: .trailing)
        axisTick(ctx, theme, f(y1), at: CGPoint(x: frame.minX - 4, y: frame.minY + 6), anchor: .trailing)
        let originGap: CGFloat = theme.v2 != nil ? 8 * unit : 0 // space.xs
        if theme.v2 == nil || x0 != 0 || y0 != 0 {
            axisTick(ctx, theme, f(y0), at: CGPoint(x: frame.minX - 4 - originGap, y: frame.maxY - 6), anchor: .trailing)
        }
        if item.list.count == 2 {
            small(ctx, theme, item.list[0], at: CGPoint(x: frame.midX, y: frame.maxY + (theme.v2 == nil ? 22 : 44 * unit)), color: theme.subtleInk)
            small(ctx, theme, item.list[1], at: CGPoint(x: frame.minX + 6, y: frame.minY - 10), color: theme.subtleInk, anchor: .leading)
        }
    }

    /// The frame of a `func` or `field` item in the `plot` look: a translucent panel, a 4 × 4 grid, the axes through 0
    /// when 0 lies inside a range, the range ends as tick labels and the axis labels. Nil (nothing drawn) when the
    /// item's geometry is not finite, which only an item built in code, not parsed, can be.
    static func graphFrame(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme) -> CGRect? {
        guard let checked = MGGraph.frame(item) else { return nil }
        let o = checked.origin, w = checked.w, h = checked.h
        let x0 = checked.x0, x1 = checked.x1, y0 = checked.y0, y1 = checked.y1
        let frame = CGRect(origin: vp.point(o + MGPoint(0, h)), size: CGSize(width: vp.length(w), height: vp.length(h)))
        ctx.fill(Path(roundedRect: frame, cornerRadius: 6), with: .color(theme.labelFill.opacity(0.5)))
        var g = Path()
        for k in 1..<4 {
            let fx = frame.minX + frame.width * CGFloat(k) / 4, fy = frame.minY + frame.height * CGFloat(k) / 4
            g.move(to: CGPoint(x: fx, y: frame.minY)); g.addLine(to: CGPoint(x: fx, y: frame.maxY))
            g.move(to: CGPoint(x: frame.minX, y: fy)); g.addLine(to: CGPoint(x: frame.maxX, y: fy))
        }
        ctx.stroke(g, with: .color(theme.grid.opacity(1.5)), lineWidth: 1)
        var axes = Path()
        if x0 < 0, x1 > 0 {
            let ax = frame.minX + frame.width * CGFloat(-x0 / (x1 - x0))
            axes.move(to: CGPoint(x: ax, y: frame.minY)); axes.addLine(to: CGPoint(x: ax, y: frame.maxY))
        }
        if y0 < 0, y1 > 0 {
            let ay = frame.maxY - frame.height * CGFloat(-y0 / (y1 - y0))
            axes.move(to: CGPoint(x: frame.minX, y: ay)); axes.addLine(to: CGPoint(x: frame.maxX, y: ay))
        }
        ctx.stroke(axes, with: .color(theme.subtleInk.opacity(0.45)), lineWidth: 1)
        ctx.stroke(Path(roundedRect: frame, cornerRadius: 6), with: .color(theme.subtleInk.opacity(0.5)), lineWidth: 1)
        let f = { (v: Double) in MGPhysics.format(v, unit: "") }
        let unit = theme.textScale / 2
        let baseline = frame.maxY + (theme.v2 == nil ? 9 : 16 * unit)
        axisTick(ctx, theme, f(x0), at: CGPoint(x: frame.minX, y: baseline), anchor: .leading)
        axisTick(ctx, theme, f(x1), at: CGPoint(x: frame.maxX, y: baseline), anchor: .trailing)
        axisTick(ctx, theme, f(y1), at: CGPoint(x: frame.minX - 4, y: frame.minY + 6), anchor: .trailing)
        if theme.v2 == nil || x0 != 0 || y0 != 0 {
            axisTick(ctx, theme, f(y0), at: CGPoint(x: frame.minX - 4, y: frame.maxY - 6), anchor: .trailing)
        }
        if item.list.count >= 2 {
            let axisLabelY = frame.maxY + (theme.v2 == nil ? 22 : 44 * unit)
            small(ctx, theme, item.list[0], at: CGPoint(x: frame.midX, y: axisLabelY), color: theme.subtleInk)
            small(ctx, theme, item.list[1], at: CGPoint(x: frame.minX + 6, y: frame.minY - 10), color: theme.subtleInk, anchor: .leading)
        }
        return frame
    }

    /// Draws a `func` item: its frame, the shaded band, the curve piece by piece (clipped to the frame, never joined
    /// across a gap or a pole) and the marked point with its engine-computed coordinates. Draw-on reveals the graph
    /// from left to right; the marked point appears once the graph is complete.
    static func functionGraph(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ color: Color, _ p: Double) {
        guard let frame = graphFrame(ctx, item, vp, theme) else { return }
        let x0 = item.n("x0"), x1 = item.n("x1"), y0 = item.n("y0"), y1 = item.n("y1")
        func toScreen(_ q: MGPoint) -> CGPoint {
            CGPoint(x: frame.minX + frame.width * CGFloat((q.x - x0) / (x1 - x0)),
                    y: frame.maxY - frame.height * CGFloat((q.y - y0) / (y1 - y0)))
        }
        let samples = Array(item.pts.dropFirst())
        let reveal = CGFloat(min(1, max(0, p)))
        var clip = ctx
        clip.clip(to: Path(CGRect(x: frame.minX - 2, y: frame.minY - 2, width: (frame.width + 4) * reveal, height: frame.height + 4)))
        if let s0 = item.num["s0"], let s1 = item.num["s1"] {
            var band = Path()
            for polygon in MGGraph.shadeBands(samples, starts: item.marked, s0, s1, y0: y0, y1: y1) where polygon.count >= 3 {
                band.addLines(polygon.map(toScreen))
                band.closeSubpath()
            }
            clip.fill(band, with: .color(color.opacity(0.26)))
        }
        // Values more than 5 % of the span outside the range are flattened just outside the frame, so no coordinate is
        // huge and the visible part of every segment is exactly the original segment.
        let margin = 0.05 * (y1 - y0)
        var line = Path()
        for r in MGGraph.pieces(samples.count, starts: item.marked) where r.count >= 2 {
            line.addLines(MGGraph.clamped(Array(samples[r]), lo: y0 - margin, hi: y1 + margin).map(toScreen))
        }
        clip.drawLayer { l in
            if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.7), radius: 5)) }
            l.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
        }
        // The dot sits on the drawn curve (also during a blend); the text is the engine's value of the function there.
        // Both must be valid (MGGraph.mark, shared with the audio graph): no dot when the current value is missing or
        // outside the y range, or the drawn curve has no value there.
        guard reveal >= 1, let mark = MGGraph.mark(item) else { return }
        let mx = mark.x, my = mark.value
        let c = toScreen(MGPoint(mx, mark.drawn))
        let dot = Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        ctx.fill(dot, with: .color(theme.ink))
        ctx.stroke(dot, with: .color(color), lineWidth: 2)
        let f = { (v: Double) in MGPhysics.format(v, unit: "") }
        let text = ctx.resolve(Text(verbatim: "(\(f(mx)), \(f(my)))").font(boardFont(theme, size: 12, weight: .semibold)).foregroundColor(theme.ink))
        let size = text.measure(in: CGSize(width: 300, height: 40))
        var box = CGRect(x: c.x + 9, y: c.y - 15 - size.height, width: size.width + 12, height: size.height + 6)
        if box.maxX > frame.maxX - 2 { box.origin.x = c.x - 9 - box.width }
        if box.minY < frame.minY + 2 { box.origin.y = c.y + 9 }
        ctx.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(theme.labelFill))
        ctx.stroke(Path(roundedRect: box, cornerRadius: 6), with: .color(color.opacity(0.55)), lineWidth: 1)
        ctx.draw(text, at: CGPoint(x: box.midX, y: box.midY))
    }

    /// Draws a `curve` item: its frame (the aspect-correct window, so a circle is round), the curve piece by piece in
    /// `theta` order (each piece cut to the window grown by 5 %, never joined across a gap or a pole; a one-point piece
    /// draws nothing, and `curve.empty` refuses a curve with no segment of nonzero length inside the window) and the marked
    /// point with its engine-computed coordinates. Draw-on traces the curve from its first point; the marked point
    /// appears once the curve is complete.
    static func planarCurve(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ color: Color, _ p: Double) {
        guard let frame = graphFrame(ctx, item, vp, theme) else { return }
        let x0 = item.n("x0"), x1 = item.n("x1"), y0 = item.n("y0"), y1 = item.n("y1")
        func toScreen(_ q: MGPoint) -> CGPoint {
            CGPoint(x: frame.minX + frame.width * CGFloat((q.x - x0) / (x1 - x0)),
                    y: frame.maxY - frame.height * CGFloat((q.y - y0) / (y1 - y0)))
        }
        let samples = Array(item.pts.dropFirst())
        let margin = 0.05 * max(x1 - x0, y1 - y0)
        let grown = MGGraph.Window(x0: x0 - margin, x1: x1 + margin, y0: y0 - margin, y1: y1 + margin)
        var line = Path()
        for r in MGGraph.pieces(samples.count, starts: item.marked) where r.count >= 2 {
            for run in MGGraph.clipped(Array(samples[r]), to: grown) { line.addLines(run.map(toScreen)) }
        }
        let reveal = CGFloat(min(1, max(0, p)))
        var clip = ctx
        clip.clip(to: Path(frame.insetBy(dx: -2, dy: -2)))
        clip.drawLayer { l in
            if theme.v2 == nil { l.addFilter(.shadow(color: color.opacity(0.7), radius: 5)) }
            l.stroke(reveal < 1 ? line.trimmedPath(from: 0, to: reveal) : line, with: .color(color),
                     style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
        }
        // The dot and its text are the engine's point of the curve at `mark` (at this instant for a moving curve).
        guard reveal >= 1, let mx = item.num["mx"], let my = item.num["my"], mx.isFinite, my.isFinite,
              MGGraph.Window(item).contains(MGPoint(mx, my)) else { return }
        let c = toScreen(MGPoint(mx, my))
        let dot = Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        ctx.fill(dot, with: .color(theme.ink))
        ctx.stroke(dot, with: .color(color), lineWidth: 2)
        let f = { (v: Double) in MGPhysics.format(v, unit: "") }
        let text = ctx.resolve(Text(verbatim: "(\(f(mx)), \(f(my)))").font(boardFont(theme, size: 12, weight: .semibold)).foregroundColor(theme.ink))
        let size = text.measure(in: CGSize(width: 300, height: 40))
        var box = CGRect(x: c.x + 9, y: c.y - 15 - size.height, width: size.width + 12, height: size.height + 6)
        if box.maxX > frame.maxX - 2 { box.origin.x = c.x - 9 - box.width }
        if box.minY < frame.minY + 2 { box.origin.y = c.y + 9 }
        ctx.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(theme.labelFill))
        ctx.stroke(Path(roundedRect: box, cornerRadius: 6), with: .color(color.opacity(0.55)), lineWidth: 1)
        ctx.draw(text, at: CGPoint(x: box.midX, y: box.midY))
    }

    /// Draws a `field` item: its frame and one arrow per cell, centred on the cell. `arrows` (default): length in
    /// proportion to the vector in the plot's own coordinates, the longest 0.85 of a cell, and the largest magnitude
    /// noted under the frame; `unit`: equal arrows whose opacity steps with the magnitude (four levels); `slope`: equal
    /// segments without heads. A zero vector is a dot; a cell without a value stays empty. Draw-on grows the arrows.
    static func vectorField(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ color: Color, _ p: Double) {
        guard let frame = graphFrame(ctx, item, vp, theme) else { return }
        let rawCols = item.n("cols"), rawRows = item.n("rows")
        guard (1...Double(MGLimits.fieldCols)).contains(rawCols), (1...Double(MGLimits.fieldRows)).contains(rawRows),
              rawCols.rounded() == rawCols, rawRows.rounded() == rawRows else { return }
        let cols = Int(rawCols), rows = Int(rawRows)
        let vectors = Array(item.pts.dropFirst())
        guard vectors.count == cols * rows else { return }
        let x0 = item.n("x0"), x1 = item.n("x1"), y0 = item.n("y0"), y1 = item.n("y1")
        let sx = frame.width / CGFloat(x1 - x0), sy = frame.height / CGFloat(y1 - y0)
        let cellW = frame.width / CGFloat(cols), cellH = frame.height / CGFloat(rows), cell = min(cellW, cellH)
        let missing = Set(item.marked)
        let screen: [CGVector?] = vectors.enumerated().map { k, v in
            missing.contains(k) || !v.x.isFinite || !v.y.isFinite ? nil : CGVector(dx: CGFloat(v.x) * sx, dy: -CGFloat(v.y) * sy)
        }
        let longest = screen.compactMap { $0.map { hypot($0.dx, $0.dy) } }.max() ?? 0
        let largest = vectors.enumerated().filter { !missing.contains($0.offset) }.map { $0.element.length }.max() ?? 0
        guard longest.isFinite, longest > 0, largest.isFinite, largest > 0 else { return }
        let style = item.has("slope") ? 2 : item.has("unit") ? 1 : 0
        let grow = CGFloat(min(1, max(0, p)))
        var shafts = [Path](repeating: Path(), count: 4), heads = [Path](repeating: Path(), count: 4)
        var dots = Path()
        for j in 0..<rows {
            for i in 0..<cols {
                let k = j * cols + i
                guard let v = screen[k] else { continue }
                let c = CGPoint(x: frame.minX + cellW * (CGFloat(i) + 0.5), y: frame.maxY - cellH * (CGFloat(j) + 0.5))
                let m = hypot(v.dx, v.dy)
                guard m > longest * 1e-6 else {
                    dots.addEllipse(in: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3))
                    continue
                }
                let len = (style == 0 ? 0.85 * cell * m / longest : 0.7 * cell) * grow
                guard len > 0.5 else { continue }
                // Opacity level 0…3: the magnitude in quarters of the largest (unit style); the other styles use level 3.
                let level = style == 1 ? Swift.max(0, Swift.min(3, Int((vectors[k].length / largest * 4).rounded(.up)) - 1)) : 3
                let ux = v.dx / m, uy = v.dy / m
                let a = CGPoint(x: c.x - ux * len / 2, y: c.y - uy * len / 2), b = CGPoint(x: c.x + ux * len / 2, y: c.y + uy * len / 2)
                if style == 2 {
                    shafts[level].move(to: a); shafts[level].addLine(to: b)
                    continue
                }
                let head = min(7, max(3, len * 0.32))
                let base = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
                shafts[level].move(to: a); shafts[level].addLine(to: base)
                heads[level].move(to: b)
                heads[level].addLine(to: CGPoint(x: base.x - uy * head * 0.55, y: base.y + ux * head * 0.55))
                heads[level].addLine(to: CGPoint(x: base.x + uy * head * 0.55, y: base.y - ux * head * 0.55))
                heads[level].closeSubpath()
            }
        }
        var clip = ctx
        clip.clip(to: Path(frame.insetBy(dx: -1, dy: -1)))
        for level in 0..<4 {
            let alpha = 0.25 * Double(level + 1)
            clip.stroke(shafts[level], with: .color(color.opacity(alpha)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            clip.fill(heads[level], with: .color(color.opacity(alpha)))
        }
        clip.fill(dots, with: .color(color.opacity(0.8)))
        if style == 0, frame.width >= 160 {
            small(ctx, theme, "|v| up to " + MGPhysics.format(largest, unit: ""), at: CGPoint(x: frame.midX, y: frame.maxY + 9), color: theme.subtleInk)
        }
    }

    static func bars(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ p: Double) {
        guard let o = MGGraph.barsOrigin(item) else { return }
        let w = vp.length(item.n("w")), h = vp.length(item.n("h"))
        let origin = vp.point(o)  // bottom-left
        let frame = CGRect(x: origin.x, y: origin.y - h, width: w, height: h)
        ctx.fill(Path(roundedRect: frame.insetBy(dx: -8, dy: -8), cornerRadius: 12), with: .color(theme.labelFill.opacity(0.6)))
        let top = max(item.bars.map { abs($0.value) }.max() ?? 1, 1e-9)
        let labelBand: CGFloat = 18, valueBand: CGFloat = 18
        let usable = h - labelBand - valueBand - (item.label == nil ? 0 : 18)
        let baseline = frame.maxY - labelBand
        let slot = w / CGFloat(item.bars.count), bw = slot * 0.56
        var axis = Path(); axis.move(to: CGPoint(x: frame.minX, y: baseline)); axis.addLine(to: CGPoint(x: frame.maxX, y: baseline))
        ctx.stroke(axis, with: .color(theme.subtleInk.opacity(0.6)), lineWidth: 1)
        for (k, b) in item.bars.enumerated() {
            let c = theme.color(b.color)
            let x = frame.minX + slot * CGFloat(k) + (slot - bw) / 2
            let bh = max(0, usable * CGFloat(abs(b.value) / top) * CGFloat(p))
            let r = CGRect(x: x, y: baseline - bh, width: bw, height: bh)
            ctx.drawLayer { l in
                if theme.v2 == nil { l.addFilter(.shadow(color: c.opacity(0.55), radius: 6)) }
                let shading: GraphicsContext.Shading
                if theme.v2 != nil {
                    shading = .color(c)
                } else {
                    let gradient = Gradient(colors: [c, c.opacity(0.55)])
                    shading = .linearGradient(gradient, startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY))
                }
                l.fill(Path(roundedRect: r, cornerRadius: min(6, bw / 3)), with: shading)
            }
            small(ctx, theme, b.label, at: CGPoint(x: x + bw / 2, y: baseline + 10), color: theme.subtleInk)
            small(ctx, theme, MGPhysics.format(b.value, unit: item.text ?? ""), at: CGPoint(x: x + bw / 2, y: baseline - bh - 9), color: theme.ink)
        }
        if let l = item.label {
            ctx.draw(Text(l).font(boardFont(theme, size: 13, weight: .bold)).foregroundColor(theme.ink), at: CGPoint(x: frame.minX + 2, y: frame.minY + 6), anchor: .leading)
        }
    }

    /// Draws a table item: equal-size cells laid out from the top-left corner, each row fading in after the one above.
    /// Row 0 gets a stronger fill when `header` is set, and marked cell indices use the `.good` colour.
    static func table(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ color: Color, _ p: Double,
                      rows emphasisRows: Set<Int> = [], cells emphasisCells: Set<Int> = []) {
        guard let c = item.pts.first else { return }
        // Items built directly through the public API skip the parser, so never convert an unchecked count.
        let rawRows = item.n("rows", 1), rawCols = item.n("cols", 1)
        guard (1...Double(MGLimits.tableRows)).contains(rawRows), (1...Double(MGLimits.tableCols)).contains(rawCols) else { return }
        let rows = Int(rawRows), cols = Int(rawCols)
        let cw = item.n("cw", 1.6), rh = item.n("rh", 0.7)
        let topLeft = vp.point(c + MGPoint(-cw * Double(cols) / 2, rh * Double(rows) / 2))
        let w = vp.length(cw), h = vp.length(rh), marked = Set(item.marked)
        // Cell edges on whole points; the 1-point cell lines sit half a point off them, so they cover whole pixels at
        // 1x, 2x and 3x and two neighbouring cells share one line.
        func xEdge(_ k: Int) -> CGFloat { (topLeft.x + w * CGFloat(k)).rounded() }
        func yEdge(_ r: Int) -> CGFloat { (topLeft.y + h * CGFloat(r)).rounded() }
        for r in 0..<rows {
            let appear = min(1, max(0, p * Double(rows) - Double(r) * 0.6)); guard appear > 0 else { continue }
            var l = ctx; l.opacity *= appear
            let header = r == 0 && item.has("header")
            for k in 0..<cols {
                let i = r * cols + k; guard i < item.list.count else { continue }
                let cell = CGRect(x: xEdge(k), y: yEdge(r), width: xEdge(k + 1) - xEdge(k), height: yEdge(r + 1) - yEdge(r))
                let fill = marked.contains(i) ? theme.color(.good).opacity(0.40) : header ? color.opacity(0.28) : color.opacity(0.07)
                l.fill(Path(cell.insetBy(dx: 1, dy: 1)), with: .color(fill))
                l.stroke(Path(cell.offsetBy(dx: 0.5, dy: 0.5)), with: .color(theme.subtleInk.opacity(0.45)), lineWidth: 1)
                let size = max(10, min(16, h * 0.42))
                l.draw(Text(item.list[i]).font(boardFont(theme, size: size, weight: header ? .bold : .medium, design: .rounded)).foregroundColor(theme.ink),
                       at: CGPoint(x: cell.midX, y: cell.midY))
            }
        }
        // One rounded border around the whole grid, faded with the draw-on progress.
        ctx.stroke(Path(roundedRect: CGRect(x: xEdge(0), y: yEdge(0), width: xEdge(cols) - xEdge(0), height: yEdge(rows) - yEdge(0)), cornerRadius: 4),
                   with: .color(color.opacity(0.8 * p)), lineWidth: 1.5)
        // Emphasised rows and cells: a glowing ring in the emphasis colour (the same colour as item emphasis).
        let glow = theme.v2 != nil ? theme.subtleInk : theme.color(.yellow)
        var boxes: [CGRect] = emphasisRows.sorted().filter { $0 < rows }.map {
            CGRect(x: topLeft.x, y: topLeft.y + h * CGFloat($0), width: w * CGFloat(cols), height: h)
        }
        boxes += emphasisCells.sorted().filter { $0 < rows * cols }.map {
            CGRect(x: topLeft.x + w * CGFloat($0 % cols), y: topLeft.y + h * CGFloat($0 / cols), width: w, height: h)
        }
        for box in boxes {
            ctx.drawLayer { l in
                if theme.v2 == nil { l.addFilter(.shadow(color: glow.opacity(0.9), radius: 8)) }
                l.stroke(Path(roundedRect: box.insetBy(dx: -2, dy: -2), cornerRadius: 5), with: .color(glow.opacity(0.95 * p)), lineWidth: 2.5)
            }
        }
    }

    static func array(_ ctx: GraphicsContext, _ item: MGItem, _ vp: MGViewport, _ theme: MGTheme, _ color: Color, _ p: Double) {
        guard let c = item.pts.first else { return }
        let cell = item.n("cell", 1), n = item.list.count
        let side = vp.length(cell)
        let left = vp.point(c - MGPoint(cell * Double(n) / 2, 0))
        let marked = Set(item.marked)
        for (k, v) in item.list.enumerated() {
            let appear = min(1, max(0, p * Double(n) - Double(k) * 0.6))
            guard appear > 0 else { continue }
            let r = CGRect(x: left.x + side * CGFloat(k) + 2, y: left.y - side / 2 + 2, width: side - 4, height: side - 4)
            let fill = marked.contains(k) ? theme.color(.good) : color
            var l = ctx; l.opacity *= appear
            l.fill(Path(roundedRect: r, cornerRadius: 8), with: .color(fill.opacity(marked.contains(k) ? 0.45 : 0.18)))
            l.stroke(Path(roundedRect: r, cornerRadius: 8), with: .color(fill.opacity(0.9)), lineWidth: 1.8)
            l.draw(Text(v).font(boardFont(theme, size: max(11, min(20, side * 0.38)), weight: .bold, design: .rounded)).foregroundColor(theme.ink), at: CGPoint(x: r.midX, y: r.midY))
            small(l, theme, String(k), at: CGPoint(x: r.midX, y: r.minY - 9), color: theme.subtleInk.opacity(0.8))
        }
        // Pointers below their cell; several on one cell stack downward.
        var stack: [Int: Int] = [:]
        let accent = theme.v2 != nil ? theme.ink : theme.color(.yellow)
        for ptr in item.pointers {
            guard let slot = pointerSlot(ptr.index) else { continue }
            let level = stack[slot, default: 0]; stack[slot] = level + 1
            let x = left.x + side * (CGFloat(ptr.index) + 0.5), y = left.y + side / 2 + 6 + CGFloat(level) * 22
            var tri = Path(); tri.move(to: CGPoint(x: x, y: y)); tri.addLine(to: CGPoint(x: x - 7, y: y + 10)); tri.addLine(to: CGPoint(x: x + 7, y: y + 10)); tri.closeSubpath()
            ctx.drawLayer { l in
                if theme.v2 == nil { l.addFilter(.shadow(color: accent.opacity(0.8), radius: 5)) }
                l.fill(tri, with: .color(accent))
            }
            ctx.draw(Text(ptr.label).font(boardFont(theme, size: 12, weight: .heavy, design: .rounded)).foregroundColor(accent), at: CGPoint(x: x + 14, y: y + 6), anchor: .leading)
        }
    }
}
