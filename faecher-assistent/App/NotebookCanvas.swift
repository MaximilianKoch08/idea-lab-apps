import PencilKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import UniformTypeIdentifiers
import FaecherCore

/// The way from the buttons around an open notebook to its canvas.
@MainActor
final class NotebookSession {
    weak var view: NotebookCanvasView?

    func undo() { view?.activeUndoManager?.undo() }
    func redo() { view?.activeUndoManager?.redo() }
    /// Everything drawn so far reaches the store. Before pages are added, copied or deleted.
    func flush() { view?.flush() }
    func show(_ page: UUID) { view?.show(page, animated: true) }
}

/// What the canvas tells the notebook.
struct NotebookEvents {
    var ink: (PKDrawing, _ page: UUID) -> Void = { _, _ in }
    var texts: ([PageText], _ page: UUID) -> Void = { _, _ in }
    var pictures: ([PagePicture], _ page: UUID) -> Void = { _, _ in }
    /// Another page is the one mostly visible.
    var current: (UUID) -> Void = { _ in }
    var addPage: () -> Void = {}
    var pencil: () -> Void = {}
    /// Squeezed or double-tapped for the colours.
    var options: () -> Void = {}
    /// Whether there is something to take back, and to bring back.
    var history: (Bool, Bool) -> Void = { _, _ in }
    var dropped: (Data, _ page: UUID, _ at: CGPoint) -> Void = { _, _, _ in }
}

struct NotebookCanvas: UIViewRepresentable {
    let noteID: UUID
    let pages: [NotebookPage]
    let ink: InkStore
    let session: NotebookSession
    let start: UUID?
    var isTyping: Bool
    var canWrite: Bool
    /// A finger writes (iPhone, iPad without a Pencil) or scrolls.
    var fingerWrites: Bool
    let pen: PenCase
    let hasRuler: Bool
    /// Screenshot scene: opens zoomed in, to see that ink, paper and typed text stay together.
    var startZoom: CGFloat?
    let events: NotebookEvents

    func makeUIView(context: Context) -> NotebookCanvasView {
        let v = NotebookCanvasView(noteID: noteID, pages: pages, ink: ink, canWrite: canWrite, start: start)
        v.startZoom = startZoom
        session.view = v
        update(v)
        return v
    }

    func updateUIView(_ v: NotebookCanvasView, context: Context) { update(v) }

    private func update(_ v: NotebookCanvasView) {
        v.events = events
        v.setPages(pages)
        v.setFingerWrites(fingerWrites)
        v.setPen(pen, ruler: hasRuler)
        v.setTyping(isTyping)
    }

    static func dismantleUIView(_ v: NotebookCanvasView, coordinator: ()) { v.close() }
}

/// A whole notebook as one long sheet: one PencilKit canvas, which is also what scrolls and zooms. Below its ink lie
/// the pages (`SheetView`), above it typed text and picture frames (`ObjectLayerView`); both exist only around the
/// visible part. The strokes go to the store page by page.
final class NotebookCanvasView: UIView, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate, UIDropInteractionDelegate {
    let canvas = PKCanvasView()
    var events = NotebookEvents()
    var startZoom: CGFloat?
    private(set) var pages: [NotebookPage]
    private(set) var stack: PageStack
    private let noteID: UUID
    private let ink: InkStore
    private let canWrite: Bool
    private let under = UIView()
    private let over = UIView()
    private let addButton = UIButton(type: .system)
    private let ownUndo = UndoManager()

    private var sheets: [UUID: SheetView] = [:]
    private var layers: [UUID: ObjectLayerView] = [:]
    private var laidOut = CGSize.zero
    private var fitZoom: CGFloat = 1
    private var keyboard: CGFloat = 0
    private(set) var isTyping = false
    private var fingerWrites = false
    private(set) var current: UUID?
    /// Scrolling there on its own: pages flying past are not "the current page".
    private var target: UUID?
    private var isPulled = false

    // Ink. The canvas holds the strokes of `live` pages; what it held when the store last heard of it is `reported`.
    private(set) var live: Set<UUID> = []
    private var unreadable: Set<UUID> = []
    private var reported = PKDrawing()
    private var strokeCount = 0 { didSet { canvas.accessibilityValue = "\(strokeCount) Striche" } }
    private var newestStroke = Date.distantPast
    /// Strokes of a page that is not live, from before something was written on it.
    private var unseen: [UUID: PKDrawing] = [:]
    private var settling: Task<Void, Never>?
    private var isDrawing = false
    private var penLifted = Date.distantPast
    private var swapping: Task<Void, Never>?
    private var inkIsNew = false
    /// This many strokes at once keep the canvas quick; a normal notebook has fewer altogether.
    private let budget: Int

    init(noteID: UUID, pages: [NotebookPage], ink: InkStore, canWrite: Bool, start: UUID? = nil, budget: Int = 12_000) {
        self.noteID = noteID
        self.pages = pages
        self.ink = ink
        self.canWrite = canWrite
        self.budget = budget
        stack = PageStack(pages)
        current = pages.first { $0.id == start }?.id ?? pages.first?.id
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        clipsToBounds = true

        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.accessibilityIdentifier = "heftseiten"
        addSubview(canvas)
        for v in [under, over] {
            v.layer.anchorPoint = .zero
            v.layer.position = .zero
        }
        over.isUserInteractionEnabled = false
        canvas.insertSubview(under, at: 0)
        canvas.addSubview(over)
        canvas.drawingGestureRecognizer.isEnabled = canWrite
        applyPolicy()
        fillCanvas()
        canvas.delegate = self
        if canWrite {
            let pencil = UIPencilInteraction()
            pencil.delegate = self
            addInteraction(pencil)
            addInteraction(UIDropInteraction(delegate: self))
        }
        var look = UIButton.Configuration.tinted()
        look.title = "Neue Seite"
        look.image = UIImage(systemName: "plus")
        look.imagePadding = 6
        look.cornerStyle = .capsule
        addButton.configuration = look
        addButton.isHidden = !canWrite
        addButton.addAction(UIAction { [weak self] _ in self?.events.addPage() }, for: .touchUpInside)
        addSubview(addButton)

        let touch = TouchSpotter(target: nil, action: nil)
        touch.seen = { [weak self] in self?.touched(withPencil: $0) }
        touch.delegate = self
        canvas.addGestureRecognizer(touch)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        for name in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: name, object: ownUndo)
        }
    }

    /// A moment later: the undo manager is still busy when it says so.
    @objc private func historyChanged() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            events.history(ownUndo.canUndo, ownUndo.canRedo)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// PencilKit speaks only about its strokes and hides what lies on them from VoiceOver.
    override var accessibilityElements: [Any]? {
        get {
            let here = pages.compactMap { layers[$0.id] }
            return [canvas] + here + (addButton.isHidden ? [] : [addButton])
        }
        set {}
    }

    /// ⌘Z and ⇧⌘Z for this notebook, also while a picture is being moved and nothing else has the keyboard.
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? {
        [("Rückgängig", UIKeyModifierFlags.command, #selector(undoLast)), ("Wiederholen", [.command, .shift], #selector(redoLast))].map { title, keys, action in
            let c = UIKeyCommand(title: title, action: action, input: "z", modifierFlags: keys)
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
    }
    @objc private func undoLast() { activeUndoManager?.undo() }
    @objc private func redoLast() { activeUndoManager?.redo() }

    /// Its own history, so "undo" in one notebook never changes the one beside it.
    override var undoManager: UndoManager? { ownUndo }
    var activeUndoManager: UndoManager? { layers.values.lazy.compactMap(\.typingUndoManager).first ?? ownUndo }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { takeKeys() }
    }

    /// iPhone: without the finger nobody writes there.
    private var isReading: Bool { !fingerWrites && UIDevice.current.userInterfaceIdiom == .phone }

    /// The canvas hears ⌘Z and shows "Einsetzen" for the lasso.
    private func takeKeys() {
        guard canWrite, !isTyping, window != nil else { return }
        if isReading { canvas.resignFirstResponder() } else { canvas.becomeFirstResponder() }
    }

    private var pen: PenCase?

    func setPen(_ p: PenCase, ruler: Bool) {
        if canvas.isRulerActive != ruler { canvas.isRulerActive = ruler }
        guard p != pen else { return }
        pen = p
        canvas.tool = p.pencilKitTool
    }

    // MARK: Apple Pencil: double tap and squeeze, as chosen in the system's settings

    private static var lastGesture = Date.distantPast

    private func act(_ action: UIPencilPreferredAction) {
        // Two notebooks side by side both hear of it, but it is one pen.
        guard canWrite, !isTyping, Date().timeIntervalSince(Self.lastGesture) > 0.25 else { return }
        Self.lastGesture = Date()
        switch action {
        case .switchEraser: Pens.shared.kit.switchEraser()
        case .switchPrevious: Pens.shared.kit.switchPrevious()
        case .ignore: break
        default:
            if #available(iOS 17.5, *), action == .runSystemShortcut { return }
            events.options()
        }
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { act(UIPencilInteraction.preferredTapAction) }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { act(UIPencilInteraction.preferredSqueezeAction) }
    }

    private func touched(withPencil pencil: Bool) {
        if pencil { events.pencil() }
        // Two notebooks side by side: the one touched last has the keys. A keyboard for the assistant goes away.
        if canWrite, !isTyping, !isReading, !canvas.isFirstResponder { canvas.becomeFirstResponder() }
    }

    func setTyping(_ on: Bool) {
        guard on != isTyping else { return }
        isTyping = on
        over.isUserInteractionEnabled = on
        layers.values.forEach { $0.isTyping = on }
        canvas.drawingGestureRecognizer.isEnabled = canWrite && !on
        applyPolicy()
        if on {
            canvas.resignFirstResponder()
            becomeFirstResponder()
        } else {
            over.endEditing(true)
            takeKeys()
        }
        if laidOut != .zero { follow() }
    }

    func setFingerWrites(_ on: Bool) {
        guard on != fingerWrites else { return }
        fingerWrites = on
        applyPolicy()
        takeKeys()
        if laidOut != .zero { follow() }
    }

    /// While typing nobody draws, so one finger scrolls.
    private func applyPolicy() {
        let policy: PKCanvasViewDrawingPolicy = fingerWrites && !isTyping ? .anyInput : .pencilOnly
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
    }

    /// The notebook leaves the screen. What the store has not heard yet is handed over, but not while SwiftUI is
    /// taking the view down.
    func close() {
        settling?.cancel()
        swapping?.cancel()
        let last = canWrite ? unreportedPages() : []
        let before = layers.mapValues(\.content.texts)
        let send = events
        events = NotebookEvents()
        layers.values.forEach { $0.endActivity() }
        let texts = layers.mapValues(\.content.texts).filter { before[$0.key] != $0.value }
        let user = ObjectIdentifier(self), ink = self.ink
        Task { @MainActor in
            for (page, drawing) in last { send.ink(drawing, page) }
            for (page, t) in texts { send.texts(t, page) }
            ink.release(user)
        }
        ownUndo.removeAllActions()
        canvas.delegate = nil
        sheets.values.forEach { $0.discard() }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Pages

    func setPages(_ new: [NotebookPage]) {
        guard new != pages else { return }
        let old = pages
        pages = new
        if new.count == old.count, zip(new, old).allSatisfy({ $0.id == $1.id }) {
            for (p, o) in zip(new, old) where p.paper != o.paper { sheets[p.id]?.setPaper(p.paper) }
            return
        }
        // "Neue Seite" sits below the last page: nothing that is there moves.
        let grows = new.count > old.count && zip(old, new).allSatisfy { $0.id == $1.id }
        let left = grows ? [] : unreportedPages(with: old)
        stack = PageStack(new)
        let ids = Set(new.map(\.id))
        for id in sheets.keys where !ids.contains(id) { sheets.removeValue(forKey: id)?.discard() }
        for id in layers.keys where !ids.contains(id) { layers.removeValue(forKey: id)?.removeFromSuperview() }
        for (p, f) in zip(new, stack.frames) {
            sheets[p.id]?.frame = f
            layers[p.id]?.frame = f
        }
        if !left.isEmpty {
            // Normally `flush` was called before the change; this is for the stroke in between.
            let send = events
            for (page, drawing) in left where ids.contains(page) { ink.set(drawing, page: page, note: noteID) }
            Task { @MainActor in for (page, drawing) in left where ids.contains(page) { send.ink(drawing, page) } }
        }
        if grows {
            live.formUnion(new[old.count...].filter { ink.weight(page: $0.id, note: noteID) == 0 }.map(\.id))
        } else {
            if current.map(ids.contains) != true {
                let was = old.firstIndex { $0.id == current } ?? 0
                current = new.indices.contains(was) ? new[was].id : new.last?.id
            }
            fillCanvas()
        }
        guard laidOut != .zero else { return }
        follow()
        showSheets()
        if !grows { showLiveInk() }
    }

    private func index(_ id: UUID?) -> Int? { pages.firstIndex { $0.id == id } }

    func show(_ page: UUID, animated: Bool) {
        guard let i = index(page) else { return }
        if current != page { current = page; events.current(page) }
        guard laidOut != .zero else { return }
        let y = stack.frames[i].minY * canvas.zoomScale - canvas.contentInset.top
        // Far away: don't race past fifty pages.
        let near = abs(y - canvas.contentOffset.y) < 4 * bounds.height
        target = animated && near && abs(y - canvas.contentOffset.y) > 1 ? page : nil
        scroll(to: CGPoint(x: canvas.contentOffset.x, y: y), animated: animated && near)
        if !(animated && near) { rest() }
    }

    /// A picture on the page that is open, or at a place of it. The file is already stored under `id`.
    func addPicture(_ id: UUID, pixels: CGSize, page: UUID? = nil, at point: CGPoint? = nil) {
        setTyping(true)
        guard let i = index(page ?? current) else { return }
        let middle = point?.y ?? visible.intersection(stack.frames[i]).midY - stack.frames[i].minY
        var p = PagePicture.placed(pixelWidth: pixels.width, pixelHeight: pixels.height, on: pages[i], around: middle.isFinite ? middle : pages[i].height / 2)
        p.id = id
        if let x = point?.x { p.move(dx: x - (p.x + p.width / 2), dy: 0, page: pages[i]) }
        layer(for: i).add(p)
    }

    // MARK: Size, zoom, scrolling

    /// The part on the screen, in points of the long sheet.
    private var visible: CGRect {
        let z = canvas.zoomScale
        return CGRect(x: canvas.contentOffset.x / z, y: canvas.contentOffset.y / z, width: bounds.width / z, height: bounds.height / z)
    }
    private var screenScale: CGFloat { max(traitCollection.displayScale, 2) }
    /// Pixels per point of PDF pages as they are first shown: exactly sharp at the usual zoom.
    private var printScale: CGFloat { min((screenScale * fitZoom * 10).rounded(.up) / 10, 3) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 40, bounds.height > 40, bounds.size != laidOut else { return }
        let first = laidOut == .zero
        // Setting up scrolls to and fro, which must not count as leaving the page to start with.
        if first { target = current }
        let atFit = abs(canvas.zoomScale - fitZoom) < 0.01
        // What is in the middle now stays there.
        let centre = CGPoint(x: (canvas.contentOffset.x + laidOut.width / 2) / canvas.zoomScale, y: (canvas.contentOffset.y + laidOut.height / 2) / canvas.zoomScale)
        laidOut = bounds.size
        canvas.frame = bounds
        // Otherwise PencilKit's own first layout puts the content back to the top afterwards.
        canvas.layoutIfNeeded()
        let margin: CGFloat = bounds.width > 600 ? 24 : 8
        let tallest = stack.frames.map(\.height).max() ?? 842
        let whole = min((bounds.width - 2 * margin) / stack.size.width, (bounds.height - 2 * margin) / tallest)
        let wide = (bounds.width - 2 * margin) / stack.size.width
        // The page fills the width, but on a wide iPad not so much that only a third of it shows.
        fitZoom = min(wide, max(1.45, whole))
        canvas.minimumZoomScale = min(whole, 1)
        canvas.maximumZoomScale = 5
        if first || atFit { canvas.zoomScale = first ? startZoom ?? fitZoom : fitZoom }
        follow()
        if first {
            start()
        } else {
            scroll(to: CGPoint(x: centre.x * canvas.zoomScale - bounds.width / 2, y: centre.y * canvas.zoomScale - bounds.height / 2))
        }
        showSheets()
        rest()
    }

    /// Opens at the page that was asked for, and stays there while PencilKit is still setting itself up.
    private func start() {
        let i = index(current) ?? 0
        guard stack.frames.indices.contains(i) else { return }
        let id = pages[i].id
        target = id
        let go = { [weak self] in
            guard let self else { return }
            follow()
            scroll(to: CGPoint(x: canvas.contentOffset.x, y: stack.frames[i].minY * canvas.zoomScale - canvas.contentInset.top))
        }
        go()
        Task { @MainActor [weak self] in
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, target == id, !canvas.isDragging, !canvas.isZooming, pages.indices.contains(i), pages[i].id == id else { return }
                go()
            }
            self?.target = nil
            self?.rest()
        }
    }

    private func scroll(to p: CGPoint, animated: Bool = false) {
        let i = canvas.contentInset
        let most = CGPoint(x: max(canvas.contentSize.width + i.right - bounds.width, -i.left), y: max(canvas.contentSize.height + i.bottom - bounds.height, -i.top))
        canvas.setContentOffset(CGPoint(x: min(max(p.x, -i.left), most.x), y: min(max(p.y, -i.top), most.y)), animated: animated)
    }

    /// Pages and typed text follow the canvas, which only zooms its own ink.
    private func follow() {
        let z = canvas.zoomScale
        let content = CGSize(width: stack.size.width * z, height: stack.size.height * z)
        if abs(canvas.contentSize.width - content.width) > 0.5 || abs(canvas.contentSize.height - content.height) > 0.5 {
            canvas.contentSize = content
        }
        for v in [under, over] {
            v.bounds = CGRect(origin: .zero, size: stack.size)
            v.transform = CGAffineTransform(scaleX: z, y: z)
            v.layer.position = .zero
        }
        let side = max((bounds.width - content.width) / 2, 0)
        let below = keyboard + (canWrite ? 84 : 24)
        let insets = UIEdgeInsets(top: 12, left: side, bottom: below, right: side)
        if canvas.contentInset != insets { canvas.contentInset = insets }
        placeButton()
    }

    private func placeButton() {
        let size = addButton.intrinsicContentSize
        addButton.frame = CGRect(x: (bounds.width - size.width) / 2, y: canvas.contentSize.height - canvas.contentOffset.y + 20, width: size.width, height: max(size.height, 40))
    }

    /// Pages appear a screen before they are reached and go when they are two away.
    private func showSheets() {
        let area = visible
        let near = stack.indices(in: area.insetBy(dx: 0, dy: -area.height * 0.8))
        let kept = stack.indices(in: area.insetBy(dx: 0, dy: -area.height * 1.8))
        let keepIDs = Set(kept.map { pages[$0].id })
        for id in sheets.keys where !keepIDs.contains(id) { sheets.removeValue(forKey: id)?.discard() }
        for (id, l) in layers where !keepIDs.contains(id) && !l.isBusy {
            l.removeFromSuperview()
            layers[id] = nil
        }
        for i in near {
            if sheets[pages[i].id] == nil { addSheet(i) }
            _ = layer(for: i)
        }
    }

    private func addSheet(_ i: Int) {
        let p = pages[i]
        let s = SheetView(page: p, frame: stack.frames[i], note: noteID, ink: ink, scale: printScale)
        sheets[p.id] = s
        under.addSubview(s)
        if unreadable.contains(p.id) { s.showUnreadable() }
        if !live.contains(p.id), ink.weight(page: p.id, note: noteID) > 0 { s.startShowingInk(scale: min(screenScale * canvas.zoomScale, 3)) }
    }

    private func layer(for i: Int) -> ObjectLayerView {
        let id = pages[i].id
        if let l = layers[id] { return l }
        let l = ObjectLayerView(page: pages[i], frame: stack.frames[i], canEdit: canWrite)
        l.isTyping = isTyping
        l.sharpen(typeScale, zoom: canvas.zoomScale)
        l.onTexts = { [weak self] t in
            guard let self, let k = index(id) else { return }
            pages[k].texts = t
            events.texts(t, id)
        }
        l.onPictures = { [weak self] pictures, done in
            guard let self, let k = index(id) else { return }
            var new = pictures
            // What was read in a picture meanwhile is only known here.
            for (j, p) in new.enumerated() where p.text == nil {
                if let old = pages[k].pictures.first(where: { $0.id == p.id && $0.turns == p.turns }) { new[j].text = old.text }
            }
            sheets[id]?.setPictures(new, scale: printScale)
            guard done else { return }
            pages[k].pictures = new
            events.pictures(new, id)
        }
        l.endOthers = { [weak self] in
            guard let self else { return false }
            return layers.filter { $0.key != id }.values.reduce(false) { $1.endActivity() || $0 }
        }
        l.onUndoable = { [weak self] before in self?.rememberForUndo(before, page: id) }
        l.onIdle = { [weak self] in
            guard let self, isTyping, !layers.values.contains(where: { $0.activeFrame != nil }) else { return }
            becomeFirstResponder()
        }
        layers[id] = l
        over.addSubview(l)
        return l
    }

    /// Typed text and pictures of a page, taken back wherever the notebook is scrolled to by then.
    private func rememberForUndo(_ before: ObjectLayerView.Content, page id: UUID) {
        ownUndo.registerUndo(withTarget: self) { v in
            MainActor.assumeIsolated {
                guard let i = v.index(id) else { return }
                let layer = v.layer(for: i)
                v.rememberForUndo(layer.content, page: id)
                layer.restore(before)
                // So one sees what changed.
                if v.laidOut != .zero, !v.visible.intersects(v.stack.frames[i]) { v.show(id, animated: true) }
            }
        }
    }

    private var typeScale: CGFloat { min(screenScale * max(canvas.zoomScale, 1), 6) }

    /// Nothing moves any more: everything visible is made sharp, and thick notebooks get their ink from here on.
    private func rest() {
        guard laidOut != .zero, !canvas.isDragging, !canvas.isDecelerating, !canvas.isZooming else { return }
        let area = visible, scale = screenScale * canvas.zoomScale
        for l in layers.values { l.sharpen(typeScale, zoom: canvas.zoomScale) }
        for s in sheets.values {
            s.showPart(area.intersection(s.frame).offsetBy(dx: -s.frame.minX, dy: -s.frame.minY), scale: scale, baseScale: printScale)
        }
        tellCurrent()
        swapInkIfNeeded()
    }

    private func tellCurrent() {
        guard target == nil, !pages.isEmpty else { return }
        var area = visible
        area.size.height -= (keyboard / 2) / canvas.zoomScale
        let id = pages[min(stack.mostVisible(in: area), pages.count - 1)].id
        guard id != current else { return }
        current = id
        // Also called while SwiftUI lays out, when its state must not change.
        Task { @MainActor [weak self] in self?.events.current(id) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard laidOut != .zero else { return }
        placeButton()
        showSheets()
        tellCurrent()
        let pulled = pullsNewPage
        if pulled != isPulled {
            isPulled = pulled
            addButton.configuration?.title = pulled ? "Loslassen für eine neue Seite" : "Neue Seite"
            placeButton()
        }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { follow() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { rest() }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rest() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { target = nil; rest() }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { target = nil }

    /// Pulled well past the last page, and that has something on it: letting go adds one.
    private var pullsNewPage: Bool {
        guard canWrite, canvas.isDragging, let last = pages.last, !(last.looksEmpty && ink.weight(page: last.id, note: noteID) == 0) else { return false }
        return canvas.contentOffset.y + bounds.height > canvas.contentSize.height + canvas.contentInset.bottom + 90
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        if pullsNewPage { events.addPage() }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { rest() } }

    /// The text being typed stays above the keyboard; the zoom stays as it is.
    @objc private func keyboardMoves(_ n: Notification) {
        guard window != nil, let end = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        keyboard = isTyping ? max(bounds.maxY - max(convert(end, from: nil).minY, 0), 0) : 0
        follow()
        guard keyboard > 0, let box = layers.values.lazy.compactMap(\.activeFrame).first else { return }
        let z = canvas.zoomScale, bottom = box.maxY * z + 16, seen = bounds.height - keyboard
        if bottom > canvas.contentOffset.y + seen { scroll(to: CGPoint(x: canvas.contentOffset.x, y: bottom - seen), animated: true) }
    }

    // MARK: Ink

    /// The pages around the open one whose strokes fit into the canvas together.
    private var liveRange: Range<Int> {
        PageStack.window(around: index(current) ?? 0, weights: pages.map { ink.weight(page: $0.id, note: noteID) }, budget: budget)
    }

    /// Puts the strokes around the open page into the canvas: of the whole notebook, unless it is very thick.
    private func fillCanvas() {
        let range = liveRange
        var parts: [(frame: CGRect, drawing: PKDrawing)] = []
        live = []
        unreadable = []
        unseen = [:]
        for i in range {
            switch ink.load(page: pages[i].id, note: noteID) {
            case .drawing(let d):
                live.insert(pages[i].id)
                parts.append((stack.frames[i], d))
            case .unreadable:
                unreadable.insert(pages[i].id)
                sheets[pages[i].id]?.showUnreadable()
            }
        }
        ink.keep(live, for: ObjectIdentifier(self))
        // Strokes of the canvas before this one can't be brought back into it.
        ownUndo.removeAllActions()
        settling?.cancel()
        settling = nil
        setInk(InkStack.compose(parts))
    }

    private func setInk(_ d: PKDrawing) {
        canvas.drawing = d
        noteReported()
        newestStroke = reported.strokes.map(\.path.creationDate).max() ?? .distantPast
        if laidOut != .zero { follow() }
    }

    private func noteReported() {
        reported = canvas.drawing
        strokeCount = reported.strokes.count
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { isDrawing = true }
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        isDrawing = false
        penLifted = Date()
        // Written on right after scrolling: the page's ink may still be only a picture.
        swapSoon()
    }

    /// PencilKit hands over a stroke a moment after the pen lifts. Until then the canvas must not be filled anew.
    private var penRests: Bool { !isDrawing && Date().timeIntervalSince(penLifted) > 0.5 }

    private func swapSoon() {
        guard needsOtherInk else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            self?.swapInkIfNeeded()
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard canWrite else { return }
        let strokes = canvasView.drawing.strokes
        // By far the most frequent change is one more stroke, and it has to be cheap however thick the notebook is.
        if settling == nil, strokes.count == strokeCount + 1, canvasView.tool is PKInkingTool, let new = strokes.last, new.path.creationDate > newestStroke {
            take(new)
        } else {
            settleSoon()
        }
    }

    private func take(_ stroke: PKStroke) {
        let i = stack.owner(of: stroke.renderBounds)
        // Beside the paper, or on a page that must not be written over: it would show here, but be nowhere else.
        guard pages.indices.contains(i), stack.touchesPaper(stroke.renderBounds), !isUnreadable(pages[i].id) else {
            canvas.drawing = reported
            return
        }
        let id = pages[i].id
        guard case let .drawing(old) = ink.load(page: id, note: noteID) else { return }
        if !live.contains(id), unseen[id] == nil { unseen[id] = old }
        newestStroke = stroke.path.creationDate
        noteReported()
        events.ink(old.appending(InkStack.onPage([stroke], stack.frames[i])), id)
    }

    /// Pages outside the live ones are only tried when somebody writes there.
    private func isUnreadable(_ id: UUID) -> Bool {
        if unreadable.contains(id) { return true }
        guard !live.contains(id), case .unreadable = ink.load(page: id, note: noteID) else { return false }
        unreadable.insert(id)
        sheets[id]?.showUnreadable()
        return true
    }

    /// Erased, moved, pasted, undone: any number of strokes on any page. Compared when the pen rests, away from the
    /// main thread.
    private func settleSoon() {
        settling?.cancel()
        settling = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            let old = reported, new = canvas.drawing, stack = self.stack
            let changes = await Task.detached(priority: .userInitiated) { InkStack.changes(from: old, to: new, stack) }.value
            guard !Task.isCancelled else { return }
            settling = nil
            apply(changes, new)
            // Something came while it was compared.
            if canvas.drawing.strokes.count != strokeCount { settleSoon() }
        }
    }

    private func apply(_ changes: [(index: Int, drawing: PKDrawing)], _ new: PKDrawing) {
        guard !changes.contains(where: { isUnreadable(pages[$0.index].id) }) else {
            ownUndo.removeAllActions()
            canvas.drawing = reported
            return
        }
        for (page, drawing) in merged(changes, pages) { events.ink(drawing, page) }
        reported = new
        strokeCount = new.strokes.count
        newestStroke = max(newestStroke, new.strokes.map(\.path.creationDate).max() ?? .distantPast)
    }

    /// Pages that are not live have strokes the canvas doesn't know.
    private func merged(_ changes: [(index: Int, drawing: PKDrawing)], _ pages: [NotebookPage]) -> [(page: UUID, drawing: PKDrawing)] {
        changes.map { i, d in
            let id = pages[i].id
            guard !live.contains(id) else { return (id, d) }
            if unseen[id] == nil, case let .drawing(h) = ink.load(page: id, note: noteID) { unseen[id] = h }
            return (id, unseen[id]?.appending(d) ?? d)
        }
    }

    /// What the store has not heard yet, found out at once.
    private func unreportedPages(with pages: [NotebookPage]? = nil) -> [(page: UUID, drawing: PKDrawing)] {
        guard canWrite else { return [] }
        let new = canvas.drawing
        // PencilKit reports a stroke a moment after the pen lifts, so this does not go by what was reported.
        guard settling != nil || new != reported else { return [] }
        settling?.cancel()
        settling = nil
        let pages = pages ?? self.pages
        let changes = InkStack.changes(from: reported, to: new, stack).filter { !isUnreadable(pages[$0.index].id) }
        let out = merged(changes, pages)
        reported = new
        strokeCount = new.strokes.count
        newestStroke = max(newestStroke, new.strokes.map(\.path.creationDate).max() ?? .distantPast)
        return out
    }

    func flush() {
        for (page, drawing) in unreportedPages() { events.ink(drawing, page) }
    }

    /// A page on the screen whose strokes are not in the canvas.
    private var needsOtherInk: Bool {
        stack.indices(in: visible).contains { i in
            let id = pages[i].id
            return !live.contains(id) && !unreadable.contains(id) && ink.weight(page: id, note: noteID) > 0
        }
    }

    /// Thick notebooks: once scrolling rests on pages whose ink is only a picture, their strokes take over. The
    /// pictures stay below until the canvas has drawn them, so nothing blinks.
    private func swapInkIfNeeded() {
        guard laidOut != .zero, swapping == nil, needsOtherInk else { return }
        swapping = Task { @MainActor [weak self] in
            guard let self else { return }
            let shown = stack.indices(in: visible).map { pages[$0] }, scale = min(screenScale * canvas.zoomScale, 3)
            for p in shown {
                if let s = sheets[p.id], !s.showsInk { await s.showInk(scale: scale) }
            }
            await ink.preload(liveRange.map { pages[$0].id }, note: noteID)
            if !Task.isCancelled, superview != nil, penRests, !canvas.isDragging, !canvas.isDecelerating, !canvas.isZooming {
                flush()
                inkIsNew = true
                fillCanvas()
                // In case the canvas never says it is done.
                try? await Task.sleep(for: .milliseconds(800))
                if inkIsNew { showLiveInk() }
            } else {
                rejectSwap()
            }
            swapping = nil
            // Scrolled on or written meanwhile: try again when that is over.
            if !Task.isCancelled { swapSoon() }
        }
    }

    /// The student went on meanwhile: pages that are live must not show their ink twice.
    private func rejectSwap() {
        for (id, s) in sheets where live.contains(id) { s.hideInk() }
    }

    private func showLiveInk() {
        inkIsNew = false
        for (id, s) in sheets {
            if live.contains(id) { s.hideInk() } else if ink.weight(page: id, note: noteID) > 0 { s.startShowingInk(scale: min(screenScale * canvas.zoomScale, 3)) }
        }
    }

    func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) { if inkIsNew { showLiveInk() } }

    // MARK: A picture dragged in from Photos, Safari or Files

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal { UIDropProposal(operation: .copy) }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        let p = session.location(in: under)
        let i = stack.index(at: p.y)
        guard pages.indices.contains(i) else { return }
        let page = pages[i].id, at = CGPoint(x: p.x - stack.frames[i].minX, y: p.y - stack.frames[i].minY)
        for item in session.items {
            item.itemProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                guard let data else { return }
                Task { @MainActor in self?.events.dropped(data, page, at) }
            }
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Notices every first touch, and whether it is an Apple Pencil, and otherwise stays out of the way.
private final class TouchSpotter: UIGestureRecognizer {
    var seen: ((_ pencil: Bool) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        seen?(touches.contains { $0.type == .pencil })
        state = .failed
    }
}
