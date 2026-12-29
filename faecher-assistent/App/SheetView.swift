import PDFKit
import UIKit
import FaecherCore

/// One page below the ink: paper or the PDF page, the pictures on it and, for pages whose strokes are not live,
/// a picture of the ink. Everything slow (PDF, pictures, ink) is made away from the main thread and fades in.
final class SheetView: UIView {
    private(set) var page: NotebookPage
    private let note: UUID
    private let ink: InkStore
    private let paper: PaperView
    private let print = UIImageView()
    /// The visible part of the PDF page, sharp for the current zoom.
    private let part = UIImageView()
    private let inkPicture = UIImageView()
    private var pictures: [UUID: UIImageView] = [:]
    private let notice = UILabel()
    private var printTask: Task<Void, Never>?
    private var partTask: Task<Void, Never>?
    private var inkTask: Task<Void, Never>?
    private var pictureTasks: [UUID: Task<Void, Never>] = [:]

    init(page: NotebookPage, frame: CGRect, note: UUID, ink: InkStore, scale: CGFloat) {
        self.page = page
        self.note = note
        self.ink = ink
        paper = PaperView(frame: CGRect(origin: .zero, size: frame.size), style: page.pdfPage == nil ? page.paper : .blank)
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.borderColor = UIColor(white: 0, alpha: 0.12).cgColor
        layer.borderWidth = 0.5
        addSubview(paper)
        for v in [print, part, inkPicture] {
            v.contentMode = .scaleToFill
            v.frame = bounds
            v.isHidden = true
            addSubview(v)
        }
        setPictures(page.pictures, scale: scale)
        loadPrint(scale)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Off the screen: nothing of it is needed any more.
    func discard() {
        printTask?.cancel()
        partTask?.cancel()
        inkTask?.cancel()
        pictureTasks.values.forEach { $0.cancel() }
        removeFromSuperview()
    }

    func setPaper(_ style: PaperStyle) {
        page.paper = style
        if page.pdfPage == nil { paper.style = style }
    }

    // MARK: PDF

    /// First a small picture (also what flies past while scrolling fast), then the full one.
    private func loadPrint(_ scale: CGFloat) {
        guard page.pdfPage != nil else { return }
        if let ready = ink.cachedPrint(page, scale: scale) ?? ink.cachedPrint(page, scale: InkStore.previewScale) { show(ready) }
        printTask = Task { [weak self, page, note, ink] in
            for s in [InkStore.previewScale, scale] {
                guard let image = await ink.print(page, note: note, scale: s), !Task.isCancelled else { continue }
                self?.show(image)
            }
        }
    }

    private func show(_ image: UIImage) {
        print.image = image
        print.isHidden = false
    }

    /// Zoomed in, a picture of the whole page goes soft: the part on the screen is drawn again, from the PDF itself.
    func showPart(_ visible: CGRect, scale: CGFloat, baseScale: CGFloat) {
        partTask?.cancel()
        guard page.pdfPage != nil else { return }
        let area = visible.intersection(bounds)
        guard scale > baseScale * 1.1, area.width > 1, area.height > 1 else { part.isHidden = true; return }
        partTask = Task { [weak self, page, note, ink] in
            guard let image = await ink.print(page, note: note, scale: scale, area: area), !Task.isCancelled, let self else { return }
            part.image = image
            part.frame = area
            part.isHidden = false
        }
    }

    // MARK: Pictures on the page

    func setPictures(_ new: [PagePicture], scale: CGFloat) {
        page.pictures = new
        for id in pictures.keys where !new.contains(where: { $0.id == id }) {
            pictures.removeValue(forKey: id)?.removeFromSuperview()
            pictureTasks.removeValue(forKey: id)?.cancel()
        }
        for p in new {
            let v = pictures[p.id] ?? make(p, scale: scale)
            SheetView.place(v, p)
            insertSubview(v, belowSubview: inkPicture)
        }
    }

    private func make(_ p: PagePicture, scale: CGFloat) -> UIImageView {
        let v = UIImageView()
        v.contentMode = .scaleToFill
        v.backgroundColor = UIColor(white: 0.5, alpha: 0.12)
        pictures[p.id] = v
        pictureTasks[p.id] = Task { [weak v, note, ink] in
            // Room to make it bigger later without going soft at once.
            let image = await ink.picture(p.id, note: note, maxPixel: 2400)
            guard !Task.isCancelled else { return }
            v?.image = image
            if image != nil { v?.backgroundColor = nil }
        }
        return v
    }

    static func place(_ v: UIView, _ p: PagePicture) {
        v.transform = .identity
        let lying = p.turns % 2 == 1
        v.bounds = CGRect(x: 0, y: 0, width: lying ? p.height : p.width, height: lying ? p.width : p.height)
        v.center = CGPoint(x: p.x + p.width / 2, y: p.y + p.height / 2)
        v.transform = CGAffineTransform(rotationAngle: CGFloat(p.turns) * .pi / 2)
    }

    // MARK: Ink of pages that are not live

    var showsInk: Bool { !inkPicture.isHidden }

    /// Draws this page's strokes as a picture, until its ink is live in the canvas.
    func showInk(scale: CGFloat) async {
        let image = await ink.inkPicture(page, note: note, scale: scale)
        guard !Task.isCancelled else { return }
        inkPicture.image = image
        inkPicture.isHidden = image == nil
    }

    func startShowingInk(scale: CGFloat) {
        guard inkTask == nil, !showsInk else { return }
        inkTask = Task { [weak self] in
            await self?.showInk(scale: scale)
            self?.inkTask = nil
        }
    }

    func hideInk() {
        inkTask?.cancel()
        inkTask = nil
        inkPicture.isHidden = true
        inkPicture.image = nil
    }

    func showUnreadable() {
        guard notice.superview == nil else { return }
        notice.text = "Diese Seite lässt sich gerade nicht lesen. Damit nichts verloren geht, kannst du hier nicht schreiben. Öffne das Heft später noch einmal."
        notice.font = .systemFont(ofSize: 13)
        notice.textColor = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1)
        notice.numberOfLines = 0
        notice.frame = bounds.insetBy(dx: 24, dy: 16)
        notice.frame.size.height = notice.sizeThatFits(CGSize(width: notice.frame.width, height: 400)).height
        addSubview(notice)
    }
}

/// Empty paper with squares, lines or dots. The lines are layers, not a bitmap: sharp at every zoom and next to
/// no memory, however many pages are on the screen.
final class PaperView: UIView {
    var style: PaperStyle { didSet { if style != oldValue { build() } } }
    private var lines: [CALayer] = []

    init(frame: CGRect, style: PaperStyle) {
        self.style = style
        super.init(frame: frame)
        backgroundColor = PaperView.color
        isUserInteractionEnabled = false
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static let color = UIColor(red: 1, green: 0.996, blue: 0.98, alpha: 1)
    private static let mm: CGFloat = 72 / 25.4
    private static let line = UIColor(red: 0.45, green: 0.58, blue: 0.74, alpha: 0.38)
    private static let dot = line.withAlphaComponent(0.7)

    /// Where the lines are: 5 mm squares and dots, 9 mm lines, like a German school notebook.
    private static func across(_ style: PaperStyle, _ size: CGSize) -> [CGFloat] {
        switch style {
        case .blank: return []
        case .grid, .dots: return Array(stride(from: 5 * mm, to: size.height, by: 5 * mm))
        case .ruled: return Array(stride(from: 27 * mm, to: size.height - 9 * mm, by: 9 * mm))
        }
    }
    private static func down(_ style: PaperStyle, _ size: CGSize) -> [CGFloat] {
        style == .grid || style == .dots ? Array(stride(from: 5 * mm, to: size.width, by: 5 * mm)) : []
    }

    private func build() {
        lines.forEach { $0.removeFromSuperlayer() }
        lines = []
        let rows = PaperView.across(style, bounds.size), columns = PaperView.down(style, bounds.size)
        guard let top = rows.first else { return }
        let rowGap = rows.count > 1 ? rows[1] - rows[0] : 0
        if style == .dots {
            lines = [repeated(dotRow(columns), rows.count, CATransform3DMakeTranslation(0, rowGap, 0), y: top - 0.8)]
        } else {
            lines = [repeated(rule(CGRect(x: 0, y: 0, width: bounds.width, height: 0.5)), rows.count, CATransform3DMakeTranslation(0, rowGap, 0), y: top - 0.25)]
            if columns.count > 1 {
                let l = repeated(rule(CGRect(x: 0, y: 0, width: 0.5, height: bounds.height)), columns.count, CATransform3DMakeTranslation(columns[1] - columns[0], 0, 0), y: 0)
                l.frame.origin.x = columns[0] - 0.25
                lines.append(l)
            }
        }
        lines.forEach(layer.addSublayer)
    }

    private func rule(_ frame: CGRect) -> CALayer {
        let l = CALayer()
        l.frame = frame
        l.backgroundColor = PaperView.line.cgColor
        // Lines between two pixels would come out one or two pixels thick, in turns.
        l.allowsEdgeAntialiasing = true
        return l
    }

    private func dotRow(_ columns: [CGFloat]) -> CALayer {
        let size = CGSize(width: bounds.width, height: 1.6)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 6
        let image = UIGraphicsImageRenderer(size: size, format: format).image { r in
            PaperView.dot.setFill()
            for x in columns { r.cgContext.fillEllipse(in: CGRect(x: x - 0.8, y: 0, width: 1.6, height: 1.6)) }
        }
        let l = CALayer()
        l.frame = CGRect(origin: .zero, size: size)
        l.contents = image.cgImage
        l.contentsScale = 6
        l.minificationFilter = .trilinear
        return l
    }

    private func repeated(_ l: CALayer, _ count: Int, _ step: CATransform3D, y: CGFloat) -> CALayer {
        let r = CAReplicatorLayer()
        r.frame = CGRect(x: 0, y: y, width: l.frame.width, height: l.frame.height)
        r.addSublayer(l)
        r.instanceCount = count
        r.instanceTransform = step
        return r
    }

    /// The same paper for page pictures and PDF files.
    static func draw(_ style: PaperStyle, size: CGSize, in c: CGContext) {
        let rows = across(style, size), columns = down(style, size)
        if style == .dots {
            c.setFillColor(dot.cgColor)
            for x in columns { for y in rows { c.fillEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)) } }
            return
        }
        c.setStrokeColor(line.cgColor)
        c.setLineWidth(0.5)
        for y in rows { c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: size.width, y: y)) }
        for x in columns { c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: size.height)) }
        c.strokePath()
    }
}
