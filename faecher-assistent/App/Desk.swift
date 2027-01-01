import SwiftUI
import FaecherCore

/// What opens beside a file right away: another file, or the assistant of a subject (or of all, `Subject.everything`).
enum DeskItem: Equatable {
    case note(Note)
    case questions(UUID)
    /// The one of the file itself.
    case assistant
}

/// Whose assistant the panel on the right shows.
enum PanelPlace: Equatable {
    /// Of this open file; it may look into others.
    case file(UUID)
    case subject(UUID)
}

/// What a file on the screen can do with the space around it.
struct DeskControls {
    var close: (() -> Void)?
    var isSplit = false
    /// nil: no room beside it (iPhone), or it is taken.
    var openBeside: (() -> Void)?
    /// The assistant of this file, on and off.
    var assistant: (() -> Void)?
    var hasAssistant = false
    /// In the assistant's panel: shows a file, from a source line under an answer.
    var show: ((UUID, Int?) -> Void)?
    /// Puts another file in the place of this one.
    var replace: ((Note) -> Void)?
    /// How wide this file is on the screen.
    var width: CGFloat = .infinity
    /// The assistant lies over its lower half (iPhone): it can be scrolled, but nothing else can open.
    var isCovered = false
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

/// Opens and closes the assistant beside this file.
struct DeskAssistantButton: View {
    @Environment(\.desk) private var desk

    var body: some View {
        if let toggle = desk.assistant {
            Button(action: toggle) { Image(systemName: desk.hasAssistant ? "text.bubble.fill" : "text.bubble") }
                .accessibilityLabel(desk.hasAssistant ? "Assistent schließen" : "Assistent zu dieser Datei")
                .keyboardShortcut("j", modifiers: .command)
        }
    }
}

/// The screen for files: one, or on the iPad two side by side with a divider to drag, and the assistant in a column on
/// the right. Where that has no room (iPhone), the assistant comes as a sheet.
struct DeskView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let startZoom: CGFloat?
    @State private var files: [Note]
    @State private var panel: PanelPlace?
    /// The one that stays where only one has room.
    @State private var front: UUID
    @State private var share: CGFloat = 0.5
    @State private var dragged: CGFloat?
    @State private var draggedPanel: CGFloat?
    @State private var isPicking = false
    @State private var detent = PresentationDetent.medium
    @AppStorage("assistentBreite") private var panelWidth = 360.0
    /// Who works with the assistant beside the file finds it there in the next one too (iPad).
    @AppStorage("assistentOffen") private var staysOpen = false

    private static let leastFile: CGFloat = 330, leastPanel: CGFloat = 310, mostPanel: CGFloat = 560

    init(first: Note, beside: DeskItem? = nil, startZoom: CGFloat? = nil) {
        self.startZoom = startZoom
        var files = [first], panel: PanelPlace?
        switch beside {
        case .note(let n): files.append(n)
        case .questions(let id): panel = .subject(id)
        case .assistant: panel = .file(first.id)
        case nil:
            if UIDevice.current.userInterfaceIdiom == .pad, UserDefaults.standard.bool(forKey: "assistentOffen") { panel = .file(first.id) }
        }
        _files = State(initialValue: files)
        _panel = State(initialValue: panel)
        _front = State(initialValue: first.id)
    }

    var body: some View {
        GeometryReader { g in
            let stacked = g.size.width < 700
            let column = panel == nil || stacked ? 0 : columnWidth(in: g.size.width)
            let room = CGSize(width: g.size.width - column, height: g.size.height)
            let shown = fits(in: room, stacked) ? files : files.filter { $0.id == front }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if shown.count < files.count { tabs }
                    pages(shown, room, stacked)
                }
                if column > 0, let panel {
                    AssistantPanel(place: panel, subject: subject(of: panel), close: { withAnimation(.snappy) { self.panel = nil }; staysOpen = false }, show: { show($0, page: $1, room: room, stacked: stacked) })
                        .frame(width: column)
                        .overlay(alignment: .leading) { Rectangle().fill(Palette.rule).frame(width: 1) }
                        .transition(.move(edge: .trailing))
                }
            }
            .overlay(alignment: .topLeading) { if column > 0 { panelDivider(column, in: g.size.width) } }
            .sheet(isPresented: Binding(get: { stacked && panel != nil }, set: { if !$0, stacked { panel = nil } })) {
                if let panel {
                    AssistantPanel(place: panel, subject: subject(of: panel), close: { self.panel = nil }, show: { id, page in
                        show(id, page: page, room: room, stacked: stacked)
                        detent = .medium
                    })
                    .presentationDetents([.medium, .large], selection: $detent)
                    // The page above it can be scrolled while asking about it.
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
            }
            .sheet(isPresented: $isPicking) {
                BesidePicker(subject: store.note(files[0].id)?.subjectID ?? files[0].subjectID, open: Set(files.map(\.id))) { n in
                    isPicking = false
                    withAnimation(.snappy) {
                        files = Array(files.prefix(1)) + [n]
                        // Asked for two files: they get the room.
                        if !fits(in: room, stacked) { panel = nil }
                    }
                }
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .onChange(of: files.map(\.id), initial: true) { _, ids in store.filesOnDesk = Set(ids) }
        .onDisappear { store.filesOnDesk = [] }
        // The same alert sits on the root view, which this covers.
        .alert("Speichern", isPresented: Binding(get: { store.loadProblem != nil }, set: { if !$0 { store.loadProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.loadProblem ?? "") }
    }

    // MARK: Files

    private func pages(_ shown: [Note], _ room: CGSize, _ stacked: Bool) -> some View {
        let length = stacked ? room.height : room.width, split = shown.count > 1
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, n in
                let part = split ? (i == 0 ? share : 1 - share) : 1
                let wide = stacked ? room.width : length * part
                editor(n)
                    .environment(\.horizontalSizeClass, wide < 640 ? .compact : width)
                    .environment(\.desk, controls(n, split: split, width: wide, stacked: stacked))
                    .frame(width: stacked ? nil : length * part, height: stacked ? length * part : nil)
            }
        }
        .frame(width: room.width)
        .overlay(alignment: .topLeading) { if split { divider(length: length, stacked: stacked) } }
    }

    /// Two files are open and only one has room beside the assistant: the other one is a tap away.
    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(files) { n in
                let isShown = n.id == front, title = store.note(n.id)?.title ?? n.title
                HStack(spacing: 0) {
                    Button {
                        store.savePending()
                        front = n.id
                        if case .file = panel { panel = .file(n.id) }
                    } label: {
                        Label(title.isEmpty ? "Ohne Titel" : title, systemImage: n.symbol).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(isShown ? .isSelected : [])
                    Button { close(n, split: true) } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)).frame(width: 36, height: 36).contentShape(Rectangle()) }
                        .accessibilityLabel("\(title) schließen")
                }
                .foregroundStyle(isShown ? Palette.ink : Palette.muted)
                .background(isShown ? Palette.card : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .font(.footnote.weight(.medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Palette.paper)
    }

    @ViewBuilder
    private func editor(_ n: Note) -> some View {
        if n.isNotebook { NotebookView(noteID: n.id, startZoom: startZoom) }
        else if n.source == .file { FilePreview(noteID: n.id) }
        // `n` is from when it was opened. An editor that was out of sight for the assistant must go on with what was written since.
        else { NoteEditor(note: store.note(n.id) ?? n) }
    }

    /// Two files, or a second one beside the first, have room.
    private func fits(in room: CGSize, _ stacked: Bool) -> Bool { files.count < 2 || stacked || room.width / 2 >= Self.leastFile }

    private func controls(_ n: Note, split: Bool, width: CGFloat, stacked: Bool) -> DeskControls {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        return DeskControls(close: { close(n, split: split) }, isSplit: split,
                            openBeside: isPad && files.count == 1 ? { store.savePending(); isPicking = true } : nil,
                            assistant: {
                                store.savePending()
                                front = n.id
                                staysOpen = panel != .file(n.id) && isPad
                                withAnimation(.snappy) { panel = panel == .file(n.id) ? nil : .file(n.id) }
                            },
                            hasAssistant: panel == .file(n.id),
                            replace: { new in
                                files = files.map { $0.id == n.id ? new : $0 }
                                if front == n.id { front = new.id }
                                if panel == .file(n.id) { panel = .file(new.id) }
                            },
                            width: width, isCovered: stacked && panel != nil)
    }

    private func close(_ n: Note, split: Bool) {
        guard split else { dismiss(); return }
        withAnimation(.snappy) {
            files.removeAll { $0.id == n.id }
            front = files[0].id
            if panel == .file(n.id) { panel = .file(front) }
        }
    }

    /// From a source line. Open already: turns to the page. Otherwise beside the file, or in its place.
    private func show(_ id: UUID, page: Int?, room: CGSize, stacked: Bool) {
        guard let n = store.note(id) else { return }
        store.rememberPage(page, of: n)
        withAnimation(.snappy) {
            if files.contains(where: { $0.id == id }) {
                store.turnTo = page.map { PageRequest(note: id, page: $0) }
            } else if files.count == 1, !stacked, room.width / 2 >= Self.leastFile {
                files.append(n)
            } else {
                store.savePending()
                let place = files.count > 1 && fits(in: room, stacked) ? files.lastIndex { panel != .file($0.id) } : files.firstIndex { $0.id == front }
                files[place ?? 0] = n
            }
            front = id
        }
    }

    // MARK: Assistant

    private func subject(of p: PanelPlace) -> UUID? {
        switch p {
        case .subject(let id): return id
        // A new typed note is stored only once something is in it.
        case .file(let id): return store.note(id)?.subjectID ?? files.first { $0.id == id }?.subjectID
        }
    }

    private func columnWidth(in all: CGFloat) -> CGFloat { min(max(panelWidth, Self.leastPanel), min(Self.mostPanel, all * 0.5)) }

    private func panelDivider(_ column: CGFloat, in all: CGFloat) -> some View {
        Grip(isDragged: draggedPanel != nil, stacked: false)
            .offset(x: all - (draggedPanel ?? column) - 11)
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { v in draggedPanel = min(max(column - v.translation.width, Self.leastPanel), min(Self.mostPanel, all * 0.5)) }
                .onEnded { _ in
                    panelWidth = draggedPanel ?? column
                    draggedPanel = nil
                })
            .accessibilityElement()
            .accessibilityLabel("Breite des Assistenten")
            .accessibilityAdjustableAction { panelWidth = min(max(column + ($0 == .increment ? 40 : -40), Self.leastPanel), Self.mostPanel) }
    }

    /// Moves while dragged; the pages lay themselves out once, when it is let go.
    private func divider(length: CGFloat, stacked: Bool) -> some View {
        let at = length * (dragged ?? share)
        return Grip(isDragged: dragged != nil, stacked: stacked)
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

private struct Grip: View {
    let isDragged: Bool
    let stacked: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(Palette.rule).frame(width: stacked ? nil : 1, height: stacked ? 1 : nil)
            Capsule().fill(isDragged ? Palette.accent : Palette.muted.opacity(0.55))
                .frame(width: stacked ? 44 : 5, height: stacked ? 5 : 44)
        }
        .frame(width: stacked ? nil : 22, height: stacked ? 22 : nil)
        .contentShape(Rectangle())
    }
}

/// The assistant beside an open file, or the chat of a subject beside one of its files.
private struct AssistantPanel: View {
    @Environment(Store.self) private var store
    let place: PanelPlace
    let subject: UUID?
    let close: () -> Void
    let show: (UUID, Int?) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if let subject = subject.flatMap(store.chatSubject) {
                    ChatView(subject: subject, file: file, isPanel: true, closePanel: close)
                        // Another file is another chat.
                        .id(file ?? subject.id)
                        .navigationTitle(file == nil ? "Fragen zu \(subject.name)" : "Assistent")
                } else {
                    ContentUnavailableView("Dieses Fach gibt es nicht mehr", systemImage: "text.bubble")
                }
            }
            .background(Palette.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.desk, DeskControls(close: close, show: show))
    }

    private var file: UUID? { if case .file(let id) = place { return id } else { return nil } }
}

/// The file for the other half.
private struct BesidePicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subject: UUID?
    let open: Set<UUID>
    let pick: (Note) -> Void
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    ForEach(subjects) { s in
                        let files = store.notes(for: s.id).filter { !open.contains($0.id) }
                        if !files.isEmpty {
                            Section(s.name) { ForEach(files) { n in Button { pick(n) } label: { NoteRow(note: n) } } }
                        }
                    }
                } else {
                    SearchHits(query: query, notes: store.data.notes.filter { !open.contains($0.id) }, showsSubject: true) { n, page in
                        store.rememberPage(page, of: n)
                        pick(n)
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
