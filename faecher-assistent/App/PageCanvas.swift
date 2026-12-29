import PencilKit
import SwiftUI
import UIKit
import FaecherCore

/// What the pages of one open notebook share: Apple's tool palette (pens, marker, eraser, lasso, ruler) keeps the
/// chosen pen from page to page.
@MainActor
final class NotebookSession {
    let picker = PKToolPicker()
    weak var page: PageCanvasView?

    init() {
        // The paper stays light at night, so the ink must not flip its colours either.
        picker.colorUserInterfaceStyle = .light
        picker.overrideUserInterfaceStyle = .light
    }

    func undo() { page?.canvas.undoManager?.undo() }
    func redo() { page?.canvas.undoManager?.redo() }
}

struct PageCanvas: UIViewRepresentable {
    let page: NotebookPage
    let pdfImage: UIImage?
    let session: NotebookSession
    let load: () -> InkStore.Loaded
    var isTyping: Bool
    var canWrite: Bool
    /// Screenshot scene: opens zoomed in, to see that ink, paper and typed text stay together.
    var startZoom: CGFloat?
    let onInk: (PKDrawing) -> Void
    let onTexts: ([PageText]) -> Void
    let onTurn: (Int) -> Void

    func makeUIView(context: Context) -> PageCanvasView {
        let v = PageCanvasView(page: page, pdfImage: pdfImage, loaded: load(), canWrite: canWrite, session: session)
        v.startZoom = startZoom
        update(v)
        return v
    }

    func updateUIView(_ v: PageCanvasView, context: Context) { update(v) }

    private func update(_ v: PageCanvasView) {
        v.onInk = onInk
        v.onTexts = onTexts
        v.onTurn = onTurn
        v.setPaper(page.paper)
        v.setTyping(isTyping)
    }

    static func dismantleUIView(_ v: PageCanvasView, coordinator: ()) { v.close() }
}

/// One page: paper or PDF, the PencilKit canvas over it, typed text on top. All three zoom together.
final class PageCanvasView: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
    let canvas = PKCanvasView()
    private let paper: PaperView
    private let texts: TextLayerView
    private let size: CGSize
    private let session: NotebookSession
    private let canDraw: Bool
    private var fitted = CGSize.zero
    private var ready = false
    /// The strokes as loaded: PencilKit reports them once as a "change".
    private var untouched: PKDrawing?
    private(set) var isTyping = false
    var startZoom: CGFloat?
    var onInk: ((PKDrawing) -> Void)?
    var onTexts: (([PageText]) -> Void)? { didSet { texts.onChange = onTexts } }
    var onTurn: ((Int) -> Void)?

    init(page: NotebookPage, pdfImage: UIImage?, loaded: InkStore.Loaded, canWrite: Bool, session: NotebookSession) {
        size = CGSize(width: page.width, height: page.height)
        paper = PaperView(size: size, style: page.paper, image: pdfImage)
        texts = TextLayerView(size: size, texts: page.texts, canEdit: canWrite)
        self.session = session
        var drawable = canWrite
        if case .unreadable = loaded { drawable = false }
        canDraw = drawable
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light

        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        // iPad: Pencil writes, fingers scroll (the palette has Apple's switch for drawing with a finger).
        canvas.drawingPolicy = UIDevice.current.userInterfaceIdiom == .pad ? .default : .anyInput
        if case let .drawing(d) = loaded { canvas.drawing = d; untouched = d }
        canvas.drawingGestureRecognizer.isEnabled = canDraw
        addSubview(canvas)
        canvas.insertSubview(paper, at: 0)
        canvas.addSubview(texts)
        canvas.delegate = self
        session.page = self
        if canDraw {
            session.picker.addObserver(canvas)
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
        ready = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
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

    func setPaper(_ style: PaperStyle) { paper.style = style }

    func close() {
        texts.endEditing(true)
        session.picker.setVisible(false, forFirstResponder: canvas)
        session.picker.removeObserver(canvas)
        canvas.delegate = nil
    }

    // MARK: Size and zoom

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        guard bounds.width > 40, bounds.height > 40, bounds.size != fitted else { return }
        let first = fitted == .zero
        fitted = bounds.size
        let margin: CGFloat = bounds.width > 600 ? 24 : 8
        let whole = min((bounds.width - 2 * margin) / size.width, (bounds.height - 2 * margin) / size.height)
        let wide = (bounds.width - 2 * margin) / size.width
        canvas.minimumZoomScale = min(whole, 1)
        canvas.maximumZoomScale = 5
        // The page fills the width, but on a wide iPad not so much that only a third of it shows.
        canvas.zoomScale = startZoom ?? min(wide, max(1.45, whole))
        follow(sharp: true)
        if first { canvas.contentOffset = CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top) }
    }

    /// Paper and typed text follow the canvas; the page sits in the middle while it is smaller than the screen.
    private func follow(sharp: Bool) {
        let z = canvas.zoomScale
        let content = CGSize(width: size.width * z, height: size.height * z)
        if abs(canvas.contentSize.width - content.width) > 0.5 || abs(canvas.contentSize.height - content.height) > 0.5 {
            canvas.contentSize = content
        }
        for v in [paper, texts] as [UIView] { v.transform = CGAffineTransform(scaleX: z, y: z); v.layer.position = .zero }
        // Room below for the tool palette.
        let side = max((canvas.bounds.width - content.width) / 2, 0), top = max(min((canvas.bounds.height - content.height) / 2, 24), 12)
        canvas.contentInset = UIEdgeInsets(top: top, left: side, bottom: 110, right: side)
        if sharp {
            let scale = min(max(traitCollection.displayScale, 2) * max(z, 1), 5)
            paper.sharpen(scale)
            texts.sharpen(scale)
        }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { follow(sharp: false) }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { follow(sharp: true) }

    // MARK: Ink

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard ready, canDraw else { return }
        if let untouched, canvasView.drawing == untouched { return }
        untouched = nil
        onInk?(canvasView.drawing)
    }

    // MARK: Turning pages with a finger

    private var fingerDraws: Bool { canvas.drawingPolicy == .anyInput || !UIPencilInteraction.prefersPencilOnlyDrawing && canvas.drawingPolicy == .default }

    @objc private func swiped(_ g: PageSwipe) {
        guard isTyping || !fingerDraws, canvas.contentSize.width <= canvas.bounds.width + 1 else { return }
        onTurn?(g.step)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private final class PageSwipe: UISwipeGestureRecognizer { var step = 0 }

/// The empty page: paper with squares, lines or dots, or the picture of a PDF page.
final class PaperView: UIView {
    var style: PaperStyle { didSet { if style != oldValue { setNeedsDisplay() } } }
    private let picture: UIImageView?

    init(size: CGSize, style: PaperStyle, image: UIImage?) {
        self.style = style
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
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static let color = UIColor(red: 1, green: 0.996, blue: 0.98, alpha: 1)

    func sharpen(_ scale: CGFloat) {
        guard picture == nil, abs(contentScaleFactor - scale) > 0.2 else { return }
        contentScaleFactor = scale
        setNeedsDisplay()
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
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        b.item.x = min(max(b.item.x + d.x, 0), Double(bounds.width) - 30)
        b.item.y = min(max(b.item.y + d.y, 0), Double(bounds.height) - 20)
        b.fit()
        if g.state == .ended || g.state == .cancelled { report() }
    }

    private func perform(_ a: TextBoxBar.Action) {
        guard let b = active else { return }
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

    private func report() { onChange?(boxes.map(\.item).filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }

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
        items = [item("textformat.size.smaller", "Kleiner", .smaller), item("textformat.size.larger", "Größer", .larger),
                 item("bold", "Fett", .bold), colors, .flexibleSpace(), item("trash", "Text löschen", .delete), done]
        sizeToFit()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
