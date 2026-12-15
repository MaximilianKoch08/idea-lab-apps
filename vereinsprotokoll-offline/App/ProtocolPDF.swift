import UIKit
import VereinsprotokollCore

/// Lays out the protocol on A4 pages: serif body, plain rules, no colour except a grey bar beside resolutions.
/// Always light, because it is printed and signed on paper.
enum ProtocolPDF {
    static let pageRect = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)

    static func render(_ doc: ProtocolDocument, footer: String) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: doc.title,
            kCGPDFContextCreator as String: "Vereinsprotokoll",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        return renderer.pdfData { ctx in
            PDFWriter(ctx: ctx, footer: footer).draw(doc)
        }
    }

    /// Writes the PDF to a temporary file named like the protocol, for ShareLink.
    static func write(_ doc: ProtocolDocument, footer: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(doc.fileName + ".pdf")
        try render(doc, footer: footer).write(to: url, options: .atomic)
        return url
    }
}

private final class PDFWriter {
    let ctx: UIGraphicsPDFRendererContext
    let footer: String
    let margin: CGFloat = 62
    var y: CGFloat = 0
    var page = 0

    let ink = uiColor(0x1D1F1E)
    let muted = uiColor(0x5F6361)
    let rule = uiColor(0xC9C6BD)
    let bar = uiColor(0x8A8D8B)

    init(ctx: UIGraphicsPDFRendererContext, footer: String) {
        self.ctx = ctx
        self.footer = footer
    }

    var width: CGFloat { ProtocolPDF.pageRect.width - 2 * margin }
    var bottom: CGFloat { ProtocolPDF.pageRect.height - margin - 14 }

    // MARK: Text helpers

    func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular, serif: Bool = true, italic: Bool = false) -> UIFont {
        var descriptor = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        if serif, let d = descriptor.withDesign(.serif) { descriptor = d }
        if italic, let d = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) { descriptor = d }
        return UIFont(descriptor: descriptor, size: size)
    }

    func text(_ s: String, _ f: UIFont, _ c: UIColor, spacing: CGFloat = 2, kern: CGFloat = 0) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        p.lineSpacing = spacing
        p.hyphenationFactor = 0.6
        return NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p, .kern: kern])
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
        let foot = text("\(footer) · Seite \(page)", font(7.5, serif: false), muted)
        put(foot, x: margin, top: ProtocolPDF.pageRect.height - margin + 10, w: width)
    }

    func hRule(_ color: UIColor, lineWidth: CGFloat = 0.5) {
        let c = ctx.cgContext
        c.setStrokeColor(color.cgColor)
        c.setLineWidth(lineWidth)
        c.move(to: CGPoint(x: margin, y: y))
        c.addLine(to: CGPoint(x: margin + width, y: y))
        c.strokePath()
    }

    // MARK: Document

    func draw(_ doc: ProtocolDocument) {
        newPage()
        for block in doc.blocks {
            switch block {
            case .title(let t):
                line(text(t.uppercased(), font(8.5, .semibold, serif: false), muted, kern: 0.8), after: 4)
            case .subtitle(let t):
                line(text(t, font(19, .semibold), ink), after: 14)
                hRule(ink, lineWidth: 0.8)
                y += 12
            case .facts(let facts):
                let labelW: CGFloat = 130
                for f in facts {
                    let value = text(f.value, font(10.5), ink)
                    let h = max(height(value, width - labelW), 14)
                    ensure(h)
                    put(text(f.label, font(9, serif: false), muted), x: margin, top: y + 1.5, w: labelW - 8)
                    put(value, x: margin + labelW, top: y, w: width - labelW)
                    y += h + 3
                }
                y += 10
            case .heading(let h):
                // Keep a heading with at least the first lines of what follows.
                ensure(60)
                y += 8
                line(text(h.uppercased(), font(8.5, .semibold, serif: false), ink, kern: 0.8), after: 3)
                hRule(rule)
                y += 8
            case .agendaList(let items):
                for item in items { line(text(item, font(10.5), ink), indent: 0, after: 2) }
                y += 8
            case .topHeading(let n, let title):
                ensure(50)
                y += 6
                line(text("TOP \(n)  \(title)", font(11.5, .semibold), ink), after: 4)
            case .paragraph(let p):
                line(text(p, font(10.5), ink, spacing: 2.5), after: 7)
            case .resolution(let r):
                drawResolution(r)
            case .closing(let c):
                y += 6
                line(text(c, font(10.5), ink), after: 6)
            case .signatures(let sigs):
                drawSignatures(sigs)
            }
        }
    }

    func drawResolution(_ r: ProtocolResolution) {
        let indent: CGFloat = 12
        let w = width - indent
        let parts: [NSAttributedString] = [
            text(r.kindLabel.uppercased(), font(7.5, .semibold, serif: false), muted, kern: 0.6),
            text(r.antrag, font(10.5), ink, spacing: 2.5),
            text(r.voteLine, font(10.5, .semibold), ink),
        ] + r.extraLines.map { text($0, font(9.5, italic: true), muted) }
        let total = parts.map { height($0, w) + 3 }.reduce(0, +)
        // Keep a resolution on one page when it fits on one.
        if total < bottom - margin { ensure(total) }
        let top = y
        let startPage = page
        for p in parts { line(p, indent: indent, after: 3) }
        if page == startPage, y > top {
            let c = ctx.cgContext
            c.setFillColor(bar.cgColor)
            c.fill(CGRect(x: margin, y: top + 1, width: 2, height: y - top - 4))
        }
        y += 8
    }

    func drawSignatures(_ sigs: [ProtocolSignature]) {
        let blockHeight: CGFloat = 96
        ensure(blockHeight)
        y += 40
        let gap: CGFloat = 28
        let colW = (width - gap * CGFloat(max(0, sigs.count - 1))) / CGFloat(max(1, sigs.count))
        let c = ctx.cgContext
        c.setStrokeColor(ink.cgColor)
        c.setLineWidth(0.6)
        var maxH: CGFloat = 0
        for (i, s) in sigs.enumerated() {
            let x = margin + CGFloat(i) * (colW + gap)
            c.move(to: CGPoint(x: x, y: y))
            c.addLine(to: CGPoint(x: x + colW, y: y))
            c.strokePath()
            var h = put(text("Ort, Datum, Unterschrift", font(8, serif: false), muted), x: x, top: y + 4, w: colW) + 4
            h += put(text(s.role, font(9.5, .semibold, serif: false), ink), x: x, top: y + h, w: colW) + 2
            if !s.name.isEmpty { h += put(text(s.name, font(9.5), ink), x: x, top: y + h, w: colW) }
            maxH = max(maxH, h)
        }
        y += maxH + 10
    }
}
