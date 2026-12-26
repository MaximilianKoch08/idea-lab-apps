import SwiftUI
import FaecherCore

struct SubjectsView: View {
    @Environment(Store.self) private var store
    @State private var showAdd = false
    @State private var path: [UUID] = []
    @State private var pendingDelete: Subject?
    /// Screenshot scenes: open the first subject on this part.
    let openFirstPart: SubjectDetailView.Part?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if store.data.subjects.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Fächer", systemImage: "books.vertical")
                    } actions: {
                        Button("Fach anlegen") { showAdd = true }
                    }
                    .listRowBackground(Color.clear)
                }
                let halbjahr = GradeBook.currentHalbjahr(store.data)
                let overall = halbjahr.flatMap { GradeBook.overall(store.data, halbjahr: $0) }
                if let halbjahr, let overall {
                    OverallRow(halbjahr: halbjahr, average: overall)
                        .listRowBackground(Palette.card)
                }
                ForEach(store.data.subjects) { s in
                    NavigationLink(value: s.id) {
                        SubjectRow(subject: s, halbjahr: overall == nil ? nil : halbjahr)
                    }
                        .listRowBackground(Palette.card)
                }
                .onDelete { idx in
                    pendingDelete = idx.first.map { store.data.subjects[$0] }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .navigationTitle("Fächer")
            .confirmationDialog(pendingDelete.map { "\($0.name) löschen?" } ?? "",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { s in
                Button("Fach löschen", role: .destructive) {
                    store.removeSubject(s.id)
                    pendingDelete = nil
                }
                Button("Abbrechen", role: .cancel) { pendingDelete = nil }
            } message: { s in
                Text(deleteSummary(s))
            }
            .navigationDestination(for: UUID.self) { id in
                if let s = store.data.subject(id) {
                    SubjectDetailView(subject: s, initialPart: id == store.data.subjects.first?.id ? (openFirstPart ?? .fragen) : .fragen)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Fach anlegen")
                }
            }
            .sheet(isPresented: $showAdd) { AddSubjectView() }
            .onAppear {
                if openFirstPart != nil, path.isEmpty, let first = store.data.subjects.first { path = [first.id] }
            }
        }
    }

    /// Says exactly what goes and what stays.
    private func deleteSummary(_ s: Subject) -> String {
        let notes = store.data.notes.filter { $0.subjectID == s.id }.count
        let chat = store.data.messages.contains { $0.subjectID == s.id }
        let deadlines = store.data.deadlines.filter { $0.subjectID == s.id }.count
        let grades = store.data.grades.filter { $0.subjectID == s.id }.count
        var gone: [String] = []
        if notes > 0 { gone.append(notes == 1 ? "1 Notiz" : "\(notes) Notizen") }
        if grades > 0 { gone.append(grades == 1 ? "1 Note" : "\(grades) Noten") }
        if chat { gone.append("den Fragen-Verlauf") }
        let list = gone.count > 1 ? gone.dropLast().joined(separator: ", ") + " und " + gone.last! : gone.first ?? ""
        var text = gone.isEmpty ? "Löscht nur das Fach." : "Löscht " + list + "."
        if deadlines > 0 {
            text += deadlines == 1 ? " 1 Termin bleibt, dann ohne Fach." : " \(deadlines) Termine bleiben, dann ohne Fach."
        }
        return text
    }
}

/// "Schnitt Q1.1" (or the Land's name for it): the mean of the subjects' Halbjahr points.
private struct OverallRow: View {
    @Environment(Store.self) private var store
    let halbjahr: Halbjahr
    let average: GradeAverage

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Schnitt \(store.data.halbjahrScheme.label(halbjahr))").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text(average.count == 1 ? "aus 1 Fach mit Noten" : "aus \(average.count) Fächern mit Noten")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 0) {
                Text(GradeScale.format(average.exact))
                    .font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(Palette.ink)
                Text("Punkte").font(.caption2).foregroundStyle(Palette.muted)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct SubjectRow: View {
    @Environment(Store.self) private var store
    let subject: Subject
    /// Set when any subject has grades: then every row shows its average for this Halbjahr (or a dash).
    let halbjahr: Halbjahr?

    var body: some View {
        let open = store.deadlines(for: subject.id).filter { !$0.done }.sorted { $0.due < $1.due }
        let notes = store.notes(for: subject.id).count
        HStack(spacing: 12) {
            SubjectTag(subject: subject, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(subject.name).font(.headline).foregroundStyle(Palette.ink)
                Group {
                    if let next = open.first {
                        Text(nextLine(next))
                            .foregroundStyle(store.schedule.isOverdue(next, now: store.now) ? Palette.alert : Palette.muted)
                    } else {
                        Text("Nichts offen").foregroundStyle(Palette.muted)
                    }
                }
                .font(.footnote)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let halbjahr {
                let average = GradeBook.average(store.data, subject: subject, halbjahr: halbjahr)
                let name = store.data.halbjahrScheme.label(halbjahr)
                let pointsText: String = average.map { String($0.points) } ?? "–"
                let spoken: String = average.map { "Schnitt \(name): \($0.points) Punkte, Note \($0.note)" }
                    ?? "Noch keine Noten in \(name)"
                VStack(alignment: .trailing, spacing: 2) {
                    Text(pointsText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(average == nil ? Palette.muted : Palette.ink)
                    Text("Punkte").font(.caption2).foregroundStyle(Palette.muted)
                }
                .frame(minWidth: 40, alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(open.count) offen").font(.subheadline.weight(.semibold))
                    .foregroundStyle(open.isEmpty ? Palette.muted : Palette.ink)
                Text(notes == 1 ? "1 Notiz" : "\(notes) Notizen").font(.caption2).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.vertical, 4)
    }

    /// "Klausur in 5 Tagen: Analysis", or "In 4 Tagen: Referat Effi Briest" when the title already says the kind.
    private func nextLine(_ d: Deadline) -> String {
        let overdue = store.schedule.isOverdue(d, now: store.now)
        let when = overdue ? store.schedule.overdueLabel(for: d, now: store.now)
                           : store.schedule.relativeLabel(for: d.due, now: store.now)
        if d.title.lowercased().contains(d.kind.label.lowercased()) {
            let capitalized = String(when.prefix(1)).uppercased() + String(when.dropFirst())
            return "\(capitalized): \(d.title)"
        }
        return "\(d.kind.label) \(when): \(d.title)"
    }
}

/// The subject page's sheets, as their own modifier to keep `SubjectDetailView.body` small for the type checker.
struct SubjectDetailSheets: ViewModifier {
    @Environment(Store.self) private var store
    let subject: Subject
    @Binding var editingNote: Note?
    @Binding var editingDeadline: Deadline?
    @Binding var editingGrade: Grade?
    @Binding var editingSubject: Bool

    private var currentSubject: Subject {
        let match: Subject? = store.data.subjects.first(where: { $0.id == subject.id })
        return match ?? subject
    }

    private func isNew(_ g: Grade) -> Bool { !store.data.grades.contains(where: { $0.id == g.id }) }

    func body(content: Content) -> some View {
        content
            .sheet(item: $editingNote) { NoteEditor(note: $0) }
            .sheet(item: $editingDeadline) { EditDeadlineView(deadline: $0) }
            .sheet(item: $editingGrade) { g in
                GradeEditor(grade: g, isNew: isNew(g))
            }
            .sheet(isPresented: $editingSubject) {
                EditSubjectView(subject: currentSubject)
            }
    }
}

struct SubjectDetailView: View {
    enum Part: String, CaseIterable { case fragen = "Fragen", termine = "Termine", notizen = "Notizen", noten = "Noten" }

    @Environment(Store.self) private var store
    let subject: Subject
    @State private var part: Part
    /// nil until the student picks one: then the current Halbjahr (from the newest grade, or the date) is shown.
    @State private var pickedHalbjahr: Halbjahr?
    @State private var editingGrade: Grade?
    @State private var editingNote: Note?
    @State private var editingDeadline: Deadline?
    @State private var importRequest: NoteImportKind?
    @State private var editingSubject = false

    init(subject: Subject, initialPart: Part = .fragen) {
        self.subject = subject
        _part = State(initialValue: initialPart)
    }

    private var halbjahr: Binding<Halbjahr> {
        Binding(get: { pickedHalbjahr ?? GradeBook.suggestedHalbjahr(store.data, now: store.now) },
                set: { pickedHalbjahr = $0 })
    }

    var body: some View {
        content
            .background(Palette.paper)
            .navigationTitle(subject.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .modifier(NoteImportModifier(subject: subject, request: $importRequest, now: store.now))
            .modifier(sheets)
    }

    /// Split out of `body`: as one expression the Swift compiler gave up type-checking it.
    private var sheets: SubjectDetailSheets {
        SubjectDetailSheets(subject: subject, editingNote: $editingNote, editingDeadline: $editingDeadline,
                            editingGrade: $editingGrade, editingSubject: $editingSubject)
    }

    private var content: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $part) {
                ForEach(Part.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            switch part {
            case .fragen: ChatView(subject: subject)
            case .termine: termine
            case .notizen: notizen
            case .noten: GradesView(subject: subject, halbjahr: halbjahr, editing: $editingGrade)
            }
        }
    }

    private var currentSubject: Subject {
        let match: Subject? = store.data.subjects.first(where: { $0.id == subject.id })
        return match ?? subject
    }

    /// Kept as two plain items with small view builders: the earlier if/else chain of ToolbarItems
    /// made the Swift type checker give up.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) { titleButton }
        ToolbarItem(placement: .topBarTrailing) { addButton }
    }

    private var titleButton: some View {
        let current = currentSubject
        return Button { editingSubject = true } label: {
            HStack(spacing: 8) {
                SubjectTag(subject: current, size: 22)
                Text(current.name).font(.headline).foregroundStyle(Palette.ink)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityLabel("\(current.name) bearbeiten")
    }

    @ViewBuilder
    private var addButton: some View {
        switch part {
        case .fragen:
            EmptyView()
        case .notizen:
            addNoteMenu
        case .noten:
            Button(action: addGrade) { Image(systemName: "plus") }
                .accessibilityLabel("Note eintragen")
        case .termine:
            Button(action: addDeadline) { Image(systemName: "plus") }
                .accessibilityLabel("Termin anlegen")
        }
    }

    private var addNoteMenu: some View {
        Menu {
            Button(action: addTypedNote) { Label("Schreiben oder einfügen", systemImage: "square.and.pencil") }
            Button { importRequest = .photos } label: { Label("Aus Foto", systemImage: "photo") }
            if NoteImportModifier.cameraAvailable {
                Button { importRequest = .camera } label: { Label("Seiten scannen", systemImage: "doc.viewfinder") }
            }
            Button { importRequest = .pdf } label: { Label("Aus PDF", systemImage: "doc.text") }
        } label: { Image(systemName: "plus") }
        .accessibilityLabel("Notiz hinzufügen")
    }

    private func addTypedNote() {
        editingNote = Note(subjectID: subject.id, title: "", body: "", addedAt: store.now, source: .typed)
    }

    private func addGrade() {
        editingGrade = GradeBook.newGrade(for: subject.id, halbjahr: halbjahr.wrappedValue,
                                          in: store.data, now: store.now)
    }

    private func addDeadline() {
        let tomorrow: Date = Calendar.current.date(byAdding: .day, value: 1, to: store.now) ?? store.now
        editingDeadline = Deadline(subjectID: subject.id, title: "", kind: .abgabe, due: tomorrow)
    }

    private var termine: some View {
        let items = store.deadlines(for: subject.id).sorted { ($0.done ? 1 : 0, $0.due) < ($1.done ? 1 : 0, $1.due) }
        return List {
            if items.isEmpty {
                Text("Noch keine Termine in \(subject.name).").foregroundStyle(Palette.muted)
                    .listRowBackground(Palette.card)
            }
            ForEach(items) { d in
                DeadlineRow(deadline: d, showSubject: false)
                    .contentShape(Rectangle())
                    .onTapGesture { editingDeadline = d }
                    .listRowBackground(Palette.card)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var notizen: some View {
        let notes = store.notes(for: subject.id)
        return List {
            if notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Noch keine Notizen").font(.headline)
                    Text("Schreib Hefteinträge ab, füg Text ein oder hol ihn aus Fotos und PDFs (über +). Unter „Fragen“ wird dann genau darin gesucht.")
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }
                .padding(.vertical, 6)
                .listRowBackground(Palette.card)
            }
            ForEach(notes) { n in
                Button { editingNote = n } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(n.title.isEmpty ? "Ohne Titel" : n.title).font(.headline).foregroundStyle(Palette.ink)
                        if let origin = originLabel(n) {
                            Text(origin).font(.caption).foregroundStyle(Palette.muted)
                        }
                        Text(n.body).font(.subheadline).foregroundStyle(Palette.muted).lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(Palette.card)
            }
            .onDelete { idx in for i in idx { store.deleteNote(notes[i].id) } }
        }
        .scrollContentBackground(.hidden)
    }
}

private func originLabel(_ n: Note) -> String? {
    let pages = (n.pageCount ?? 0) > 1 ? " · \(n.pageCount ?? 0) Seiten" : ""
    switch n.source {
    case .pdf: return "Aus PDF" + pages
    case .photo: return "Aus Foto" + pages
    case .scan: return "Gescannt" + pages
    default: return nil
    }
}

struct NoteEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var note: Note
    private let originalBody: String
    /// Extra line from the import, e.g. which PDF pages were not read.
    private let notice: String?

    init(note: Note, notice: String? = nil) {
        _note = State(initialValue: note)
        originalBody = note.body
        self.notice = notice
    }

    /// Shown above recognised text: where it came from, and on first import a hint to check it.
    private var originHint: String? {
        guard let origin = originLabel(note) else { return nil }
        guard !store.data.notes.contains(where: { $0.id == note.id }) else { return origin }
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
                Divider()
                TextEditor(text: $note.body)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 15)
                    .overlay(alignment: .topLeading) {
                        if note.body.isEmpty {
                            Text("Text einfügen oder abtippen. Jede Zeile wird einzeln durchsucht.")
                                .foregroundStyle(Palette.muted)
                                .padding(.horizontal, 20).padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .background(Palette.card)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        var saved = note
                        saved.keepPageMapIfLinesUnchanged(from: originalBody)
                        store.upsert(saved)
                        dismiss()
                    }
                        .disabled(note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct AddSubjectView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var aliases = ""

    private let suggestions = ["Mathe", "Deutsch", "Englisch", "Biologie", "Chemie", "Physik", "Geschichte",
                               "Informatik", "Erdkunde", "Gemeinschaftskunde", "Französisch", "Spanisch", "Latein",
                               "Kunst", "Musik", "Sport", "Religion", "Ethik", "Wirtschaft"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, z. B. Mathe LK", text: $name)
                    TextField("Andere Namen im Kalender (optional)", text: $aliases)
                } footer: {
                    Text("Mit Komma trennen, z. B. „Mathematik, M-LK“. Damit ordnet der Import Termine aus Moodle oder WebUntis dem Fach zu.")
                }
                let taken = Set(store.data.subjects.map { $0.name.lowercased() })
                let open = suggestions.filter { !taken.contains($0.lowercased()) }
                if !open.isEmpty {
                    Section("Vorschläge") {
                        FlowRow(items: open) { s in
                            Button(s) { store.addSubject(name: s, aliases: []) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("Fach anlegen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fertig") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anlegen") {
                        let list = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        store.addSubject(name: name, aliases: list)
                        name = ""; aliases = ""
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Name and calendar names of one subject.
struct EditSubjectView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subject: Subject
    @State private var name: String
    @State private var aliases: String

    init(subject: Subject) {
        self.subject = subject
        _name = State(initialValue: subject.name)
        _aliases = State(initialValue: subject.aliases.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Andere Namen im Kalender", text: $aliases)
                } footer: {
                    Text("Mit Komma trennen, z. B. „Mathematik, M-LK“. So heißt das Fach in Moodle oder WebUntis. Gilt ab dem nächsten Import.")
                }
            }
            .navigationTitle("Fach bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        let list = aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        store.updateSubject(subject.id, name: name, aliases: list)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Wraps buttons onto as many lines as needed.
struct FlowRow<Content: View>: View {
    let items: [String]
    let content: (String) -> Content

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { content($0) }
        }
        .padding(.vertical, 4)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}
