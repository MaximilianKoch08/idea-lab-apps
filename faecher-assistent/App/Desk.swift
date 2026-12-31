import SwiftUI
import FaecherCore

/// One half of the screen (iPad): a file, or the assistant of a subject (or of all, `Subject.everything`).
enum DeskItem: Identifiable, Equatable {
    /// The note itself, because a new typed one is stored only once something is in it.
    case note(Note)
    case questions(UUID)

    var id: String {
        switch self {
        case .note(let n): return n.id.uuidString
        case .questions(let s): return "fragen-" + s.uuidString
        }
    }
}

/// What a file on the screen can do with the space around it.
struct DeskControls {
    var close: (() -> Void)?
    var isSplit = false
    /// nil: no room beside it (iPhone), or it is taken.
    var openBeside: (() -> Void)?
    /// Shows a file next to this one, from a source line under an answer.
    var show: ((UUID, Int?) -> Void)?
    /// Puts another file in the place of this one.
    var replace: ((Note) -> Void)?
}

private struct DeskKey: EnvironmentKey { static let defaultValue = DeskControls() }
extension EnvironmentValues {
    var desk: DeskControls {
        get { self[DeskKey.self] }
        set { self[DeskKey.self] = newValue }
    }
}

/// "Fertig", or with two side by side a cross that closes just this one.
struct DeskCloseButton: View {
    @Environment(\.desk) private var desk
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { if let close = desk.close { close() } else { dismiss() } } label: {
            if desk.isSplit { Image(systemName: "xmark") } else { Text("Fertig") }
        }
        .accessibilityLabel(desk.isSplit ? "Diese Seite schließen" : "Fertig")
        .keyboardShortcut("w", modifiers: .command)
    }
}

struct DeskSplitButton: View {
    @Environment(\.desk) private var desk

    var body: some View {
        if let open = desk.openBeside {
            Button(action: open) { Image(systemName: "rectangle.split.2x1") }
                .accessibilityLabel("Daneben öffnen")
        }
    }
}

/// The iPad's full screen for files: one, or two side by side with a divider to drag. Two notebooks, a worksheet and
/// your notes, or a script and the assistant.
struct DeskView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let startZoom: CGFloat?
    @State private var items: [DeskItem]
    @State private var share: CGFloat = 0.5
    @State private var dragged: CGFloat?
    @State private var isPicking = false

    init(first: Note, beside: DeskItem? = nil, startZoom: CGFloat? = nil) {
        self.startZoom = startZoom
        _items = State(initialValue: [.note(first)] + (beside.map { [$0] } ?? []))
    }

    var body: some View {
        GeometryReader { g in
            let stacked = g.size.width < 700
            let length = stacked ? g.size.height : g.size.width
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let split = items.count > 1
            layout {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    let part = split ? (i == 0 ? share : 1 - share) : 1
                    pane(item)
                        .environment(\.horizontalSizeClass, split ? .compact : width)
                        .environment(\.desk, controls(item))
                        .frame(width: stacked ? nil : length * part, height: stacked ? length * part : nil)
                }
            }
            .overlay(alignment: .topLeading) {
                if split { divider(length: length, stacked: stacked) }
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .sheet(isPresented: $isPicking) {
            BesidePicker(subject: subject, open: Set(items.map(\.id))) { item in
                isPicking = false
                withAnimation(.snappy) { items = Array(items.prefix(1)) + [item] }
            }
        }
        // The same alert sits on the root view, which this covers.
        .alert("Speichern", isPresented: Binding(get: { store.loadProblem != nil }, set: { if !$0 { store.loadProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.loadProblem ?? "") }
    }

    private var subject: UUID? {
        items.lazy.compactMap { item in
            switch item {
            case .note(let n): return store.note(n.id)?.subjectID ?? n.subjectID
            case .questions(let s): return s
            }
        }.first
    }

    private func controls(_ item: DeskItem) -> DeskControls {
        DeskControls(close: { close(item) }, isSplit: items.count > 1,
                     openBeside: items.count == 1 ? { store.savePending(); isPicking = true } : nil,
                     show: { show($0, page: $1, from: item) },
                     replace: { new in items = items.map { $0.id == item.id ? .note(new) : $0 } })
    }

    private func close(_ item: DeskItem) {
        if items.count == 1 { dismiss() } else { withAnimation(.snappy) { items.removeAll { $0.id == item.id } } }
    }

    /// Already open: turns to the page. Otherwise it takes the other half.
    private func show(_ id: UUID, page: Int?, from item: DeskItem) {
        guard let n = store.note(id) else { return }
        store.rememberPage(page, of: n)
        if items.contains(where: { $0.id == id.uuidString }) {
            store.turnTo = page.map { PageRequest(note: id, page: $0) }
        } else {
            withAnimation(.snappy) { items = [.note(n), item] }
        }
    }

    @ViewBuilder
    private func pane(_ item: DeskItem) -> some View {
        switch item {
        case .note(let n):
            if n.isNotebook { NotebookView(noteID: n.id, startZoom: startZoom) }
            else if n.source == .file { FilePreview(noteID: n.id) }
            else { NoteEditor(note: n) }
        case .questions(let id):
            if let s = store.chatSubject(id) {
                NavigationStack {
                    ChatView(subject: s)
                        // The pen palette of the notebook beside it would cover the question field.
                        .padding(.bottom, PaletteState.shared.isVisible ? 116 : 0)
                        .background(Palette.paper)
                        .navigationTitle("Fragen zu \(s.name)")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarLeading) { DeskCloseButton() } }
                }
            }
        }
    }

    /// Moves while dragged; the pages lay themselves out once, when it is let go.
    private func divider(length: CGFloat, stacked: Bool) -> some View {
        let at = length * (dragged ?? share)
        return ZStack {
            Rectangle().fill(Palette.rule).frame(width: stacked ? nil : 1, height: stacked ? 1 : nil)
            Capsule().fill(dragged == nil ? Palette.muted.opacity(0.55) : Palette.accent)
                .frame(width: stacked ? 44 : 5, height: stacked ? 5 : 44)
        }
        .frame(width: stacked ? nil : 22, height: stacked ? 22 : nil)
        .contentShape(Rectangle())
        .offset(x: stacked ? 0 : at - 11, y: stacked ? at - 11 : 0)
        .gesture(DragGesture(coordinateSpace: .global)
            .onChanged { v in dragged = min(max(share + (stacked ? v.translation.height : v.translation.width) / length, 0.28), 0.72) }
            .onEnded { _ in
                let to = dragged ?? share
                share = [1.0 / 3, 0.5, 2.0 / 3].min { abs($0 - to) < abs($1 - to) }!
                dragged = nil
            })
        .accessibilityElement()
        .accessibilityLabel("Trennlinie")
        .accessibilityAdjustableAction { share = $0 == .increment ? 2.0 / 3 : 1.0 / 3 }
    }
}

/// What goes into the other half.
private struct BesidePicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subject: UUID?
    let open: Set<String>
    let pick: (DeskItem) -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section {
                        ForEach([store.data.subject(subject), .everything].compactMap { $0 }.filter { !open.contains(DeskItem.questions($0.id).id) }) { s in
                            Button { pick(.questions(s.id)) } label: {
                                Label { Text("Fragen zu \(s.name)").foregroundStyle(Palette.ink) } icon: { Image(systemName: "text.bubble") }
                            }
                        }
                    }
                    ForEach(subjects) { s in
                        let files = store.notes(for: s.id).filter { !open.contains($0.id.uuidString) }
                        if !files.isEmpty {
                            Section(s.name) { ForEach(files) { n in Button { pick(.note(n)) } label: { NoteRow(note: n) } } }
                        }
                    }
                } else {
                    SearchHits(query: query, notes: store.data.notes.filter { !open.contains($0.id.uuidString) }, showsSubject: true) { n, page in
                        store.rememberPage(page, of: n)
                        pick(.note(n))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Alle Dateien durchsuchen")
            .navigationTitle("Daneben öffnen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
    }

    /// The subject one is working on first.
    private var subjects: [Subject] {
        store.data.subjects.filter { $0.id == subject } + store.data.subjects.filter { $0.id != subject }
    }
}
