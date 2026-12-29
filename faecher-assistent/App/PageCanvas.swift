import PDFKit
import PencilKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import FaecherCore

/// What the pages of one open notebook share: Apple's tool palette (pens, marker, eraser, lasso, ruler) keeps the
/// chosen pen from page to page.
@MainActor
final class NotebookSession {
    let picker = PKToolPicker()
    weak var page: PageCanvasView?

    /// Undo of the open page. Kept because a page that is being taken off the screen no longer finds it.
    weak var undoManager: UndoManager?

    init() {
        // Pen, colour and width come back with the next notebook.
        picker.stateAutosaveName = "heft"
        picker.showsDrawingPolicyControls = false
        // The paper stays light at night, so the ink must not flip its colours either.
        picker.colorUserInterfaceStyle = .light
        picker.overrideUserInterfaceStyle = .light
    }

    /// The text being typed first; it has its own history.
    private var active: UndoManager? { page?.typingUndoManager ?? page?.canvas.undoManager ?? undoManager }
    func undo() { active?.undo() }
    func redo() { active?.redo() }
}

struct PageCanvas: UIViewRepresentable {
    let page: NotebookPage
    let pdfImage: UIImage?
    let pdfPage: PDFPage?
    let session: NotebookSession
    let load: () -> InkStore.Loaded
    var isTyping: Bool
    var canWrite: Bool
    /// A finger writes (iPhone, iPad without a Pencil) or scrolls and turns pages.
    var fingerWrites: Bool
    /// Screenshot scene: opens zoomed in, to see that ink, paper and typed text stay together.
    var startZoom: CGFloat?
    let onInk: (PKDrawing) -> Void
    let onTexts: ([PageText]) -> Void
    let onTurn: (Int) -> Void
    let onPencil: () -> Void

    func makeUIView(context: Context) -> PageCanvasView {
        let v = PageCanvasView(page: page, pdfImage: pdfImage, pdfPage: pdfPage, loaded: load(), canWrite: canWrite, session: session)
        v.startZoom = startZoom
        update(v)
        return v
    }

    func updateUIView(_ v: PageCanvasView, context: Context) { update(v) }

    private func update(_ v: PageCanvasView) {
        v.onInk = onInk
        v.onTexts = onTexts
        v.onTurn = onTurn
        v.onPencil = onPencil
        v.setFingerWrites(fingerWrites)
        v.setPaper(page.paper)
        v.setTyping(isTyping)
    }

    static func dismantleUIView(_ v: PageCanvasView, coordinator: ()) { v.close() }
}

/// One page: paper or PDF, the PencilKit canvas over it, typed text on top. All three zoom together.
final class PageCanvasView: UIView, PKCanvasViewDelegate, PKToolPickerObserver, UIGestureRecognizerDelegate {
    let canvas = PKCanvasView()
    private let paper: PaperView
    private let texts: TextLayerView
    private let size: CGSize
    private let session: NotebookSession
    private let canDraw: Bool
    private var laidOut = CGSize.zero
    private var fitZoom: CGFloat = 1
    private var keyboard: CGFloat = 0
    /// The strokes the store knows. PencilKit also reports "changes" that are none, and reports late.
    private var reported: PKDrawing
    private(set) var isTyping = false
    private var fingerWrites = true
    var startZoom: CGFloat?
    var onInk: ((PKDrawing) -> Void)?
    var onTexts: (([PageText]) -> Void)? { didSet { texts.onChange = onTexts } }
    var onTurn: ((Int) -> Void)?
    var onPencil: (() -> Void)?

    init(page: NotebookPage, pdfImage: UIImage?, pdfPage: PDFPage?, loaded: InkStore.Loaded, canWrite: Bool, session: NotebookSession) {
        size = CGSize(width: page.width, height: page.height)
        paper = PaperView(size: size, style: page.paper, image: pdfImage, pdf: pdfPage)
        texts = TextLayerView(size: size, texts: page.texts, canEdit: canWrite)
        self.session = session
        if case let .drawing(d) = loaded {
            canDraw = canWrite
            reported = d
        } else {
            canDraw = false
            reported = PKDrawing()
        }
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        clipsToBounds = true

        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.drawing = reported
        canvas.drawingGestureRecognizer.isEnabled = canDraw
        addSubview(canvas)
        canvas.insertSubview(paper, at: 0)
        canvas.addSubview(texts)
        canvas.delegate = self
        session.page = self
        if canDraw {
            session.picker.addObserver(canvas)
            session.picker.addObserver(self)
            canvas.tool = session.picker.selectedTool
        }
        for (direction, step) in [(UISwipeGestureRecognizer.Direction.left, 1), (.right, -1)] {
            let g = PageSwipe(target: self, action: #selector(swiped(_:)))
            g.direction = direction
            g.step = step
            g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            g.delegate = self
            canvas.addGestureRecognizer(g)
        }
        let pencil = PencilSpotter(target: nil, action: nil)
        pencil.seen = { [weak self] in self?.onPencil?() }
        pencil.delegate = self
        canvas.addGestureRecognizer(pencil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        session.undoManager = canvas.undoManager
        showTools()
    }

    private func showTools() {
        guard canDraw, !isTyping, window != nil else { return }
        session.picker.setVisible(true, forFirstResponder: canvas)
        canvas.becomeFirstResponder()
    }

    func setTyping(_ on: Bool) {
        texts.isTyping = on
        guard on != isTyping else { return }
        isTyping = on
        canvas.drawingGestureRecognizer.isEnabled = canDraw && !on
        if on {
            canvas.resignFirstResponder()
        } else {
            texts.endEditing(true)
            showTools()
        }
    }

    var typingUndoManager: UndoManager? { isTyping ? texts.currentUndoManager : nil }

    func setPaper(_ style: PaperStyle) { paper.style = style }

    func setFingerWrites(_ on: Bool) {
        fingerWrites = on
        let policy: PKCanvasViewDrawingPolicy = on ? .anyInput : .pencilOnly
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
    }

    /// The page leaves the screen. PencilKit reports a stroke a moment after the pen lifts, so what it has not
    /// reported yet is handed over here, and so is a text still being typed.
    func close() {
        let lastInk = canDraw && canvas.drawing != reported ? canvas.drawing : nil
        let before = texts.current
        texts.onChange = nil
        texts.endEditing(true)
        let lastTexts = texts.current != before ? texts.current : nil
        if lastInk != nil || lastTexts != nil {
            let ink = onInk, words = onTexts
            // Not while SwiftUI is taking the page down.
            Task { @MainActor in
                if let lastInk { ink?(lastInk) }
                if let lastTexts { words?(lastTexts) }
            }
        }
        session.picker.setVisible(false, forFirstResponder: canvas)
        session.picker.removeObserver(canvas)
        session.picker.removeObserver(self)
        // Undo must not reach a page nobody sees any more.
        session.undoManager?.removeAllActions()
        canvas.delegate = nil
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Size and zoom

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 40, bounds.height > 40 else { return }
        guard bounds.size != laidOut else { return }
        let first = laidOut == .zero
        let atFit = abs(canvas.zoomScale - fitZoom) < 0.01
        // What is in the middle now stays there (page points).
        let centre = CGPoint(x: (canvas.contentOffset.x + laidOut.width / 2) / canvas.zoomScale, y: (canvas.contentOffset.y + laidOut.height / 2) / canvas.zoomScale)
        laidOut = bounds.size
        canvas.frame = bounds
        let margin: CGFloat = bounds.width > 600 ? 24 : 8
        let whole = min((bounds.width - 2 * margin) / size.width, (bounds.height - 2 * margin) / size.height)
        let wide = (bounds.width - 2 * margin) / size.width
        // The page fills the width, but on a wide iPad not so much that only a third of it shows.
        fitZoom = min(wide, max(1.45, whole))
        canvas.minimumZoomScale = min(whole, 1)
        canvas.maximumZoomScale = 5
        if first || atFit { canvas.zoomScale = first ? startZoom ?? fitZoom : fitZoom }
        follow()
        if first {
            canvas.contentOffset = CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top)
        } else {
            scroll(to: CGPoint(x: centre.x * canvas.zoomScale - bounds.width / 2, y: centre.y * canvas.zoomScale - bounds.height / 2))
        }
        sharpen()
    }

    private func scroll(to p: CGPoint, animated: Bool = false) {
        let i = canvas.contentInset
        let most = CGPoint(x: max(canvas.contentSize.width + i.right - bounds.width, -i.left), y: max(canvas.contentSize.height + i.bottom - bounds.height, -i.top))
        canvas.setContentOffset(CGPoint(x: min(max(p.x, -i.left), most.x), y: min(max(p.y, -i.top), most.y)), animated: animated)
    }

    /// Paper and typed text follow the canvas; the page sits in the middle while it is smaller than the screen.
    private func follow() {
        let z = canvas.zoomScale
        let content = CGSize(width: size.width * z, height: size.height * z)
        if abs(canvas.contentSize.width - content.width) > 0.5 || abs(canvas.contentSize.height - content.height) > 0.5 {
            canvas.contentSize = content
        }
        for v in [paper, texts] as [UIView] { v.transform = CGAffineTransform(scaleX: z, y: z); v.layer.position = .zero }
        let side = max((bounds.width - content.width) / 2, 0), top = max(min((bounds.height - content.height) / 2, 24), 12)
        canvas.contentInset = UIEdgeInsets(top: top, left: side, bottom: max(paletteHeight, keyboard) + 24, right: side)
    }

    /// Room below the page, so its last lines can be scrolled out from under the pen palette. The floating palette
    /// of the iPad covers no fixed frame and reports none: then about its height.
    private var paletteHeight: CGFloat {
        guard canDraw, !isTyping else { return 0 }
        let f = session.picker.frameObscured(in: self)
        return f.isNull || f.isEmpty ? 160 : max(bounds.maxY - f.minY, 0)
    }

    func toolPickerFramesObscuredDidChange(_ toolPicker: PKToolPicker) { if laidOut != .zero { follow() } }

    /// Paper, type and print redrawn for the current zoom once it rests.
    private func sharpen() {
        let z = canvas.zoomScale, screen = max(traitCollection.displayScale, 2)
        let scale = min(screen * max(z, 1), 5)
        paper.sharpen(scale)
        texts.sharpen(scale)
        let visible = CGRect(x: canvas.contentOffset.x / z, y: canvas.contentOffset.y / z, width: bounds.width / z, height: bounds.height / z)
        paper.showPrint(in: visible.intersection(CGRect(origin: .zero, size: size)), scale: screen * z)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { follow() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { sharpen() }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { sharpen() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { sharpen() } }

    /// The text being typed stays above the keyboard; the zoom stays as it is.
    @objc private func keyboardMoves(_ n: Notification) {
        guard window != nil, let end = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        keyboard = isTyping ? max(bounds.maxY - max(convert(end, from: nil).minY, 0), 0) : 0
        follow()
        guard keyboard > 0, let box = texts.activeFrame else { return }
        let z = canvas.zoomScale, bottom = box.maxY * z + 16, visible = bounds.height - keyboard
        if bottom > canvas.contentOffset.y + visible { scroll(to: CGPoint(x: canvas.contentOffset.x, y: bottom - visible), animated: true) }
    }

    // MARK: Ink

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard canDraw, canvasView.drawing != reported else { return }
        // A stroke entirely beside the paper would show here but be missing in the PDF.
        if let last = canvasView.drawing.strokes.last, canvasView.drawing.strokes.count > reported.strokes.count,
           !last.renderBounds.intersects(CGRect(origin: .zero, size: size)) {
            canvasView.drawing = reported
            return
        }
        reported = canvasView.drawing
        onInk?(reported)
    }

    // MARK: Turning pages with a finger

    @objc private func swiped(_ g: PageSwipe) {
        guard isTyping ? texts.activeFrame == nil : !fingerWrites, canvas.contentSize.width <= canvas.bounds.width + 1 else { return }
        onTurn?(g.step)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Notices the first touch of an Apple Pencil and otherwise stays out of the way.
private final class PencilSpotter: UIGestureRecognizer {
    var seen: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.contains(where: { $0.type == .pencil }) { seen?() }
        state = .failed
    }
}

private final class PageSwipe: UISwipeGestureRecognizer { var step = 0 }

/// The empty page: paper with squares, lines or dots, or the picture of a PDF page.
final class PaperView: UIView {
    var style: PaperStyle { didSet { if style != oldValue { setNeedsDisplay() } } }
    private let picture: UIImageView?
    private let pdf: PDFPage?
    /// The visible part of the PDF page, drawn sharp for the current zoom.
    private let print = UIImageView()

    init(size: CGSize, style: PaperStyle, image: UIImage?, pdf: PDFPage?) {
        self.style = style
        self.pdf = pdf
        picture = image.map(UIImageView.init(image:))
        super.init(frame: CGRect(origin: .zero, size: size))
        layer.anchorPoint = .zero
        layer.position = .zero
        backgroundColor = PaperView.color
        isUserInteractionEnabled = false
        contentMode = .redraw
        layer.borderColor = UIColor(white: 0, alpha: 0.12).cgColor
        layer.borderWidth = 0.5
        if let picture {
            picture.frame = bounds
            picture.contentMode = .scaleToFill
            addSubview(picture)
            print.contentMode = .scaleToFill
            print.isHidden = true
            addSubview(print)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static let color = UIColor(red: 1, green: 0.996, blue: 0.98, alpha: 1)

    func sharpen(_ scale: CGFloat) {
        guard picture == nil, abs(contentScaleFactor - scale) > 0.2 else { return }
        contentScaleFactor = scale
        setNeedsDisplay()
    }

    /// Zoomed in, a picture of the whole page goes soft: draws the part on the screen again, from the PDF itself.
    func showPrint(in visible: CGRect, scale: CGFloat) {
        guard picture != nil, let pdf, PageRenderer.drawsDirectly(pdf), scale > 3.1, !visible.isNull, visible.width > 1, visible.height > 1 else {
            print.isHidden = true
            return
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        print.image = UIGraphicsImageRenderer(size: visible.size, format: format).image { r in
            UIColor.white.setFill()
            r.fill(CGRect(origin: .zero, size: visible.size))
            r.cgContext.translateBy(x: -visible.minX, y: -visible.minY)
            PageRenderer.drawPDF(pdf, area: CGRect(origin: .zero, size: bounds.size), in: r.cgContext)
        }
        print.frame = visible
        print.isHidden = false
    }

    override func draw(_ rect: CGRect) {
        guard picture == nil, let c = UIGraphicsGetCurrentContext() else { return }
        PaperView.draw(style, size: bounds.size, in: c)
    }

    /// 5 mm squares and dots, 9 mm lines, like a German school notebook.
    static func draw(_ style: PaperStyle, size: CGSize, in c: CGContext) {
        let mm: CGFloat = 72 / 25.4
        let line = UIColor(red: 0.45, green: 0.58, blue: 0.74, alpha: 0.38)
        c.setStrokeColor(line.cgColor)
        c.setLineWidth(0.5)
        switch style {
        case .blank: return
        case .grid:
            for x in stride(from: 5 * mm, to: size.width, by: 5 * mm) { c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: 5 * mm, to: size.height, by: 5 * mm) { c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: size.width, y: y)) }
            c.strokePath()
        case .ruled:
            for y in stride(from: 27 * mm, to: size.height - 9 * mm, by: 9 * mm) { c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: size.width, y: y)) }
            c.strokePath()
        case .dots:
            c.setFillColor(line.withAlphaComponent(0.7).cgColor)
            for x in stride(from: 5 * mm, to: size.width, by: 5 * mm) {
                for y in stride(from: 5 * mm, to: size.height, by: 5 * mm) { c.fillEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)) }
            }
        }
    }
}

/// Typed text on a page. Tap an empty spot to write there, tap a text to change it, drag it to move it.
final class TextLayerView: UIView, UITextViewDelegate {
    var onChange: (([PageText]) -> Void)?
    var isTyping = false {
        didSet {
            guard isTyping != oldValue else { return }
            isUserInteractionEnabled = isTyping && canEdit
            boxes.forEach { $0.showsFrame = isTyping }
        }
    }
    private let canEdit: Bool
    private var boxes: [TextBox] = []
    private var scale: CGFloat = 2
    private var beforeMove: [PageText] = []
    private lazy var bar = TextBoxBar { [weak self] in self?.perform($0) }

    init(size: CGSize, texts: [PageText], canEdit: Bool) {
        self.canEdit = canEdit
        super.init(frame: CGRect(origin: .zero, size: size))
        layer.anchorPoint = .zero
        layer.position = .zero
        backgroundColor = .clear
        isUserInteractionEnabled = false
        texts.forEach { add($0) }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func sharpen(_ s: CGFloat) {
        scale = s
        boxes.forEach { $0.sharpen(s) }
    }

    @discardableResult
    private func add(_ t: PageText) -> TextBox {
        let b = TextBox(t, pageWidth: bounds.width)
        b.delegate = self
        b.showsFrame = isTyping
        b.sharpen(scale)
        b.drag.addTarget(self, action: #selector(moved(_:)))
        boxes.append(b)
        addSubview(b)
        return b
    }

    private var active: TextBox? { boxes.first { $0.isFirstResponder } }
    var activeFrame: CGRect? { active?.frame }
    var currentUndoManager: UndoManager? { active?.undoManager ?? undoManager }
    var current: [PageText] {
        boxes.map { b in var t = b.item; t.text = b.text; return t }.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Adding, moving, restyling and deleting a text can be taken back; typing inside it is the text view's own undo.
    private func rememberForUndo(_ before: [PageText]) {
        undoManager?.registerUndo(withTarget: self) { layer in
            MainActor.assumeIsolated {
                let now = layer.current
                layer.endEditing(true)
                layer.boxes.forEach { $0.removeFromSuperview() }
                layer.boxes = []
                before.forEach { layer.add($0) }
                layer.rememberForUndo(now)
                layer.report()
            }
        }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        if let hit = boxes.last(where: { $0.frame.insetBy(dx: -6, dy: -6).contains(p) }) { edit(hit); return }
        if let active { active.resignFirstResponder(); return }
        let style = boxes.last?.item
        let t = PageText(x: Double(min(p.x, bounds.width - 60)), y: Double(max(p.y - 12, 0)), size: style?.size ?? 15, color: style?.color ?? 0)
        edit(add(t))
    }

    private func edit(_ b: TextBox) {
        b.inputAccessoryView = bar
        b.isEditing = true
        b.becomeFirstResponder()
    }

    @objc private func moved(_ g: UIPanGestureRecognizer) {
        guard let b = g.view as? TextBox else { return }
        if g.state == .began { beforeMove = current }
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        b.item.x = min(max(b.item.x + d.x, 0), Double(bounds.width) - 30)
        b.item.y = min(max(b.item.y + d.y, 0), Double(bounds.height) - 20)
        b.fit()
        if g.state == .ended || g.state == .cancelled {
            rememberForUndo(beforeMove)
            report()
        }
    }

    private func perform(_ a: TextBoxBar.Action) {
        guard let b = active else { return }
        if case .done = a {} else { rememberForUndo(current) }
        switch a {
        case .smaller: b.item.step(by: -1)
        case .larger: b.item.step(by: 1)
        case .bold: b.item.bold.toggle()
        case let .color(i): b.item.color = i
        case .delete: b.text = ""; b.resignFirstResponder(); return
        case .done: b.resignFirstResponder(); return
        }
        b.applyStyle()
        report()
    }

    private func report() { onChange?(current) }

    func textViewDidChange(_ v: UITextView) {
        guard let b = v as? TextBox else { return }
        b.item.text = b.text
        b.fit()
        report()
    }

    func textViewDidEndEditing(_ v: UITextView) {
        guard let b = v as? TextBox else { return }
        b.item.text = b.text
        b.isEditing = false
        if b.item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            boxes.removeAll { $0 === b }
            b.removeFromSuperview()
        }
        report()
    }
}

final class TextBox: UITextView {
    var item: PageText
    private let pageWidth: CGFloat
    let drag = UIPanGestureRecognizer()
    /// While editing, a drag selects text; otherwise it moves the box and taps go to the page.
    var isEditing = false {
        didSet {
            isEditable = isEditing
            isSelectable = isEditing
            drag.isEnabled = !isEditing
        }
    }
    var showsFrame = false { didSet { layer.borderWidth = showsFrame ? 0.7 : 0 } }

    init(_ item: PageText, pageWidth: CGFloat) {
        self.item = item
        self.pageWidth = pageWidth
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        isScrollEnabled = false
        isEditable = false
        isSelectable = false
        addGestureRecognizer(drag)
        textContainerInset = UIEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        textContainer.lineFragmentPadding = 0
        layer.borderColor = UIColor(red: 0.18, green: 0.29, blue: 0.48, alpha: 0.45).cgColor
        layer.cornerRadius = 3
        text = item.text
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static let colors: [UIColor] = [UIColor(red: 0.12, green: 0.11, blue: 0.11, alpha: 1), UIColor(red: 0.13, green: 0.31, blue: 0.70, alpha: 1),
                                    UIColor(red: 0.74, green: 0.15, blue: 0.13, alpha: 1), UIColor(red: 0.16, green: 0.45, blue: 0.25, alpha: 1)]

    static func attributes(_ t: PageText) -> [NSAttributedString.Key: Any] {
        [.font: UIFont.systemFont(ofSize: t.size, weight: t.bold ? .bold : .regular), .foregroundColor: colors[min(max(t.color, 0), colors.count - 1)]]
    }

    func applyStyle() {
        let a = TextBox.attributes(item)
        font = a[.font] as? UIFont
        textColor = a[.foregroundColor] as? UIColor
        fit()
    }

    /// As wide as its text, up to the edge of the page, then it wraps.
    func fit() {
        let most = max(pageWidth - item.x - 6, 40)
        let s = sizeThatFits(CGSize(width: most, height: .greatestFiniteMagnitude))
        frame = CGRect(x: item.x, y: item.y, width: min(max(ceil(s.width) + 2, 44), most), height: ceil(s.height))
    }

    func sharpen(_ scale: CGFloat) {
        func set(_ v: UIView) { v.contentScaleFactor = scale; v.subviews.forEach(set) }
        set(self)
    }
}

/// Above the keyboard while a text on the page is edited.
private final class TextBoxBar: UIToolbar {
    enum Action { case smaller, larger, bold, color(Int), delete, done }

    init(_ run: @escaping (Action) -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        func item(_ symbol: String, _ label: String, _ a: Action) -> UIBarButtonItem {
            let i = UIBarButtonItem(primaryAction: UIAction(image: UIImage(systemName: symbol)) { _ in run(a) })
            i.accessibilityLabel = label
            return i
        }
        let names = ["Schwarz", "Blau", "Rot", "Grün"]
        let colors = UIBarButtonItem(image: UIImage(systemName: "paintpalette"), menu: UIMenu(children: names.enumerated().map { i, n in
            UIAction(title: n, image: UIImage(systemName: "circle.fill")?.withTintColor(TextBox.colors[i], renderingMode: .alwaysOriginal)) { _ in run(.color(i)) }
        }))
        colors.accessibilityLabel = "Farbe"
        let done = UIBarButtonItem(title: "Fertig", primaryAction: UIAction(title: "Fertig") { _ in run(.done) })
        items = [item("trash", "Text löschen", .delete), .flexibleSpace(), item("textformat.size.smaller", "Kleiner", .smaller),
                 item("textformat.size.larger", "Größer", .larger), item("bold", "Fett", .bold), colors, .flexibleSpace(), done]
        sizeToFit()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
