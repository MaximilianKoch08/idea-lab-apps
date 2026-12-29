import SwiftUI
import UniformTypeIdentifiers
import FaecherCore

/// Everything of one subject in one place: notebooks, PDFs to write on, typed notes, photos, Word and PowerPoint.
/// The assistant answers from exactly these files, and each can be taken out of its sight.
struct FilesView: View {
    @Environment(Store.self) private var store
    let subject: Subject
    let add: ([URL]) -> Void
    @State private var query = ""
    @State private var deleting: Note?
    @State private var renaming: Note?
    @State private var newTitle = ""
    @State private var isTarget = false

    var body: some View {
        let files = store.notes(for: subject.id)
        List {
            if !files.isEmpty {
                SearchField(text: $query, prompt: "In \(subject.name) suchen")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                SearchHits(query: query, notes: files, showsSubject: false) { n, page in store.open(n, page: page) }
            } else if files.isEmpty {
                empty
            } else {
                Section {
                    ForEach(files) { row($0) }
                } footer: {
                    Text(summary(files)).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .overlay { if isTarget { RoundedRectangle(cornerRadius: 14).stroke(Palette.accent, lineWidth: 3).padding(6).allowsHitTesting(false) } }
        .onDrop(of: [.item], isTargeted: $isTarget, perform: drop)
        .modifier(FileQuestions(deleting: $deleting, renaming: $renaming, newTitle: $newTitle))
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Noch keine Dateien").font(.headline)
            Text("Hier liegt alles zu \(subject.name): Hefte, PDFs zum Hineinschreiben, Fotos, Word und PowerPoint. Füg sie über + hinzu oder zieh sie hierher. Unter „Fragen“ sucht der Assistent in genau diesen Dateien.")
                .font(.subheadline).foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 6)
        .listRowBackground(Palette.card)
    }

    private func summary(_ files: [Note]) -> String {
        let read = files.filter(\.isReadByAssistant).count
        let which = read == files.count ? (files.count == 1 ? "Der Assistent darf diese Datei lesen." : "Der Assistent darf alle \(files.count) Dateien lesen.")
            : "Der Assistent darf \(read) von \(files.count) Dateien lesen."
        return which + " Zu jeder Frage sucht die App die passenden Stellen heraus, und nur die bekommt er."
    }

    private func row(_ n: Note) -> some View {
        Button { store.open(n) } label: { NoteRow(note: n) }
            .listRowBackground(Palette.card)
            .contextMenu { actions(n) }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { deleting = n } label: { Label("Löschen", systemImage: "trash") }.tint(Palette.alert)
                readButton(n).tint(Palette.muted)
            }
    }

    @ViewBuilder
    private func actions(_ n: Note) -> some View {
        if !store.isReadOnly {
            readButton(n)
            Button { newTitle = n.title; renaming = n } label: { Label("Umbenennen", systemImage: "pencil") }
            Menu {
                ForEach(store.data.subjects.filter { $0.id != subject.id }) { s in Button(s.name) { store.move(n.id, to: s.id) } }
            } label: { Label("In anderes Fach", systemImage: "folder") }
            Button(role: .destructive) { deleting = n } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    private func readButton(_ n: Note) -> some View {
        Button { store.setReadByAssistant(n.id, !n.isReadByAssistant) } label: {
            if n.isReadByAssistant { Label("Assistent soll es nicht lesen", systemImage: "eye.slash") } else { Label("Assistent darf es lesen", systemImage: "eye") }
        }
    }

    /// Dragged in from Files, Mail or Safari: any kind of file.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard !store.isReadOnly else { return false }
        var any = false
        for p in providers {
            guard let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }) else { continue }
            any = true
            _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else { return }
                // The system deletes its copy as soon as this returns.
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let copy = dir.appendingPathComponent(url.lastPathComponent)
                guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
                      (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                Task { @MainActor in add([copy]) }
            }
        }
        return any
    }
}

/// Renaming and deleting, split from `FilesView.body` for the type checker.
private struct FileQuestions: ViewModifier {
    @Environment(Store.self) private var store
    @Binding var deleting: Note?
    @Binding var renaming: Note?
    @Binding var newTitle: String

    func body(content: Content) -> some View {
        content
            .confirmationDialog(deleting.map { "„\($0.title.isEmpty ? "Ohne Titel" : $0.title)“ löschen?" } ?? "",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { n in
                Button("Löschen", role: .destructive) { store.deleteNote(n.id) }
                Button("Abbrechen", role: .cancel) {}
            } message: { n in
                Text(!n.isNotebook ? "Das lässt sich nicht rückgängig machen."
                     : n.pageCount == 1 ? "Die Seite und alles, was darauf steht, ist dann weg." : "Alle \(n.pageCount ?? 0) Seiten sind dann weg.")
            }
            .alert("Umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { n in
                TextField("Name", text: $newTitle)
                Button("Abbrechen", role: .cancel) {}
                Button("Sichern") {
                    let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty, var now = store.note(n.id) else { return }
                    now.title = t
                    store.upsert(now)
                }
            }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField(prompt, text: $text)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("suche")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Suche leeren")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.rule))
    }
}

/// Rows of a list: where the words are, page by page, with the words marked.
struct SearchHits: View {
    @Environment(Store.self) private var store
    let query: String
    let notes: [Note]
    let showsSubject: Bool
    let open: (Note, Int?) -> Void
    @State private var hits: [SearchHit]?

    var body: some View {
        Section {
            if let hits, hits.isEmpty {
                Text("Nichts gefunden zu „\(query.trimmingCharacters(in: .whitespaces))“. Undeutliche Handschrift kann fehlen.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .listRowBackground(Palette.card)
            }
            ForEach(hits ?? []) { h in
                if let n = notes.first(where: { $0.id == h.noteID }) {
                    Button { open(n, h.page) } label: { row(h, n) }
                        .listRowBackground(Palette.card)
                }
            }
        } header: {
            // The header is always there, rows are not: so the search hangs here.
            Text(hits.map { $0.count == 1 ? "1 Fundstelle in Dateien" : "\($0.count) Fundstellen in Dateien" } ?? "Suche …")
                .task(id: Asked(query: query, sizes: notes.map(\.body.utf8.count))) { await search() }
        }
    }

    /// Searched again when a file is read, added or changed meanwhile.
    private struct Asked: Hashable { let query: String; let sizes: [Int] }

    /// Away from the main thread: hundreds of pages can take longer than the pause between two keys.
    private func search() async {
        if hits != nil { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        store.syncNotebookTexts()
        let notes = self.notes, query = self.query
        let found = await Task.detached(priority: .userInitiated) { FileSearch.hits(query, in: notes) }.value
        if !Task.isCancelled { hits = found }
    }

    private func row(_ h: SearchHit, _ n: Note) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if showsSubject { SubjectTag(subject: store.data.subject(n.subjectID), size: 28) }
            else { Image(systemName: n.symbol).foregroundStyle(Palette.muted).frame(width: 24).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    MarkedText(text: n.title.isEmpty ? "Ohne Titel" : n.title, query: query).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    if let p = h.page { Text("S. \(p)").font(.caption).foregroundStyle(Palette.muted).monospacedDigit() }
                }
                if !h.snippet.isEmpty { MarkedText(text: h.snippet, query: query).font(.footnote).foregroundStyle(Palette.muted).lineLimit(2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Text with the searched words marked like with a highlighter.
struct MarkedText: View {
    let text: String
    let query: String

    var body: some View {
        Text(marked)
    }

    private var marked: AttributedString {
        var out = AttributedString(text)
        for r in FileSearch.matches(query, in: text) {
            guard let a = AttributedString.Index(r.lowerBound, within: out), let b = AttributedString.Index(r.upperBound, within: out) else { continue }
            out[a..<b].backgroundColor = Color(red: 1, green: 0.82, blue: 0.2).opacity(0.45)
            out[a..<b].foregroundColor = Palette.ink
        }
        return out
    }
}

extension Note {
    var symbol: String {
        switch source {
        case .notebook: return notebook?.pages.contains { $0.pdfPage != nil } == true ? "doc.richtext" : "book.closed"
        case .pdf: return "doc.text"
        case .photo, .scan: return "photo"
        case .file:
            switch (fileName as NSString?)?.pathExtension.lowercased() {
            case "ppt", "pptx", "key", "odp": return "rectangle.on.rectangle"
            case "xls", "xlsx", "numbers", "csv", "ods": return "tablecells"
            case "mp3", "m4a", "wav", "aac": return "waveform"
            case "mp4", "mov": return "film"
            default: return "doc"
            }
        default: return "text.alignleft"
        }
    }
}
