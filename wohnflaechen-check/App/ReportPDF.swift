import SwiftUI
import UIKit
import PDFKit
import WohnflaecheCore

/// Lays out a `Report` on A4 pages. Always light (it is printed paper), whatever the app's appearance.
enum ReportPDF {
    static let pageRect = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)

    static func render(_ report: Report) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "\(report.title): \(report.flatName)",
            kCGPDFContextCreator as String: "Wohnflächen-Check",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        return renderer.pdfData { ctx in
            PDFWriter(ctx: ctx).draw(report)
        }
    }
}

private final class PDFWriter {
    let ctx: UIGraphicsPDFRendererContext
    let margin: CGFloat = 50
    var y: CGFloat = 0
    var page = 0

    let ink = uiColor(0x1C1D1F)
    let muted = uiColor(0x6C6E72)
    let rule = uiColor(0xDEDCD5)
    let accent = uiColor(0x2B5583)
    let warning = uiColor(0xB2472B)
    let slope = uiColor(0xD9E3EE)
    let slopeLow = uiColor(0xAFC2D6)

    init(ctx: UIGraphicsPDFRendererContext) {
        self.ctx = ctx
    }

    var width: CGFloat { ReportPDF.pageRect.width - 2 * margin }
    var bottom: CGFloat { ReportPDF.pageRect.height - margin - 18 }

    // MARK: Text helpers

    func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular, serif: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if serif, let d = base.fontDescriptor.withDesign(.serif) { return UIFont(descriptor: d, size: size) }
        return base
    }

    func text(_ s: String, _ f: UIFont, _ c: UIColor, align: NSTextAlignment = .left) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byWordWrapping
        p.lineSpacing = 1.5
        return NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
    }

    func height(_ a: NSAttributedString, _ w: CGFloat) -> CGFloat {
        ceil(a.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
    }

    @discardableResult
    func put(_ a: NSAttributedString, x: CGFloat, top: CGFloat, w: CGFloat) -> CGFloat {
        let h = height(a, w)
        a.draw(with: CGRect(x: x, y: top, width: w, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return h
    }

    /// Draws at the cursor across the full width and moves the cursor down.
    func line(_ a: NSAttributedString, indent: CGFloat = 0, after: CGFloat = 0) {
        let h = height(a, width - indent)
        ensure(h)
        put(a, x: margin + indent, top: y, w: width - indent)
        y += h + after
    }

    func ensure(_ h: CGFloat) {
        if y + h > bottom { newPage() }
    }

    func newPage() {
        ctx.beginPage()
        page += 1
        y = margin
        let foot = text("Wohnflächen-Check · Keine Rechtsberatung · Seite \(page)", font(7.5), muted)
        put(foot, x: margin, top: ReportPDF.pageRect.height - margin + 6, w: width)
    }

    func hRule(_ color: UIColor? = nil, lineWidth: CGFloat = 0.5, x: CGFloat? = nil, w: CGFloat? = nil) {
        let c = ctx.cgContext
        c.setStrokeColor((color ?? rule).cgColor)
        c.setLineWidth(lineWidth)
        c.move(to: CGPoint(x: x ?? margin, y: y))
        c.addLine(to: CGPoint(x: (x ?? margin) + (w ?? width), y: y))
        c.strokePath()
    }

    // MARK: Report

    func draw(_ r: Report) {
        newPage()
        line(text(r.title.uppercased(), font(8, .semibold), muted), after: 4)
        line(text(r.flatName, font(22, .semibold, serif: true), ink), after: 2)
        if !r.address.isEmpty { line(text(r.address, font(10.5), ink), after: 2) }
        line(text(r.dateLine, font(8.5), muted), after: 10)
        // For a printout a landlord can check and the person who measured can sign.
        line(text(r.measuredLine, font(10), ink), after: 6)
        line(text(r.signatureLine, font(10), ink), after: 16)
        hRule(ink, lineWidth: 0.8)
        y += 14

        // Summary: total on the left (a little wider, for the range line), contract and deviation on the right.
        let leftW = width * 0.52
        let rightW = width - leftW - 16
        let top = y
        var left: CGFloat = 0
        left += put(text(r.totalLabel.uppercased() + " NACH WOFLV", font(8, .semibold), muted), x: margin, top: top, w: leftW) + 2
        left += put(text(r.totalValue, font(30, .regular, serif: true), ink), x: margin, top: top + left, w: leftW) + 2
        left += put(text(r.rangeLine, font(8.5), muted), x: margin, top: top + left, w: leftW)
        var right: CGFloat = 14
        let rx = margin + leftW + 16
        if let c = r.contractLine {
            right += put(text(c, font(11), ink), x: rx, top: top + right, w: rightW) + 4
        }
        if let d = r.deviationLine {
            right += put(text(d, font(11, .semibold), r.isWarning ? warning : ink), x: rx, top: top + right, w: rightW) + 4
        }
        if let rent = r.rentLine {
            right += put(text(rent, font(9), muted), x: rx, top: top + right, w: rightW)
        }
        y = top + max(left, right) + 16

        // Verdict with a coloured bar.
        let vTitle = text(r.verdictTitle, font(12, .semibold), r.isWarning ? warning : ink)
        let vText = text(r.verdictText, font(9.5), ink)
        let vMoney = r.moneyLine.map { text($0, font(9.5, .semibold), ink) }
        var vH = height(vTitle, width - 14) + 4 + height(vText, width - 14)
        if let vMoney { vH += 6 + height(vMoney, width - 14) }
        ensure(vH)
        let c = ctx.cgContext
        c.setFillColor((r.isWarning ? warning : accent).cgColor)
        c.fill(CGRect(x: margin, y: y, width: 3, height: vH))
        var vy = y
        vy += put(vTitle, x: margin + 14, top: vy, w: width - 14) + 4
        vy += put(vText, x: margin + 14, top: vy, w: width - 14)
        if let vMoney {
            put(vMoney, x: margin + 14, top: vy + 6, w: width - 14)
        }
        y += vH + 24

        for section in r.sections {
            if let shape = section.shape {
                roomSection(section, shape: shape)
            } else {
                plainSection(section)
            }
        }

        y += 6
        ensure(60)
        hRule()
        y += 8
        line(text(r.disclaimer, font(8.5), muted))
    }

    private func sectionTitle(_ title: String) {
        line(text(title, font(13, .semibold, serif: true), ink), after: 6)
    }

    private func plainSection(_ s: ReportSection) {
        ensure(60)
        sectionTitle(s.title)
        if !s.rows.isEmpty {
            table(s.rows, x: margin, w: width)
        }
        for p in s.paragraphs {
            let bullet = text("–", font(9), muted)
            let body = text(p, font(9), ink)
            let h = height(body, width - 12)
            ensure(h)
            put(bullet, x: margin, top: y, w: 10)
            put(body, x: margin + 12, top: y, w: width - 12)
            y += h + 4
        }
        y += 18
    }

    private func roomSection(_ s: ReportSection, shape: FloorShape) {
        let sketchW: CGFloat = 160, sketchH: CGFloat = 130
        let tableX = margin + sketchW + 16
        let tableW = width - sketchW - 16
        let rowsH = tableHeight(s.rows, w: tableW)
        let titleH = height(text(s.title, font(13, .semibold, serif: true), ink), width) + 6
        let methodH = s.method.map { height(text($0, font(8.5), muted), width) + 4 } ?? 0
        let wallLines = s.walls.count > 4 ? (s.walls.count + 1) / 2 : s.walls.count
        let surveyH: CGFloat = (s.walls.isEmpty && s.measurements.isEmpty) ? 0
            : 6 + 14 + CGFloat(wallLines + s.measurements.count) * 14 + 8
        // Keep a room on one page when it fits on one; never ask for more than a page (that would leave a blank one).
        ensure(min(titleH + methodH + max(sketchH, rowsH + surveyH), bottom - margin - 1))
        sectionTitle(s.title)
        if let m = s.method {
            y -= 2
            line(text(m, font(8.5), muted), after: 4)
        }
        let top = y
        let startPage = page
        drawSketch(shape, slopes: s.slopes, in: CGRect(x: margin, y: top, width: sketchW, height: sketchH))
        table(s.rows, x: tableX, w: tableW)
        // Aufmaß: the measurements behind the numbers, with the wall letters from the sketch.
        if !s.walls.isEmpty || !s.measurements.isEmpty {
            y += 6
            let head = text("AUFMASS", font(7.5, .semibold), muted)
            ensure(height(head, tableW) + 14)
            y += put(head, x: tableX, top: y, w: tableW) + 3
            measureGrid(s.walls, x: tableX, w: tableW, columns: s.walls.count > 4 ? 2 : 1)
            measureGrid(s.measurements, x: tableX, w: tableW, columns: 1)
        }
        // Only line up with the sketch when no page break came in between.
        if page == startPage {
            y = max(y, top + sketchH)
            if !s.slopes.isEmpty {
                let key = text("Hell: Decke 1 bis 2 m hoch (zählt halb). Dunkel: unter 1 m (zählt nicht).", font(7.5), muted)
                put(key, x: margin, top: top + sketchH + 2, w: sketchW)
                y = max(y, top + sketchH + 2 + height(key, sketchW))
            }
        }
        for p in s.paragraphs {
            line(text(p, font(8.5), muted), indent: sketchW + 16, after: 2)
        }
        y += 20
    }

    /// Compact label/value rows, filled column by column.
    private func measureGrid(_ rows: [ReportRow], x: CGFloat, w: CGFloat, columns: Int) {
        guard !rows.isEmpty else { return }
        let cols = max(1, columns)
        let gap: CGFloat = 14
        let colW = (w - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let valueW: CGFloat = 52
        let rowH: CGFloat = 14
        let perColumn = (rows.count + cols - 1) / cols
        var start = 0
        while start < perColumn {
            // Rows that share a line across the columns are drawn together, so a page break keeps them aligned.
            ensure(rowH)
            for col in 0..<cols {
                let i = col * perColumn + start
                guard i < rows.count else { continue }
                let cx = x + CGFloat(col) * (colW + gap)
                let row = rows[i]
                put(text(row.label, font(8.5), ink), x: cx, top: y + 2, w: colW - valueW)
                put(text(row.value, UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .regular), ink, align: .right),
                    x: cx + colW - valueW, top: y + 2, w: valueW)
                let c = ctx.cgContext
                c.setStrokeColor(rule.cgColor)
                c.setLineWidth(0.4)
                c.move(to: CGPoint(x: cx, y: y + rowH))
                c.addLine(to: CGPoint(x: cx + colW, y: y + rowH))
                c.strokePath()
            }
            y += rowH
            start += 1
        }
        y += 4
    }

    // MARK: Table

    private let shareW: CGFloat = 44
    private let valueW: CGFloat = 78

    private func rowParts(_ row: ReportRow, w: CGFloat) -> (label: NSAttributedString, detail: NSAttributedString?, labelW: CGFloat) {
        let labelW = w - shareW - valueW - 8
        let weight: UIFont.Weight = row.isTotal ? .semibold : .regular
        let label = text(row.label, font(9.5, weight), row.isMuted ? muted : ink)
        let detail = row.detail.map { text($0, font(8), muted) }
        return (label, detail, labelW)
    }

    private func rowHeight(_ row: ReportRow, w: CGFloat) -> CGFloat {
        let parts = rowParts(row, w: w)
        var h = height(parts.label, parts.labelW)
        if let d = parts.detail { h += 1 + height(d, parts.labelW) }
        return h + 8
    }

    private func tableHeight(_ rows: [ReportRow], w: CGFloat) -> CGFloat {
        rows.reduce(0) { $0 + rowHeight($1, w: w) }
    }

    private func table(_ rows: [ReportRow], x: CGFloat, w: CGFloat) {
        for row in rows {
            let h = rowHeight(row, w: w)
            ensure(h)
            let parts = rowParts(row, w: w)
            if row.isTotal { hRule(ink, lineWidth: 0.6, x: x, w: w) }
            var ty = y + 4
            ty += put(parts.label, x: x, top: ty, w: parts.labelW)
            if let d = parts.detail { put(d, x: x, top: ty + 1, w: parts.labelW) }
            let weight: UIFont.Weight = row.isTotal ? .semibold : .regular
            let color = row.isMuted ? muted : ink
            if !row.share.isEmpty {
                put(text(row.share, UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: weight), muted, align: .right),
                    x: x + w - valueW - shareW, top: y + 4, w: shareW)
            }
            put(text(row.value, UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: weight), color, align: .right),
                x: x + w - valueW, top: y + 4, w: valueW)
            y += h
            if !row.isTotal {
                hRule(rule, lineWidth: 0.4, x: x, w: w)
            }
        }
        y += 2
    }

    // MARK: Sketch

    private func drawSketch(_ shape: FloorShape, slopes: [Slope], in rect: CGRect) {
        let labelFont = font(7)
        let layout = SketchLayout(shape: shape, slopes: slopes, in: rect, padding: 26, withLabels: true,
                                  letters: true, labelSize: { self.text($0, labelFont, self.muted).size() })
        let c = ctx.cgContext
        c.saveGState()
        c.addPath(layout.outline)
        c.clip()
        c.setFillColor(slope.cgColor)
        for b in layout.bandsUnder2m { c.fill(b) }
        c.setFillColor(slopeLow.cgColor)
        for b in layout.bandsUnder1m { c.fill(b) }
        c.restoreGState()
        c.addPath(layout.outline)
        c.setStrokeColor(ink.cgColor)
        c.setLineWidth(1)
        c.setLineJoin(.miter)
        c.strokePath()
        for label in layout.labels {
            let a = text(label.text, labelFont, muted)
            let size = a.size()
            a.draw(at: CGPoint(x: label.point.x - size.width / 2, y: label.point.y - size.height / 2))
        }
    }
}

/// Shows the PDF exactly as it will be shared.
struct PDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

struct ReportView: View {
    @Environment(Store.self) private var store
    let flatID: UUID
    @State private var data: Data?
    @State private var url: URL?

    var body: some View {
        Group {
            if let data {
                PDFPreview(data: data)
                    .ignoresSafeArea(edges: .bottom)
            } else if store.flat(flatID) == nil {
                Text("Diese Wohnung gibt es nicht mehr.").foregroundStyle(Palette.muted)
            } else {
                ProgressView("Bericht wird erstellt")
            }
        }
        .navigationTitle("Bericht")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let url {
                    ShareLink(item: url) {
                        Label("Teilen", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .onAppear(perform: make)
    }

    private func make() {
        guard let flat = store.flat(flatID) else { return }
        let report = ReportBuilder.make(flat, now: store.now)
        let pdf = ReportPDF.render(report)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(ReportBuilder.fileName(for: flat))
        try? pdf.write(to: target, options: .atomic)
        data = pdf
        url = target
    }
}
