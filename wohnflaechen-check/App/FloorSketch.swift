import SwiftUI
import UIKit
import WohnflaecheCore

/// A room's floor fitted into a rectangle: outline, sloped-ceiling bands and edge lengths.
/// Shared by the SwiftUI sketch and the PDF.
struct SketchLayout {
    struct Label {
        let text: String
        let point: CGPoint
    }

    let outline: CGPath
    /// Strips where the ceiling is lower than 2 m, and (inside them) lower than 1 m.
    let bandsUnder2m: [CGRect]
    let bandsUnder1m: [CGRect]
    let labels: [Label]

    /// - Parameters:
    ///   - centered: centre the drawing horizontally (room page, editor); otherwise left-aligned (PDF, list).
    ///   - letters: prefix each length with the wall's letter ("a 4,20"), matching the report's Aufmaß.
    ///   - labelSize: measured size of a label's text in points, so labels sit just outside the wall.
    init(shape: FloorShape, slopes: [Slope], in rect: CGRect, padding: CGFloat, withLabels: Bool,
         centered: Bool = false, letters: Bool = false, labelSize: (String) -> CGSize = { _ in CGSize(width: 24, height: 12) }) {
        let outlines = shape.outlines
        let all = outlines.flatMap { $0 }
        let minX = all.map(\.x).min() ?? 0, minY = all.map(\.y).min() ?? 0
        let size = shape.boundingSize
        let inner = rect.insetBy(dx: padding, dy: padding)
        let w = max(size.width, 0.01), h = max(size.height, 0.01)
        let scale = max(0, min(inner.width / CGFloat(w), inner.height / CGFloat(h)))
        let drawnW = CGFloat(w) * scale, drawnH = CGFloat(h) * scale
        // Left-aligned horizontally like the rest of the layout (or centred), centred vertically.
        let origin = CGPoint(x: centered ? inner.midX - drawnW / 2 : inner.minX, y: inner.midY - drawnH / 2)

        func map(_ p: Point) -> CGPoint {
            CGPoint(x: origin.x + CGFloat(p.x - minX) * scale, y: origin.y + CGFloat(p.y - minY) * scale)
        }

        let path = CGMutablePath()
        for ring in outlines where ring.count >= 3 {
            path.move(to: map(ring[0]))
            for p in ring.dropFirst() { path.addLine(to: map(p)) }
            path.closeSubpath()
        }
        outline = path

        // Slopes are drawn along the edges of the bounding box: first along the top, then bottom, left, right.
        var b2: [CGRect] = [], b1: [CGRect] = []
        let box = CGRect(x: origin.x, y: origin.y, width: drawnW, height: drawnH)
        for (i, s) in slopes.enumerated() {
            let d2 = CGFloat(max(0, s.depthUnder2m)) * scale
            let d1 = CGFloat(max(0, min(s.depthUnder1m, s.depthUnder2m))) * scale
            let len = CGFloat(max(0, s.wallLength)) * scale
            switch i % 4 {
            case 0:
                b2.append(CGRect(x: box.minX, y: box.minY, width: min(len, drawnW), height: d2))
                b1.append(CGRect(x: box.minX, y: box.minY, width: min(len, drawnW), height: d1))
            case 1:
                b2.append(CGRect(x: box.minX, y: box.maxY - d2, width: min(len, drawnW), height: d2))
                b1.append(CGRect(x: box.minX, y: box.maxY - d1, width: min(len, drawnW), height: d1))
            case 2:
                b2.append(CGRect(x: box.minX, y: box.minY, width: d2, height: min(len, drawnH)))
                b1.append(CGRect(x: box.minX, y: box.minY, width: d1, height: min(len, drawnH)))
            default:
                b2.append(CGRect(x: box.maxX - d2, y: box.minY, width: d2, height: min(len, drawnH)))
                b1.append(CGRect(x: box.maxX - d1, y: box.minY, width: d1, height: min(len, drawnH)))
            }
        }
        bandsUnder2m = b2
        bandsUnder1m = b1

        var labels: [Label] = []
        if withLabels && scale > 0 {
            for (ringIndex, ring) in outlines.enumerated() {
                for (edgeIndex, (a, b)) in PolygonMath.edges(ring).enumerated() {
                    let length = a.distance(to: b)
                    guard length >= 0.5, CGFloat(length) * scale >= 34 else { continue }
                    let lengthText = Format.number(length)
                    let letter = letters ? shape.wallLetter(ring: ringIndex, edge: edgeIndex) : ""
                    let text = letter.isEmpty ? lengthText : "\(letter) \(lengthText)"
                    let mid = Point((a.x + b.x) / 2, (a.y + b.y) / 2)
                    var nx = -(b.y - a.y) / length, ny = (b.x - a.x) / length
                    // Move the label's centre out by half its extent across the wall plus 4 points, so a
                    // label on a side wall clears the line however wide it is.
                    let labelBox = labelSize(text)
                    let points = abs(nx) * Double(labelBox.width) / 2 + abs(ny) * Double(labelBox.height) / 2 + 4
                    let offset = points / Double(scale)
                    var probe = Point(mid.x + nx * offset, mid.y + ny * offset)
                    if PolygonMath.contains(ring, probe) {
                        nx = -nx; ny = -ny
                        probe = Point(mid.x + nx * offset, mid.y + ny * offset)
                    }
                    // An edge shared with another rectangle is inside the room: no label.
                    if outlines.contains(where: { $0 != ring && PolygonMath.contains($0, probe) }) { continue }
                    labels.append(Label(text: text, point: map(probe)))
                }
            }
        }
        self.labels = labels
    }
}

/// The floor plan as a line drawing, with sloped-ceiling strips shaded and edge lengths written along the walls.
struct FloorSketch: View {
    let shape: FloorShape
    var slopes: [Slope] = []
    var showLabels = true
    var lineWidth: CGFloat = 1.4
    var centered = false

    private func labelText(_ s: String) -> Text {
        Text(s).font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.muted)
    }

    var body: some View {
        Canvas { ctx, size in
            let layout = SketchLayout(shape: shape, slopes: slopes, in: CGRect(origin: .zero, size: size),
                                      padding: showLabels ? 30 : lineWidth + 1, withLabels: showLabels,
                                      centered: centered,
                                      labelSize: { ctx.resolve(labelText($0)).measure(in: size) })
            let outline = Path(layout.outline)
            ctx.fill(outline, with: .color(Palette.card))
            if !layout.bandsUnder2m.isEmpty {
                ctx.drawLayer { layer in
                    layer.clip(to: outline)
                    for band in layout.bandsUnder2m { layer.fill(Path(band), with: .color(Palette.slope)) }
                    for band in layout.bandsUnder1m { layer.fill(Path(band), with: .color(Palette.slopeLow)) }
                }
            }
            ctx.stroke(outline, with: .color(Palette.ink), style: StrokeStyle(lineWidth: lineWidth, lineJoin: .miter))
            for label in layout.labels {
                ctx.draw(labelText(label.text), at: label.point)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Small key under a sketch with slopes.
struct SlopeLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            item(Palette.slope, "1 bis 2 m hoch, zählt halb")
            item(Palette.slopeLow, "unter 1 m, zählt nicht")
        }
        .font(.caption2)
        .foregroundStyle(Palette.muted)
    }

    private func item(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Rectangle().fill(color).frame(width: 12, height: 8)
            Text(text)
        }
    }
}
