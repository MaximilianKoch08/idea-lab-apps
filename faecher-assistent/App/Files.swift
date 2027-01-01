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
    @State private var showTrash = false
    /// The same for every subject, and kept.
    @AppStorage("dateienSortierung") private var sort = FileSort.date

    private var deleted: [TrashedNote] { store.data.trash.filter { $0.note.subjectID == subject.id } }

    var body: some View {
        let files = store.notes(for: subject.id)
        List {
            if !files.isEmpty {
                SearchField(text: $query, prompt: "In \(subject.name) suchen")
                    .padding(1)   // the outline would be cut off
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                SearchHits(query: query, notes: files, showsSubject: false) { n, page in store.open(n, page: page) }
            } else if files.isEmpty {
                empty
            } else {
                let sections = sort.sections(files)
                ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
                    Section {
                        ForEach(section.notes) { row($0) }
                    } header: {
                        HStack {
                            if let title = section.title { Text(title) }
                            Spacer()
                            if i == 0 { sortMenu }
                        }
                        .textCase(nil)
                    } footer: {
                        if i == sections.count - 1 { Text(summary(files)).font(.footnote).foregroundStyle(Palette.muted) }
                    }
                }
            }
            if !deleted.isEmpty, query.isEmpty {
                Button { showTrash = true } label: {
                    HStack {
                        Label("Zuletzt gelöscht", systemImage: "trash").foregroundStyle(Palette.muted)
                        Spacer()
                        Text("\(deleted.count)").foregroundStyle(Palette.muted).monospacedDigit()
                    }
                    .font(.subheadline)
                }
                .listRowBackground(Palette.card)
            }
        }
        .sheet(isPresented: $showTrash) { TrashView(subject: subject) }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .overlay { if isTarget { RoundedRectangle(cornerRadius: 14).stroke(Palette.accent, lineWidth: 3).padding(6).allowsHitTesting(false) } }
        .onDrop(of: [.item], isTargeted: $isTarget, perform: drop)
        .modifier(FileQuestions(deleting: $deleting, renaming: $renaming, newTitle: $newTitle))
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortieren nach", selection: $sort) { ForEach(FileSort.allCases, id: \.self) { Text($0.label).tag($0) } }
        } label: {
            Label("Nach \(sort.label)", systemImage: "arrow.up.arrow.down").font(.footnote.weight(.medium)).touchHeight(36)
        }
        .accessibilityLabel("Sortiert nach \(sort.label)")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Noch keine Dateien").font(.headline)
            Text("Hier liegt alles zu \(subject.name): Hefte, PDFs zum Hineinschreiben, Fotos, Word und PowerPoint. Füge sie über + hinzu oder zieh sie hierher. Unter „Fragen“ sucht der Assistent in genau diesen Dateien.")
                .font(.subheadline).foregroundStyle(Palette.muted)
            if store.moodle == nil, !store.isSample, !store.isReadOnly {
                Button { store.showsMoodle = true } label: { Label("Dateien aus Moodle holen", systemImage: "arrow.down.doc").font(.subheadline.weight(.semibold)).touchHeight() }
                    .buttonStyle(.borderless)
            }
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
                // Not `.destructive`: the list would take the row out before the question is answered, and crash when it is.
                Button { deleting = n } label: { Label("Löschen", systemImage: "trash") }.tint(Palette.alert)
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
            if n.isReadByAssistant { Label("Für den Assistenten sperren", systemImage: "eye.slash") } else { Label("Für den Assistenten freigeben", systemImage: "eye") }
        }
    }

    /// Dragged in from Files, Mail or Safari: any kind of file. All of one drop are added together.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard !store.isReadOnly else { return false }
        let group = DispatchGroup(), found = Dropped()
        for p in providers {
            guard let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }) else { continue }
            group.enter()
            _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                defer { group.leave() }
                guard let url else { return }
                // The system deletes its copy as soon as this returns.
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let copy = dir.appendingPathComponent(url.lastPathComponent)
                guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
                      (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                found.add(copy)
            }
        }
        group.notify(queue: .main) { if !found.urls.isEmpty { add(found.urls) } }
        return true
    }
}

/// Filled from the threads the system hands files over on.
private final class Dropped: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var urls: [URL] = []
    func add(_ u: URL) { lock.lock(); urls.append(u); lock.unlock() }
}

/// "Zuletzt gelöscht": 30 days to change one's mind.
private struct TrashView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subject: Subject
    @State private var asking: TrashedNote?

    var body: some View {
        let items = store.data.trash.filter { $0.note.subjectID == subject.id }.sorted { $0.at > $1.at }
        NavigationStack {
            List {
                Section {
                    ForEach(items) { t in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.note.title.isEmpty ? "Ohne Titel" : t.note.title).foregroundStyle(Palette.ink)
                                Text("\(originLabel(t.note)) · noch \(daysLeft(t)) Tage").font(.caption).foregroundStyle(Palette.muted)
                            }
                            Spacer()
                            Button("Zurückholen") { store.restoreNote(t.id) }.buttonStyle(.bordered).controlSize(.small)
                        }
                        .listRowBackground(Palette.card)
                        .swipeActions { Button("Endgültig löschen") { asking = t }.tint(Palette.alert) }
                    }
                } footer: { Text("Nach 30 Tagen werden Dateien endgültig gelöscht.") }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .overlay { if items.isEmpty { Text("Hier ist nichts mehr.").foregroundStyle(Palette.muted) } }
            .navigationTitle("Zuletzt gelöscht")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .confirmationDialog("Endgültig löschen?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { t in
                Button("Endgültig löschen", role: .destructive) { store.deleteForGood(t.id) }
                Button("Abbrechen", role: .cancel) {}
            } message: { _ in Text("Das lässt sich nicht rückgängig machen.") }
        }
        .presentationDetents([.medium, .large])
    }

    private func daysLeft(_ t: TrashedNote) -> Int {
        max(1, Int(TrashedNote.days - store.now.timeIntervalSince(t.at) / 86_400))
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
            } message: { _ in Text("30 Tage lang kannst du die Datei unter „Zuletzt gelöscht“ zurückholen.") }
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
    /// Files of which every page is listed.
    @State private var whole: Set<UUID> = []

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
                    if h.more > 0 {
                        Button(h.more == 1 ? "1 weitere Seite in dieser Datei" : "\(h.more) weitere Seiten in dieser Datei") { whole.insert(n.id) }
                            .font(.footnote)
                            .listRowBackground(Palette.card)
                    }
                }
            }
        } header: {
            // The header is always there, rows are not: so the search hangs here.
            VStack(alignment: .leading, spacing: 6) {
                Text(count.map { $0 == 1 ? "1 Fundstelle in Dateien" : "\($0) Fundstellen in Dateien" } ?? "Suche …")
                StillReading(left: store.pagesToRead(in: notes.map(\.id)))
            }
                .task { store.readPendingPages() }
                .task(id: Asked(query: query, sizes: notes.map(\.body.utf8.count), whole: whole)) { await search() }
        }
    }

    /// Searched again when a file is read, added or changed meanwhile.
    private struct Asked: Hashable { let query: String; let sizes: [Int]; let whole: Set<UUID> }

    private var count: Int? { hits.map { $0.reduce(0) { $0 + 1 + $1.more } } }

    /// Away from the main thread: hundreds of pages can take longer than the pause between two keys.
    private func search() async {
        if hits != nil { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        store.syncNotebookTexts()
        let notes = self.notes, query = self.query, whole = self.whole
        let found = await Task.detached(priority: .userInitiated) { FileSearch.hits(query, in: notes, whole: whole, limit: whole.isEmpty ? 60 : 400) }.value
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
                    if h.isSimilar { Text("ähnlich").font(.caption).foregroundStyle(Palette.muted) }
                }
                if !h.snippet.isEmpty { MarkedText(text: h.snippet, query: query).font(.footnote).foregroundStyle(Palette.muted).lineLimit(2) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// "2 Seiten werden noch gelesen": what is on them can't be found yet.
struct StillReading: View {
    let left: Int

    var body: some View {
        if left > 0 {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(left == 1 ? "1 Seite wird noch gelesen" : "\(left) Seiten werden noch gelesen")
            }
            .font(.footnote).foregroundStyle(Palette.muted)
        }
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
