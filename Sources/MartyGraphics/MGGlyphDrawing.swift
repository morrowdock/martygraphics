// SPDX-License-Identifier: Apache-2.0
import CoreGraphics

extension MGGlyph {
    /// The glyph's paths in `box` (a square; the shorter side is used): `stroke` takes `strokeWidth(size:)` with round
    /// caps and joins, `fill` is filled. Both are in the box's coordinates.
    @_spi(Experimental) public func paths(in box: CGRect) -> (stroke: CGPath, fill: CGPath?) {
        let d: CGFloat = min(box.width, box.height)
        let origin = CGPoint(x: box.midX - d / 2, y: box.midY - d / 2)
        let width = CGFloat(Self.strokeWidth(size: Double(d)))
        let s = shape
        let stroke = CGMutablePath()
        for line in s.polylines {
            let points: [CGPoint] = line.map { p in
                CGPoint(x: origin.x + CGFloat(p.x) * d, y: origin.y + CGFloat(p.y) * d)
            }
            stroke.addLines(between: points)
        }
        let ring = CGRect(x: origin.x, y: origin.y, width: d, height: d).insetBy(dx: width / 2, dy: width / 2)
        if s.circle { stroke.addEllipse(in: ring) }
        guard s.halfFill else { return (stroke, nil) }
        let fill = CGMutablePath()
        let center = CGPoint(x: ring.midX, y: ring.midY)
        fill.addArc(center: center, radius: ring.width / 2, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        fill.closeSubpath()
        return (stroke, fill)
    }

    /// Draws the glyph in `box` in `color`.
    @_spi(Experimental) public func draw(in ctx: CGContext, box: CGRect, color: CGColor) {
        let p = paths(in: box)
        let d: CGFloat = min(box.width, box.height)
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setLineWidth(CGFloat(Self.strokeWidth(size: Double(d))))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(p.stroke)
        ctx.strokePath()
        if let fill = p.fill {
            ctx.setFillColor(color)
            ctx.addPath(fill)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }
}
