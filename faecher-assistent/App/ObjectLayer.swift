import UIKit
import FaecherCore

/// What can be moved on a page: typed text and pictures. Lies above the ink and is awake only while "Text und Bilder"
/// is on. Tap an empty spot to write there, tap a text to change it, drag it to move it; tap a picture to move it,
/// pull its corner, turn or delete it. The pictures themselves lie below the ink (`SheetView`), here is only a frame.
final class ObjectLayerView: UIView, UITextViewDelegate, UIEditMenuInteractionDelegate {
    struct Content: Equatable { var texts: [PageText]; var pictures: [PagePicture] }

    var onTexts: (([PageText]) -> Void)?
    /// Pictures moved, turned, added or deleted. `done` false: still under the finger.
    var onPictures: (([PagePicture], _ done: Bool) -> Void)?
    /// Something on another page is being edited: then a tap only ends that. Returns whether it was so.
    var endOthers: (() -> Bool)?
    /// No text is being typed any more.
    var onIdle: (() -> Void)?
    /// Something was changed that can be taken back. The history belongs to the notebook, not to this view: that comes
    /// and goes with scrolling.
    var onUndoable: ((_ before: Content) -> Void)?
    var isTyping = false {
        didSet {
            guard isTyping != oldValue else { return }
            isUserInteractionEnabled = isTyping && canEdit
            boxes.forEach { $0.showsFrame = isTyping }
            if !isTyping { select(nil) }
        }
    }
    private let page: NotebookPage
    private let canEdit: Bool
    private var boxes: [TextBox] = []
    private var pictures: [PagePicture]
    private var scale: CGFloat = 2
    private var zoom: CGFloat = 1
    private var beforeMove: Content?
    /// How it was before the text that is being typed now.
    private var beforeTyping: Content?
    private lazy var bar = TextBoxBar { [weak self] in self?.perform($0) }
    private lazy var frameView = PictureFrame(self, move: #selector(pictureMoved(_:)), resize: #selector(pictureResized(_:)))
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    private var tappedAt = CGPoint.zero

    init(page: NotebookPage, frame: CGRect, canEdit: Bool) {
        self.page = page
        self.canEdit = canEdit
        pictures = page.pictures
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        page.texts.forEach { add($0) }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        addInteraction(menu)
        accessibilityContainerType = .semanticGroup
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `scale`: pixels per point for sharp type. `zoom`: the handles keep their size on the screen.
    func sharpen(_ s: CGFloat, zoom z: CGFloat) {
        scale = s
        zoom = z
        boxes.forEach { $0.sharpen(s) }
        frameView.zoom = z
    }

    // MARK: Content

    private var active: TextBox? { boxes.first { $0.isFirstResponder } }
    var activeFrame: CGRect? { active.map { convert($0.frame, to: superview) } }
    var isBusy: Bool { active != nil || frameView.id != nil }
    var typingUndoManager: UndoManager? { active?.undoManager }
    var content: Content {
        Content(texts: boxes.map { b in var t = b.item; t.text = b.text; return t }.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                pictures: pictures)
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

    /// While a text is being typed the text view has its own undo; when it is done, the whole text counts as one step.
    private func rememberForUndo(_ before: Content) { onUndoable?(before) }

    /// Puts everything back as it was, for the notebook's undo and redo.
    func restore(_ before: Content) {
        beforeTyping = nil
        endEditing(true)
        select(nil)
        boxes.forEach { $0.removeFromSuperview() }
        boxes = []
        before.texts.forEach { add($0) }
        pictures = before.pictures
        report()
        onPictures?(pictures, true)
    }

    private func report() { onTexts?(content.texts) }

    /// Ends whatever is being edited here. Returns whether there was anything.
    @discardableResult
    func endActivity() -> Bool {
        let busy = isBusy
        active?.resignFirstResponder()
        select(nil)
        return busy
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        if let hit = boxes.last(where: { $0.frame.insetBy(dx: -6, dy: -6).contains(p) }) {
            select(nil)
            _ = endOthers?()
            edit(hit)
            return
        }
        if let hit = pictures.last(where: { PictureFrame.area($0).contains(p) }) {
            active?.resignFirstResponder()
            _ = endOthers?()
            tappedAt = p
            select(hit.id)
            showMenu()
            return
        }
        if endOthers?() == true || endActivity() { return }
        addText(at: p)
    }

    private func addText(at p: CGPoint) {
        let style = boxes.last?.item
        let t = PageText(x: Double(min(p.x, bounds.width - 60)), y: Double(max(p.y - 12, 0)), size: style?.size ?? 15, color: style?.color ?? 0)
        beforeTyping = content
        edit(add(t))
    }

    // MARK: Text

    private func edit(_ b: TextBox) {
        if beforeTyping == nil { beforeTyping = content }
        b.inputAccessoryView = bar
        b.isEditing = true
        b.becomeFirstResponder()
    }

    @objc private func moved(_ g: UIPanGestureRecognizer) {
        guard let b = g.view as? TextBox else { return }
        if g.state == .began { beforeMove = content }
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        b.item.x = min(max(b.item.x + d.x, 0), Double(bounds.width) - 30)
        b.item.y = min(max(b.item.y + d.y, 0), Double(bounds.height) - 20)
        b.fit()
        if g.state == .ended || g.state == .cancelled {
            if let beforeMove { rememberForUndo(beforeMove) }
            report()
        }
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
        if let before = beforeTyping, before != content { rememberForUndo(before) }
        beforeTyping = nil
        report()
        Task { [weak self] in self?.onIdle?() }
    }

    // MARK: Pictures

    /// A new picture, selected so it can be put in place at once.
    func add(_ new: PagePicture) {
        endActivity()
        rememberForUndo(content)
        // Several at once would lie exactly on top of each other.
        var p = new
        while pictures.contains(where: { abs($0.x - p.x) < 6 && abs($0.y - p.y) < 6 }) { p.move(dx: 22, dy: 22, page: page) }
        pictures.append(p)
        onPictures?(pictures, true)
        select(p.id)
    }

    private func select(_ id: UUID?) {
        guard let id, let p = pictures.first(where: { $0.id == id }) else {
            guard frameView.id != nil else { return }
            menu.dismissMenu()
            frameView.id = nil
            frameView.removeFromSuperview()
            return
        }
        frameView.id = id
        onIdle?()
        frameView.zoom = zoom
        frameView.frame = PictureFrame.area(p)
        if frameView.superview == nil { addSubview(frameView) }
        bringSubviewToFront(frameView)
    }

    private func change(_ g: UIPanGestureRecognizer, _ edit: (inout PagePicture, CGPoint) -> Void) {
        guard let i = pictures.firstIndex(where: { $0.id == frameView.id }) else { return }
        if g.state == .began {
            beforeMove = content
            menu.dismissMenu()
        }
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        edit(&pictures[i], d)
        frameView.frame = PictureFrame.area(pictures[i])
        let done = g.state == .ended || g.state == .cancelled
        if done, let beforeMove { rememberForUndo(beforeMove) }
        onPictures?(pictures, done)
    }

    @objc private func pictureMoved(_ g: UIPanGestureRecognizer) {
        change(g) { p, d in p.move(dx: d.x, dy: d.y, page: page) }
    }

    /// The lower right corner follows the finger, the proportions stay.
    @objc private func pictureResized(_ g: UIPanGestureRecognizer) {
        change(g) { p, d in
            let grow = (d.x + d.y * p.width / max(p.height, 1)) / 2
            p.resize(toWidth: p.width + grow, page: page)
        }
    }

    private func showMenu() {
        guard frameView.id != nil else { return }
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: frameView.frame.midX, y: max(frameView.frame.minY, 0))))
    }

    private func withSelected(_ edit: (Int) -> Void) {
        guard let i = pictures.firstIndex(where: { $0.id == frameView.id }) else { return }
        rememberForUndo(content)
        edit(i)
        onPictures?(pictures, true)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard frameView.id != nil else { return nil }
        let at = tappedAt
        return UIMenu(children: [
            UIAction(title: "Drehen", image: UIImage(systemName: "rotate.right")) { [weak self] _ in
                guard let self else { return }
                withSelected { self.pictures[$0].turn(); self.pictures[$0].text = nil }
                select(frameView.id)
                Task { self.showMenu() }
            },
            UIAction(title: "Text darauf", image: UIImage(systemName: "character.textbox")) { [weak self] _ in
                self?.select(nil)
                self?.addText(at: at)
            },
            UIAction(title: "Löschen", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                withSelected { self.pictures.remove(at: $0) }
                select(nil)
            },
        ])
    }
}

/// Around the chosen picture: drag inside to move it, the corner to make it bigger or smaller.
private final class PictureFrame: UIView {
    var id: UUID?
    var zoom: CGFloat = 1 { didSet { setNeedsLayout() } }
    private let handle = UIView()
    private static let blue = UIColor(red: 0.18, green: 0.29, blue: 0.48, alpha: 1)

    static func area(_ p: PagePicture) -> CGRect { CGRect(x: p.x, y: p.y, width: p.width, height: p.height) }

    init(_ target: Any, move: Selector, resize: Selector) {
        super.init(frame: .zero)
        layer.borderColor = PictureFrame.blue.cgColor
        isAccessibilityElement = true
        accessibilityLabel = "Bild"
        accessibilityIdentifier = "bildrahmen"
        handle.backgroundColor = .white
        handle.layer.borderColor = PictureFrame.blue.cgColor
        addSubview(handle)
        addGestureRecognizer(UIPanGestureRecognizer(target: target, action: move))
        handle.addGestureRecognizer(UIPanGestureRecognizer(target: target, action: resize))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let z = max(zoom, 0.1), side = 18 / z
        layer.borderWidth = 1.5 / z
        handle.frame = CGRect(x: bounds.maxX - side / 2, y: bounds.maxY - side / 2, width: side, height: side)
        handle.layer.cornerRadius = side / 2
        handle.layer.borderWidth = 2 / z
    }

    /// The corner is small to see, but not to hit.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if handle.frame.insetBy(dx: -16 / zoom, dy: -16 / zoom).contains(point) { return handle }
        return super.hitTest(point, with: event)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point) || handle.frame.insetBy(dx: -16 / zoom, dy: -16 / zoom).contains(point)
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
