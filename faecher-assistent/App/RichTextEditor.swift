import SwiftUI
import UIKit
import FaecherCore

extension NSAttributedString.Key {
    /// The styles of a run as `TextStyles.rawValue`. This is what is saved; font and colours are only how it looks.
    static let noteStyles = NSAttributedString.Key("de.maxkoch.faecher.styles")
}

/// How styles look in the editor.
enum NoteTypography {
    static func attributes(_ s: TextStyles) -> [NSAttributedString.Key: Any] {
        var font: UIFont
        if s.contains(TextStyles(.title)) {
            font = scaled(26, .bold, .title1)
        } else if s.contains(TextStyles(.heading)) {
            font = scaled(20, .semibold, .title3)
        } else {
            font = .preferredFont(forTextStyle: .body)
        }
        var traits = font.fontDescriptor.symbolicTraits
        if s.contains(TextStyles(.bold)) { traits.insert(.traitBold) }
        if s.contains(TextStyles(.italic)) { traits.insert(.traitItalic) }
        if traits != font.fontDescriptor.symbolicTraits, let d = font.fontDescriptor.withSymbolicTraits(traits) { font = UIFont(descriptor: d, size: 0) }
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Palette.ink), .noteStyles: s.rawValue]
        if s.contains(TextStyles(.underline)) { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if s.contains(TextStyles(.strike)) { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if s.contains(TextStyles(.highlight)) { a[.backgroundColor] = marker }
        return a
    }

    static let marker = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.45, green: 0.38, blue: 0.05, alpha: 1) : UIColor(red: 1, green: 0.91, blue: 0.45, alpha: 1) }

    static var boxFont: UIFont? { UIFont(name: "AppleSymbols", size: UIFont.preferredFont(forTextStyle: .body).pointSize * 1.25) }

    private static func scaled(_ size: CGFloat, _ weight: UIFont.Weight, _ style: UIFont.TextStyle) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }

    /// Lines of a list hang under their text, not under the bullet.
    static func paragraph(line: String, font: UIFont, styles: TextStyles, isFirst: Bool) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.paragraphSpacing = 5
        if !isFirst { p.paragraphSpacingBefore = styles.contains(TextStyles(.title)) ? 18 : styles.contains(TextStyles(.heading)) ? 14 : 0 }
        if let sign = ListEditing.sign(of: line) {
            func width(_ s: String, _ f: UIFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
            let hasBox = line.hasPrefix("☐") || line.hasPrefix("☑")
            p.headIndent = ceil(hasBox ? width(String(sign.prefix(1)), boxFont ?? font) + width(" ", font) : width(sign, font))
        }
        return p
    }
}

/// The text view behind a typed note, with the standard shortcuts (⌘B, ⌘I, ⌘U, ⌘F) and a few for lists.
final class NoteTextView: UITextView {
    weak var commands: RichTextController?

    override func toggleBoldface(_ sender: Any?) { commands?.toggle(.bold) }
    override func toggleItalics(_ sender: Any?) { commands?.toggle(.italic) }
    override func toggleUnderline(_ sender: Any?) { commands?.toggle(.underline) }

    override var keyCommands: [UIKeyCommand]? {
        func key(_ input: String, _ flags: UIKeyModifierFlags, _ title: String, _ action: Selector) -> UIKeyCommand {
            let k = UIKeyCommand(title: title, action: action, input: input, modifierFlags: flags)
            k.wantsPriorityOverSystemBehavior = true
            return k
        }
        return (super.keyCommands ?? []) + [
            key("1", [.command, .alternate], "Titel", #selector(titleKey)), key("2", [.command, .alternate], "Überschrift", #selector(headingKey)),
            key("h", [.command, .shift], "Markieren", #selector(highlightKey)), key("8", [.command, .shift], "Aufzählung", #selector(bulletKey)),
            key("7", [.command, .shift], "Nummerierung", #selector(numberKey)), key("l", [.command, .shift], "Checkliste", #selector(todoKey)),
        ]
    }

    @objc private func titleKey() { commands?.toggle(.title) }
    @objc private func headingKey() { commands?.toggle(.heading) }
    @objc private func highlightKey() { commands?.toggle(.highlight) }
    @objc private func bulletKey() { commands?.toggleList(.bullet) }
    @objc private func numberKey() { commands?.toggleList(.number) }
    @objc private func todoKey() { commands?.toggleList(.todo) }
}

/// Runs the format buttons and keeps text and styles in step.
@MainActor
@Observable
final class RichTextController: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
    /// Styles at the cursor or in the whole selection, for the buttons.
    private(set) var active: TextStyles = []
    @ObservationIgnored weak var view: NoteTextView?
    @ObservationIgnored var onChange: ((String, TextFormat) -> Void)?

    func fill(_ text: String, _ format: TextFormat?) {
        guard let view else { return }
        let all = NSMutableAttributedString(string: text)
        for run in (format ?? TextFormat()).runs(length: all.length) { all.setAttributes(NoteTypography.attributes(run.styles), range: run.range) }
        view.attributedText = all
        view.typingAttributes = NoteTypography.attributes(all.length == 0 ? [] : stylesAt(all.length - 1).subtracting(.lineStyles))
        layoutParagraphs(NSRange(location: 0, length: all.length))
    }

    private func stylesAt(_ i: Int) -> TextStyles {
        guard let storage = view?.textStorage, i >= 0, i < storage.length else { return [] }
        return TextStyles(rawValue: storage.attribute(.noteStyles, at: i, effectiveRange: nil) as? Int ?? 0)
    }

    private var typingStyles: TextStyles {
        get { TextStyles(rawValue: view?.typingAttributes[.noteStyles] as? Int ?? 0) }
        set { view?.typingAttributes = NoteTypography.attributes(newValue) }
    }

    private func changed() {
        guard let view else { return }
        var runs: [(range: NSRange, styles: TextStyles)] = []
        view.textStorage.enumerateAttribute(.noteStyles, in: NSRange(location: 0, length: view.textStorage.length)) { v, r, _ in
            runs.append((r, TextStyles(rawValue: v as? Int ?? 0)))
        }
        onChange?(view.text, TextFormat(runs: runs))
        refreshActive()
    }

    private func refreshActive() {
        guard let view else { return }
        var now = typingStyles
        let r = view.selectedRange
        if r.length > 0 {
            now = TextStyles(rawValue: ~0)
            view.textStorage.enumerateAttribute(.noteStyles, in: r) { v, _, _ in now.formIntersection(TextStyles(rawValue: v as? Int ?? 0)) }
        }
        if now != active { active = now }
    }

    private func layoutParagraphs(_ range: NSRange) {
        guard let view, view.textStorage.length > 0 else { return }
        let ns = view.textStorage.string as NSString
        let safe = NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length)))
        let body = UIFont.preferredFont(forTextStyle: .body)
        view.textStorage.beginEditing()
        ns.enumerateSubstrings(in: ns.paragraphRange(for: safe), options: [.byParagraphs]) { line, _, whole, _ in
            guard whole.length > 0 else { return }
            // The two boxes come from different fonts otherwise, one bigger than the other.
            if let line, let box = NoteTypography.boxFont, line.hasPrefix("☐") || line.hasPrefix("☑") {
                view.textStorage.addAttribute(.font, value: box, range: NSRange(location: whole.location, length: 1))
            }
            view.textStorage.addAttribute(.paragraphStyle, value: NoteTypography.paragraph(line: line ?? "", font: body, styles: self.stylesAt(whole.location),
                                                                                                        isFirst: whole.location == 0), range: whole)
        }
        view.textStorage.endEditing()
    }

    // MARK: Commands

    func toggle(_ style: TextStyle) {
        guard let view, view.isEditable else { return }
        let s = TextStyles(style), selected = view.selectedRange
        if style.isLineStyle {
            let lines = (view.textStorage.string as NSString).paragraphRange(for: selected)
            let on = !active.contains(s)
            restyle(lines) { old in old.subtracting(.lineStyles).union(on ? s : []) }
            typingStyles = typingStyles.subtracting(.lineStyles).union(on ? s : [])
        } else if selected.length == 0 {
            typingStyles = typingStyles.symmetricDifference(s)
        } else {
            let on = !active.contains(s)
            restyle(selected) { old in on ? old.union(s) : old.subtracting(s) }
        }
        changed()
    }

    /// Back to plain text in the selection (or the line).
    func clearStyles() {
        guard let view else { return }
        let r = view.selectedRange.length > 0 ? view.selectedRange : (view.textStorage.string as NSString).paragraphRange(for: view.selectedRange)
        restyle(r) { _ in [] }
        typingStyles = []
        changed()
    }

    private func restyle(_ range: NSRange, _ change: (TextStyles) -> TextStyles) {
        guard let view, range.length > 0 else { return }
        let before = view.textStorage.attributedSubstring(from: range)
        view.textStorage.beginEditing()
        view.textStorage.enumerateAttribute(.noteStyles, in: range) { v, r, _ in
            view.textStorage.setAttributes(NoteTypography.attributes(change(TextStyles(rawValue: v as? Int ?? 0))), range: r)
        }
        view.textStorage.endEditing()
        layoutParagraphs(range)
        registerUndo(range, before)
    }

    private func registerUndo(_ range: NSRange, _ before: NSAttributedString) {
        view?.undoManager?.registerUndo(withTarget: self) { me in
            MainActor.assumeIsolated {
                guard let view = me.view, range.location + range.length <= view.textStorage.length,
                      (view.textStorage.string as NSString).substring(with: range) == before.string else { return }
                let now = view.textStorage.attributedSubstring(from: range)
                view.textStorage.replaceCharacters(in: range, with: before)
                me.registerUndo(range, now)
                me.changed()
            }
        }
    }

    func toggleList(_ kind: ListKind) {
        guard let view, view.isEditable else { return }
        let selected = view.selectedRange
        let edits = ListEditing.toggle(kind, in: view.text, selection: selected)
        edits.forEach(apply)
        view.selectedRange = ListEditing.selection(selected, after: edits)
        layoutParagraphs(view.selectedRange)
        changed()
    }

    /// Through the text input system, so undo works and the delegate stays informed.
    private func apply(_ e: TextEdit) {
        guard let view, let a = view.position(from: view.beginningOfDocument, offset: e.range.location),
              let b = view.position(from: a, offset: e.range.length), let r = view.textRange(from: a, to: b) else { return }
        view.replace(r, withText: e.replacement)
    }

    func undo() { view?.undoManager?.undo() }
    func redo() { view?.undoManager?.redo() }

    /// Text from elsewhere: bold, italic and underline stay, foreign fonts and colours go. A picture becomes a space:
    /// the length must stay the same, or undoing the paste would hit the wrong place.
    private func adopt(_ range: NSRange) {
        guard let view, range.length > 0, range.location + range.length <= view.textStorage.length else { return }
        let storage = view.textStorage
        storage.beginEditing()
        storage.enumerateAttributes(in: range) { a, r, _ in
            var s = TextStyles(rawValue: a[.noteStyles] as? Int ?? 0)
            if a[.noteStyles] == nil {
                let traits = (a[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
                if traits.contains(.traitBold) { s.insert(TextStyles(.bold)) }
                if traits.contains(.traitItalic) { s.insert(TextStyles(.italic)) }
                if (a[.underlineStyle] as? Int ?? 0) != 0, a[.link] == nil { s.insert(TextStyles(.underline)) }
            }
            storage.setAttributes(NoteTypography.attributes(s), range: r)
        }
        for i in range.location..<range.location + range.length where (storage.string as NSString).character(at: i) == 0xFFFC {
            storage.replaceCharacters(in: NSRange(location: i, length: 1), with: " ")
        }
        storage.endEditing()
        layoutParagraphs(range)
        // Typing goes on in our own font, not in the one that was pasted.
        typingStyles = stylesAt(range.location + range.length - 1).subtracting(.lineStyles)
    }

    // MARK: Text view

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        if let edit = ListEditing.returnPressed(view.text, selection: range) {
            apply(edit)
            let cursor = NSRange(location: edit.range.location + (edit.replacement as NSString).length, length: 0)
            ListEditing.renumber(view.text, after: cursor.location).forEach(apply)
            view.selectedRange = cursor
            layoutParagraphs(view.selectedRange)
            changed()
            return false
        }
        // After a heading comes normal text.
        typingStyles = typingStyles.subtracting(.lineStyles)
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        // Whatever came in by paste, drag, dictation or autocorrection without our styles.
        var foreign: [NSRange] = []
        textView.textStorage.enumerateAttribute(.noteStyles, in: NSRange(location: 0, length: textView.textStorage.length)) { v, r, _ in
            if v == nil { foreign.append(r) }
        }
        foreign.forEach(adopt)
        layoutParagraphs(textView.selectedRange)
        changed()
    }

    func textViewDidChangeSelection(_ textView: UITextView) { refreshActive() }

    @objc func tapped(_ g: UITapGestureRecognizer) {
        guard let view, view.isEditable, let i = checkbox(at: g.location(in: view)), let edit = ListEditing.checkboxTapped(view.text, at: i) else { return }
        let selected = view.selectedRange
        apply(edit)
        view.selectedRange = selected
        changed()
    }

    /// Index of the checkbox under a finger, with some room around it.
    private func checkbox(at point: CGPoint) -> Int? {
        guard let view, let near = view.closestPosition(to: point) else { return nil }
        let at = view.offset(from: view.beginningOfDocument, to: near)
        for i in [at, at - 1] where ListEditing.checkboxTapped(view.text, at: i) != nil {
            guard let a = view.position(from: view.beginningOfDocument, offset: i), let b = view.position(from: a, offset: 1),
                  let r = view.textRange(from: a, to: b), view.firstRect(for: r).insetBy(dx: -10, dy: -6).contains(point) else { continue }
            return i
        }
        return nil
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    /// Only a tap on a checkbox is ours; every other tap places the cursor as usual.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let view else { return false }
        return checkbox(at: g.location(in: view)) != nil
    }
}

struct RichTextEditor: UIViewRepresentable {
    let controller: RichTextController
    let text: String
    let format: TextFormat?
    var isEditable = true
    var startsEditing = false
    let onChange: (String, TextFormat) -> Void

    func makeUIView(context: Context) -> NoteTextView {
        let v = NoteTextView()
        v.backgroundColor = .clear
        v.isEditable = isEditable
        v.allowsEditingTextAttributes = true
        v.isFindInteractionEnabled = true
        v.adjustsFontForContentSizeCategory = false
        v.alwaysBounceVertical = true
        v.keyboardDismissMode = .interactive
        v.textContainerInset = UIEdgeInsets(top: 12, left: 15, bottom: 40, right: 15)
        v.commands = controller
        controller.view = v
        controller.fill(text, format)
        controller.onChange = onChange
        v.delegate = controller
        let tap = UITapGestureRecognizer(target: controller, action: #selector(RichTextController.tapped(_:)))
        tap.delegate = controller
        v.addGestureRecognizer(tap)
        if startsEditing { DispatchQueue.main.async { v.becomeFirstResponder() } }
        return v
    }

    func updateUIView(_ v: NoteTextView, context: Context) { controller.onChange = onChange }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NoteTextView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 400))
    }
}

/// The row of format buttons.
struct FormatBar: View {
    let controller: RichTextController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                Menu {
                    Button { controller.toggle(.title) } label: { Label("Titel", systemImage: "textformat.size.larger") }
                    Button { controller.toggle(.heading) } label: { Label("Überschrift", systemImage: "textformat.size") }
                    Button { controller.clearStyles() } label: { Label("Normaler Text", systemImage: "textformat") }
                } label: { symbol("textformat.size", on: !controller.active.isDisjoint(with: .lineStyles)) }
                    .accessibilityLabel("Titel und Überschrift")
                gap
                style(.bold, "bold", "Fett")
                style(.italic, "italic", "Kursiv")
                style(.underline, "underline", "Unterstrichen")
                style(.strike, "strikethrough", "Durchgestrichen")
                style(.highlight, "highlighter", "Markieren")
                gap
                button("list.bullet", "Aufzählung") { controller.toggleList(.bullet) }
                button("list.number", "Nummerierung") { controller.toggleList(.number) }
                button("checklist", "Checkliste") { controller.toggleList(.todo) }
                gap
                button("arrow.uturn.backward", "Rückgängig") { controller.undo() }
                button("arrow.uturn.forward", "Wiederholen") { controller.redo() }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 48)
        .background(Palette.paper)
        .overlay(alignment: .top) { Rectangle().fill(Palette.rule).frame(height: 0.5) }
    }

    private var gap: some View { Rectangle().fill(Palette.rule).frame(width: 1, height: 22).padding(.horizontal, 6) }

    private func symbol(_ name: String, on: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(on ? Palette.card : Palette.ink)
            .frame(width: 40, height: 36)
            .background(on ? Palette.accent : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }

    private func button(_ name: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { symbol(name, on: false) }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func style(_ s: TextStyle, _ name: String, _ label: String) -> some View {
        let on = controller.active.contains(TextStyles(s))
        return Button { controller.toggle(s) } label: { symbol(name, on: on) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}
