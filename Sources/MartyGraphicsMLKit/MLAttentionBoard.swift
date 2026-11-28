// SPDX-License-Identifier: Apache-2.0
import CoreGraphics

extension MLBoard {
    func attention(_ item: MLAttention, frame: Int) {
        if modern != nil {
            attentionV2(item, progress: item.displayed(at: frame))
            return
        }
        simplified(MLAttention.label)
        let progress = item.displayed(at: frame)
        let layout = CGRect(x: panel.minX, y: panel.minY + 107, width: panel.width, height: panel.height - 195)
        card(layout)
        let art = layout.insetBy(dx: 35, dy: 79)
        let scale = min(art.width / Double(item.image.width), art.height / Double(item.image.height))
        let edge = Double(item.patchSize) * scale
        let image = CGRect(x: art.midX - Double(item.columns) * edge / 2,
                           y: art.midY - Double(item.rows) * edge / 2,
                           width: Double(item.columns) * edge, height: Double(item.rows) * edge)
        pixelImage(item.image, in: image)
        fill(image, color: CGColor(srgbRed: 0.07, green: 0.04, blue: 0.07, alpha: 0.62))
        func rect(_ cell: MLAttention.Cell) -> CGRect {
            CGRect(x: image.minX + Double(cell.column) * edge, y: image.minY + Double(cell.row) * edge,
                   width: edge, height: edge)
        }
        let query = rect(item.query)
        let tint = color(.accent)
        let grid = tint.copy(alpha: 0.60) ?? tint
        for column in 0...item.columns {
            let x = image.minX + Double(column) * edge
            line([CGPoint(x: x, y: image.minY), CGPoint(x: x, y: image.maxY)], color: grid, width: min(1.5, edge * 0.1))
        }
        for row in 0...item.rows {
            let y = image.minY + Double(row) * edge
            line([CGPoint(x: image.minX, y: y), CGPoint(x: image.maxX, y: y)], color: grid, width: min(1.5, edge * 0.1))
        }
        let focus = color(.good)
        for (target, weight) in zip(item.targets, item.distribution.probabilities) where weight > 0 && progress > 0 {
            let cell = rect(target)
            let opacity = weight / item.strongest * progress
            fill(cell.insetBy(dx: 1.2, dy: 1.2), color: focus.copy(alpha: opacity * 0.43) ?? focus)
            let destination = CGPoint(x: query.midX + (cell.midX - query.midX) * progress,
                                      y: query.midY + (cell.midY - query.midY) * progress)
            line([CGPoint(x: query.midX, y: query.midY), destination],
                 color: focus.copy(alpha: opacity) ?? focus, width: min(3.5, edge * 0.15))
        }
        let queryTint = color(.yellow)
        context.setStrokeColor(queryTint)
        context.setLineWidth(min(3.4, edge * 0.16))
        context.stroke(query.insetBy(dx: 1, dy: 1))
        let marker = min(17, edge * 0.38)
        fill(CGRect(x: query.midX - marker / 2, y: query.midY - marker / 2, width: marker, height: marker),
             color: queryTint, radius: marker / 2)
        text("Query patch", x: layout.midX, y: layout.minY + 36, size: MLStyle.heading,
             maxWidth: layout.width - 26, color: queryTint)
        text("Links brighten with weight", x: layout.midX, y: layout.maxY - 33, size: MLStyle.body,
             maxWidth: layout.width - 26, color: focus)
        if progress == 1 {
            let total = Self.number(item.distribution.sum, precision: "%.2f")
            let strongest = Self.number(item.strongest * 100, precision: "%.2f")
            text("Softmax total \(total) · strongest \(strongest)%", x: panel.midX, y: panel.maxY - 46,
                 size: MLStyle.body, maxWidth: panel.width - 24, face: .mono)
        }
    }

    private func attentionV2(_ item: MLAttention, progress: Double) {
        let sideBySide = panel.width >= 850
        let top = panel.minY + 56 * unit
        let chartWidth = sideBySide ? panel.width * 0.60 : panel.width
        let bottomReserve = sideBySide ? 36.0 : 246 * unit
        let availableHeight = panel.maxY - top - bottomReserve
        let height = min(availableHeight, panel.width * 0.82)
        let chart = CGRect(x: panel.minX, y: top, width: chartWidth, height: height)
        let edge = min((chart.width - 32 * unit) / Double(item.columns),
                       (chart.height - 68 * unit) / Double(item.rows))
        let imageWidth = Double(item.columns) * edge
        let imageHeight = Double(item.rows) * edge
        let image = CGRect(x: chart.midX - imageWidth / 2, y: chart.minY + 64 * unit,
                           width: imageWidth, height: imageHeight)
        text("Query patch", x: image.minX, y: chart.minY + 24 * unit, size: MLStyle.heading,
             maxWidth: chart.width, alignment: .left)
        pixelImage(item.image, in: image)

        func rect(_ cell: MLAttention.Cell) -> CGRect {
            let x = image.minX + Double(cell.column) * edge
            let y = image.minY + Double(cell.row) * edge
            return CGRect(x: x, y: y, width: edge, height: edge)
        }
        let query = rect(item.query)
        let source = CGPoint(x: query.midX, y: query.midY)
        let weights = item.distribution.probabilities
        let ranked = weights.indices.sorted { a, b in
            weights[a] == weights[b] ? a < b : weights[a] > weights[b]
        }
        let strongest = max(item.strongest, Double.leastNonzeroMagnitude)
        for index in weights.indices {
            let strength = weights[index] / strongest
            let alpha = 0.82 * (1 - strength) * progress
            if alpha > 0 {
                let shade = stage.copy(alpha: alpha) ?? stage
                fill(rect(item.targets[index]), color: shade)
            }
        }
        patchGaps(in: image, columns: item.columns, rows: item.rows, opacity: 1)

        if progress > 0 {
            for index in ranked.reversed() where weights[index] > 0 {
                let strength = weights[index] / strongest
                let cell = rect(item.targets[index])
                let x = source.x + (cell.midX - source.x) * progress
                let y = source.y + (cell.midY - source.y) * progress
                let end = CGPoint(x: x, y: y)
                let width = min((3 + 17 * strength) * unit, edge * 0.22)
                let opacity = (0.3 + 0.7 * strength) * progress
                let link = ink.copy(alpha: opacity) ?? ink
                line([source, end], color: link, width: width)
                let radius = min(width * 0.83, edge * 0.15)
                for point in [source, end] {
                    let dot = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
                    fill(dot, color: link, radius: radius)
                }
            }
        }
        stroke(query.insetBy(dx: 3 * unit, dy: 3 * unit), color: stage, width: 8 * unit)
        stroke(query.insetBy(dx: 3 * unit, dy: 3 * unit), color: highlight, width: 4 * unit)
        guard progress == 1 else { return }

        let topThree = ranked.prefix(3)
        for (rank, index) in topThree.enumerated() where edge >= 44 * unit {
            let cell = rect(item.targets[index])
            let value = Self.number(weights[index] * 100, precision: "%.1f") + "%"
            let fontSize = smallText
            let valueWidth = ceil(textWidth(value, size: fontSize, face: .mono)) + 12 * unit
            let hasRoom = valueWidth <= edge - 10 * unit
            let label = hasRoom ? value : String(rank + 1)
            let mark = CGRect(x: cell.minX + 5 * unit, y: cell.minY + 5 * unit,
                              width: hasRoom ? valueWidth : 30 * unit, height: 32 * unit)
            fill(mark, color: surface, radius: 4 * unit)
            text(label, x: mark.midX, y: mark.midY, size: fontSize, maxWidth: mark.width, face: .mono)
        }

        let railX = Double(chart.maxX) + 20 * unit
        let railY = Double(chart.minY) + 64 * unit
        let stackedX = Double(panel.minX) + 12 * unit
        let stackedY = Double(image.maxY) + 30 * unit
        let summaryX: Double = sideBySide ? railX : stackedX
        let summaryY: Double = sideBySide ? railY : stackedY
        let summaryWidth = max(1, panel.maxX - summaryX - 12 * unit)
        let peak = Self.number(item.strongest * 100, precision: "%.2f")
        let total = Self.number(item.distribution.sum, precision: "%.2f")
        text("Strongest link \(peak)% · total \(total)", x: summaryX, y: summaryY, size: MLStyle.body,
             maxWidth: summaryWidth, alignment: .left)
        for (rank, index) in topThree.enumerated() {
            let cell = item.targets[index]
            let percent = Self.number(weights[index] * 100, precision: "%.2f")
            let label = "\(rank + 1)  Row \(cell.row + 1), col \(cell.column + 1)  \(percent)%"
            let y = summaryY + (57 + Double(rank) * 40) * unit
            text(label, x: summaryX, y: y, size: smallText, maxWidth: summaryWidth, face: .mono, alignment: .left)
        }
        if let cutoff = topThree.last {
            let tied = ranked.dropFirst(topThree.count).prefix { weights[$0] == weights[cutoff] }.count
            if tied > 0 {
                let note = "and \(tied) more tied"
                let y = summaryY + 177 * unit
                text(note, x: summaryX, y: y, size: smallText, maxWidth: summaryWidth,
                     face: .mono, alignment: .left)
            }
        }
    }

}
