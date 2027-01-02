import SwiftUI
import FaecherCore

/// What kind of file it is, in a word: "PDF · 12 Seiten".
func originLabel(_ n: Note) -> String {
    let pages = (n.pageCount ?? 0) > 1 ? " · \(n.pageCount ?? 0) Seiten" : ""
    switch n.source {
    case .pdf: return "Text aus PDF" + pages
    case .photo: return (n.isNotebook ? "Foto" : "Text aus Foto") + pages
    case .scan: return (n.isNotebook ? "Scan" : "Gescannter Text") + pages
    case .notebook: return (n.notebook?.pages.contains { $0.pdfPage != nil } == true ? "PDF" : "Heft") + pages
    case .file:
        let ext = (n.fileName as NSString?)?.pathExtension.lowercased() ?? ""
        let name = ["docx": "Word", "doc": "Word", "pptx": "PowerPoint", "ppt": "PowerPoint", "xlsx": "Excel", "xls": "Excel"][ext] ?? ext.uppercased()
        return (name.isEmpty ? "Datei" : name) + (["pptx"].contains(ext) ? pages.replacingOccurrences(of: "Seiten", with: "Folien") : pages)
    default: return "Notiz"
    }
}

extension View {
    /// Opens a file. iPad: on the whole screen, with room for a second one beside it. iPhone: notebooks and documents
    /// on the whole screen, a typed note as a sheet.
    func noteViewer(_ note: Binding<Note?>, beside: DeskItem? = nil, startZoom: CGFloat? = nil) -> some View {
        modifier(NoteViewer(note: note, beside: beside, startZoom: startZoom))
    }
}

private struct NoteViewer: ViewModifier {
    @Binding var note: Note?
    let beside: DeskItem?
    let startZoom: CGFloat?

    private func only(typed: Bool) -> Binding<Note?> {
        Binding(get: { note?.hasFiles == !typed ? note : nil }, set: { if $0 == nil { note = nil } })
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.fullScreenCover(item: $note) { DeskView(first: $0, beside: beside, startZoom: startZoom) }
        } else {
            content
                .sheet(item: only(typed: true)) { DeskView(first: $0, beside: beside) }
                .fullScreenCover(item: only(typed: false)) { DeskView(first: $0, beside: beside, startZoom: startZoom) }
        }
    }
}

extension View {
    @ViewBuilder
    func bigOnPad() -> some View {
        if #available(iOS 18.0, *) { presentationSizing(.page) } else { self }
    }
}

/// One file in a list: a small first page or a symbol, what it is and how it begins.
struct NoteRow: View {
    @Environment(Store.self) private var store
    let note: Note
    @State private var cover: UIImage?

    /// "10. Dez.", with the year when it is another one.
    private var date: String {
        let sameYear = Calendar.current.isDate(note.lastTouched, equalTo: store.now, toGranularity: .year)
        let day = Date.FormatStyle(locale: Locale(identifier: "de_DE")).day().month(.abbreviated)
        return note.lastTouched.formatted(sameYear ? day : day.year())
    }

    private var preview: String {
        note.body.components(separatedBy: "\n").prefix(3).joined(separator: " ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let first = note.notebook?.pages.first {
                Group {
                    if let cover { Image(uiImage: cover).resizable() } else { Color(uiColor: PaperView.color) }
                }
                .aspectRatio(first.width / first.height, contentMode: .fit)
                .frame(width: 46)
                .overlay(Rectangle().stroke(Palette.rule, lineWidth: 1))
                .task(id: "\(first.id)\(store.ink.revision(first.id))\(first.paper.rawValue)\(first.texts.hashValue)\(first.pictures.hashValue)\(first.pdfPage ?? -1)") {
                    cover = await PageRenderer.image(first, note: note.id, ink: store.ink, width: 46, scale: 3)
                }
                .accessibilityHidden(true)
            } else {
                Image(systemName: note.symbol).font(.title3).foregroundStyle(Palette.muted)
                    .frame(width: 46, height: 46)
                    .background(Palette.paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title.isEmpty ? "Ohne Titel" : note.title).font(.headline).foregroundStyle(Palette.ink)
                HStack(spacing: 6) {
                    Text([originLabel(note), note.moodleCourse == nil ? nil : "Moodle", date].compactMap { $0 }.joined(separator: " · "))
                    if !note.isReadByAssistant { Label("für den Assistenten gesperrt", systemImage: "eye.slash").labelStyle(.titleAndIcon) }
                }
                .font(.caption).foregroundStyle(Palette.muted)
                if !note.body.isEmpty {
                    Text(preview).font(.subheadline).foregroundStyle(Palette.muted).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Typed notes, which save themselves while typing. Also text an earlier version took out of a photo or PDF.
struct NoteEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var note: Note
    @State private var controller = RichTextController()
    @State private var pendingSave: Task<Void, Never>?
    @State private var changed = false
    /// As it was when this editor came on the screen: what is typed since is in `note`.
    @State private var original: Note
    /// The text view begins anew when something was added from outside.
    @State private var version = 0
    @Environment(\.desk) private var desk

    init(note: Note) {
        _note = State(initialValue: note)
        _original = State(initialValue: note)
    }

    private var isStored: Bool { store.data.notes.contains { $0.id == note.id } }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Titel, z. B. Kettenregel", text: $note.title)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .onChange(of: note.title) { edited() }
                Divider()
                editor
            }
            // On a big screen lines as long as the screen can't be read.
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            .background(Palette.card)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !store.isReadOnly { FormatBar(controller: controller) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
        }
        .onAppear { store.editors[note.id] = { saveNow() } }
        .onDisappear { saveNow(); store.editors[note.id] = nil }
        // The assistant beside it has put an answer in. What was typed is in the store already (`Store.keep`).
        .onChange(of: store.outsideEdits[note.id]) {
            guard let n = store.note(note.id) else { return }
            pendingSave?.cancel()
            (note, original, changed) = (n, n, false)
            version += 1
        }
    }

    private var editor: some View {
        RichTextEditor(controller: controller, text: original.body, format: original.format, isEditable: !store.isReadOnly,
                       startsEditing: original.body.isEmpty) { text, format in
            guard text != note.body || format != (note.format ?? TextFormat()) else { return }
            note.body = text
            note.format = format.isEmpty ? nil : format
            edited()
        }
        .id(version)
        .overlay(alignment: .topLeading) {
            if note.body.isEmpty {
                Text("Tippen, einfügen oder mit dem Stift hineinschreiben.")
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 20).padding(.top, 12)
                    .allowsHitTesting(false)
            }
        }
    }

    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { DeskCloseButton() }
        ToolbarItemGroup(placement: .topBarTrailing) {
            DeskSplitButton()
            DeskAssistantButton()
        }
    }

    private func edited() {
        changed = true
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { saveNow() }
        }
    }

    private func saveNow() {
        pendingSave?.cancel()
        guard changed else { return }
        let isEmpty = (note.title + note.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A new note nobody wrote in leaves nothing behind.
        if isEmpty, !isStored { return }
        keep()
    }

    private func keep() {
        var saved = note
        // What was changed beside the editor meanwhile: unlocked for the assistant, moved to another subject.
        if let now = store.note(note.id) { (saved.readByAssistant, saved.subjectID) = (now.readByAssistant, now.subjectID) }
        saved.keepPageMapIfLinesUnchanged(from: original.body)
        store.upsert(saved, edited: true)
        changed = false
    }
}
