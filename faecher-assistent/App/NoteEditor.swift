import SwiftUI
import FaecherCore

func originLabel(_ n: Note) -> String? {
    let pages = (n.pageCount ?? 0) > 1 ? " · \(n.pageCount ?? 0) Seiten" : ""
    switch n.source {
    case .pdf: return "Text aus PDF" + pages
    case .photo: return "Aus Foto" + pages
    case .scan: return "Gescannt" + pages
    case .notebook:
        let onPDF = n.notebook?.pages.contains { $0.pdfPage != nil } == true
        return (onPDF ? "Heft auf PDF" : "Heft") + pages
    default: return nil
    }
}

extension View {
    /// Opens a note the way it is made: a notebook fills the screen, a typed note comes as a sheet (a big one on iPad).
    func noteViewer(_ note: Binding<Note?>, startZoom: CGFloat? = nil) -> some View { modifier(NoteViewer(note: note, startZoom: startZoom)) }
}

private struct NoteViewer: ViewModifier {
    @Binding var note: Note?
    let startZoom: CGFloat?

    private func only(notebook: Bool) -> Binding<Note?> {
        Binding(get: { note?.isNotebook == notebook ? note : nil }, set: { if $0 == nil { note = nil } })
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: only(notebook: false)) { NoteEditor(note: $0).bigOnPad() }
            .fullScreenCover(item: only(notebook: true)) { NotebookView(noteID: $0.id, startZoom: startZoom) }
    }
}

extension View {
    @ViewBuilder
    func bigOnPad() -> some View {
        if #available(iOS 18.0, *) { presentationSizing(.page) } else { self }
    }
}

/// One row in a subject's notes: a small first page for notebooks, the first lines for text.
struct NoteRow: View {
    @Environment(Store.self) private var store
    let note: Note
    @State private var cover: UIImage?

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
                .task(id: "\(first.id)\(store.ink.revision(first.id))\(first.paper.rawValue)\(first.texts.hashValue)\(first.pdfPage ?? -1)") {
                    cover = PageRenderer.image(first, note: note.id, ink: store.ink, width: 46, scale: 3)
                }
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title.isEmpty ? "Ohne Titel" : note.title).font(.headline).foregroundStyle(Palette.ink)
                if let origin = originLabel(note) {
                    Text(origin).font(.caption).foregroundStyle(Palette.muted)
                }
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

/// Typed notes and recognised text. Typed notes save themselves while typing; text fresh from a photo or PDF is
/// checked first and only kept with "Sichern".
struct NoteEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var note: Note
    @State private var controller = RichTextController()
    @State private var pendingSave: Task<Void, Never>?
    @State private var changed = false
    private let original: Note
    /// Extra line from the import, e.g. which PDF pages were not read.
    private let notice: String?

    init(note: Note, notice: String? = nil) {
        _note = State(initialValue: note)
        original = note
        self.notice = notice
    }

    private var isStored: Bool { store.data.notes.contains { $0.id == note.id } }
    private var isImport: Bool { originLabel(original) != nil }
    /// Not kept yet: "Abbrechen" and "Sichern".
    private var needsCheck: Bool { isImport && !isStored }

    /// Shown above recognised text: where it came from, and on first import a hint to check it.
    private var originHint: String? {
        guard let origin = originLabel(note) else { return nil }
        guard needsCheck else { return origin }
        let kept = note.source == .pdf ? "Die Datei selbst wird nicht gespeichert." : "Die Bilder selbst werden nicht gespeichert."
        let base = "\(origin). Erkannter Text, bitte kurz prüfen. \(kept)"
        return notice.map { base + " " + $0 } ?? base
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let hint = originHint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 10)
                }
                TextField("Titel, z. B. Kettenregel", text: $note.title)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .onChange(of: note.title) { edited() }
                Divider()
                editor
            }
            .background(Palette.card)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !store.isReadOnly { FormatBar(controller: controller) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
        }
        .interactiveDismissDisabled(needsCheck)
        .onDisappear { saveNow() }
    }

    private var editor: some View {
        RichTextEditor(controller: controller, text: original.body, format: original.format, isEditable: !store.isReadOnly,
                       startsEditing: original.body.isEmpty) { text, format in
            guard text != note.body || format != (note.format ?? TextFormat()) else { return }
            note.body = text
            note.format = format.isEmpty ? nil : format
            edited()
        }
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
        ToolbarItem(placement: .cancellationAction) {
            if needsCheck { Button("Abbrechen") { dismiss() } }
        }
        ToolbarItem(placement: .confirmationAction) {
            if needsCheck {
                Button("Sichern") { keep(); dismiss() }
                    .disabled(note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button("Fertig") { dismiss() }
            }
        }
    }

    private func edited() {
        guard !needsCheck else { return }
        changed = true
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { saveNow() }
        }
    }

    private func saveNow() {
        pendingSave?.cancel()
        guard changed, !needsCheck else { return }
        let isEmpty = (note.title + note.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A new note nobody wrote in leaves nothing behind.
        if isEmpty, !isStored { return }
        keep()
    }

    private func keep() {
        var saved = note
        saved.keepPageMapIfLinesUnchanged(from: original.body)
        store.upsert(saved, edited: true)
        changed = false
    }
}
