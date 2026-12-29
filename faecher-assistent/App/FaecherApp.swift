import SwiftUI
import FaecherCore

@main
struct FaecherApp: App {
    @State private var store: Store
    private let scene: String?

    init() {
        let args = ProcessInfo.processInfo.arguments
        var scene: String? = nil
        if let i = args.firstIndex(of: "-screenshotScene"), i + 1 < args.count { scene = args[i + 1] }
        self.scene = scene
        if scene != nil {
            // Fixed moment for screenshots: Thursday 10 Dec 2026, 16:20.
            let cal = Schedule.germanCalendar()
            let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 16, minute: 20))!
            _store = State(initialValue: Store(sample: true, fixedNow: now))
        } else {
            let store = Store()
            _store = State(initialValue: store)
            BackgroundRefresh.store = store
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(initialTab: RootView.tab(for: scene), openSubjectPart: RootView.subjectPart(for: scene),
                     showImportPreview: scene == "noteimport", noteScene: scene)
                .environment(store)
                .tint(Palette.accent)
                .task {
                    // Screenshot scene "ask": a real question, answered by whatever this device can run.
                    #if DEBUG
                    if scene == "ticked", let open = store.data.deadlines.first(where: { $0.title.hasPrefix("Protokoll") }) {
                        store.tickOffFromOverview(open)
                    }
                    #endif
                    #if DEBUG
                    if scene == "selftest" { await SelfTest.run() }
                    // A PDF opened to write on, zoomed in: print, strokes and paper have to lie on each other.
                    if scene == "heftpdf", let first = store.data.subjects.first,
                       let n = store.addNotebook(subject: first.id, pdf: SelfTest.worksheet(pages: 4), title: "Übungsblatt Tangenten") {
                        store.inkChanged(SampleInk.worksheetAnswer, page: n.notebook!.pages[0].id, note: n.id)
                        store.openNote = n
                    }
                    // Scene "heftfrage": the example's strokes are really read, then a question is asked about them.
                    if scene == "heftfrage", let first = store.data.subjects.first {
                        await store.finishReading(atMost: .seconds(30))
                        let read = store.data.notes.first { $0.isNotebook }?.notebook?.pages.first?.handwriting ?? ""
                        try? read.write(to: URL.documentsDirectory.appending(path: "handwriting.txt"), atomically: true, encoding: .utf8)
                        await store.ask("Wie stelle ich die Gleichung der Tangente auf?", subject: first)
                        await store.ask("Und was muss ich dabei einsetzen?", subject: first)
                    }
                    #endif
                    guard scene == "ask", let first = store.data.subjects.first else { return }
                    #if DEBUG
                    await ModelLog.probe()
                    #endif
                    await store.ask("Welchen Fehler macht man bei der Kettenregel oft?", subject: first)
                }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
    }
}

struct RootView: View {
    enum Tab: Hashable { case overview, subjects, deadlines }

    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State var selection: Tab
    /// Screenshot scenes "chat" and "grades": the first subject opens on that part.
    let openSubjectPart: SubjectDetailView.Part?
    /// Screenshot scene: the check-before-saving sheet after a PDF import, with sample recognised text.
    let showImportPreview: Bool
    /// Screenshot scenes "heft", "heftzoom" and "notiz": open the example notebook or a formatted note.
    let noteScene: String?
    @State private var previewDraft: Note?
    @State private var previewNotebook: Note?
    @State private var incoming: IncomingPDF?

    init(initialTab: Tab, openSubjectPart: SubjectDetailView.Part?, showImportPreview: Bool = false, noteScene: String? = nil) {
        self.noteScene = noteScene
        _selection = State(initialValue: initialTab)
        self.openSubjectPart = openSubjectPart
        self.showImportPreview = showImportPreview
    }

    private func samplePreview() -> Note? {
        guard let ma = store.data.subjects.first else { return nil }
        let pages = [
            "Analysis Q1 · Herr Albrecht\nAbleitungsregeln im Überblick\nPotenzregel: f(x) = xⁿ ⇒ f'(x) = n·xⁿ⁻¹\n1",
            "Analysis Q1 · Herr Albrecht\nKettenregel\nFür f(x) = u(v(x)) gilt f'(x) = u'(v(x)) · v'(x).\nMerksatz: äußere Ablei-\ntung mal innere Ableitung.\n2",
            "Analysis Q1 · Herr Albrecht\nBeispiel: f(x) = (3x² + 1)⁴\nf'(x) = 4·(3x² + 1)³ · 6x = 24x·(3x² + 1)³\n3",
        ]
        let cleaned = TextCleanup.clean(pages: pages)
        return Note(subjectID: ma.id, title: "Folien Analysis", body: cleaned.text, addedAt: store.now,
                    source: .pdf, pageCount: pages.count, pageStarts: cleaned.pageStarts)
    }

    static func tab(for scene: String?) -> Tab {
        switch scene {
        case "subjects", "chat", "ask", "grades", "noteimport", "notizen", "heft", "heftzoom", "heftpdf", "heftfrage", "notiz": return .subjects
        case "deadlines": return .deadlines
        default: return .overview
        }
    }

    static func subjectPart(for scene: String?) -> SubjectDetailView.Part? {
        switch scene {
        case "chat", "ask", "heftfrage": return .fragen
        case "notizen", "heft", "heftzoom", "heftpdf", "notiz": return .notizen
        case "grades": return .noten
        default: return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.isReadOnly { ReadOnlyBar() }
            if store.isSample { SampleBar() }
            tabs
        }
        .background { TabShortcuts(selection: $selection) }
        .task {
            store.readPendingPages()
            await store.refreshCalendarIfDue()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.savePending() }
            if phase == .background, store.fixedNow == nil { BackgroundRefresh.schedule() }
            guard phase == .active else { return }
            store.reloadIfNeeded()
            Task { await store.refreshCalendarIfDue() }
            store.publishWidgetSnapshot()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            store.reloadIfNeeded()
        }
        .sheet(item: $previewDraft) { NoteEditor(note: $0).bigOnPad() }
        .fullScreenCover(item: $previewNotebook) { NotebookView(noteID: $0.id, startZoom: noteScene == "heftzoom" ? 2.6 : nil) }
        .alert("Gespeicherte Daten", isPresented: loadProblemShown) {
            Button("OK", role: .cancel) { store.loadProblem = nil }
        } message: {
            Text(store.loadProblem ?? "")
        }
        .noteViewer(Binding(get: { store.openNote }, set: { store.openNote = $0 }), startZoom: noteScene == "heftpdf" ? 2.2 : nil)
        .sheet(item: $incoming) { pdf in
            SubjectPicker(pdf: pdf) { subject in
                incoming = nil
                let new = store.addNotebook(subject: subject, pdf: pdf.data, title: pdf.title)
                if new == nil { store.loadProblem = "Das PDF ließ sich nicht öffnen. Ist es mit einem Passwort geschützt?" }
                // The picker has to be gone before the notebook can open.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    store.openNote = new
                }
            }
        }
        .onAppear {
            if showImportPreview { previewDraft = samplePreview() }
            switch noteScene {
            case "heft", "heftzoom": previewNotebook = store.data.notes.first { $0.isNotebook }
            case "notiz": previewDraft = store.data.notes.first { $0.format != nil }
            default: break
            }
        }
        .onOpenURL { url in
            if url.isFileURL { receive(url); return }
            guard let id = DeepLink.deadlineID(from: url) else { return }
            // Whatever sheet is open (a note, the import) would hide the deadline: close it first.
            let open = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
                .first { $0.presentedViewController != nil }
            selection = .deadlines
            if let open {
                open.dismiss(animated: true) { store.requestedDeadline = id }
            } else {
                store.requestedDeadline = id
            }
        }
    }

    /// "Öffnen in" from Safari, Files, Mail or Moodle: a PDF to write on. It only needs a subject.
    private func receive(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        let raw = try? Data(contentsOf: url)
        if ok { url.stopAccessingSecurityScopedResource() }
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        guard let raw else { store.loadProblem = "Die Datei ließ sich nicht öffnen."; return }
        guard !store.data.subjects.isEmpty else { store.loadProblem = "Leg zuerst ein Fach an, dann kannst du das PDF dort öffnen."; return }
        store.savePending()
        store.openNote = nil
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            incoming = IncomingPDF(title: url.deletingPathExtension().lastPathComponent, data: raw)
        }
    }

    private var loadProblemShown: Binding<Bool> {
        Binding(get: { store.loadProblem != nil }, set: { if !$0 { store.loadProblem = nil } })
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            OverviewView(openSubjects: { selection = .subjects })
                .tabItem { Label("Übersicht", systemImage: "house") }
                .tag(Tab.overview)
            SubjectsView(openFirstPart: openSubjectPart)
                .tabItem { Label("Fächer", systemImage: "books.vertical") }
                .tag(Tab.subjects)
            DeadlinesView()
                .tabItem { Label("Termine", systemImage: "calendar") }
                .tag(Tab.deadlines)
        }
    }
}

private struct IncomingPDF: Identifiable {
    let id = UUID()
    let title: String
    let data: Data
}

private struct SubjectPicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let pdf: IncomingPDF
    let pick: (UUID) -> Void

    var body: some View {
        NavigationStack {
            List(store.data.subjects) { s in
                Button { pick(s.id) } label: {
                    HStack(spacing: 12) {
                        SubjectTag(subject: s)
                        Text(s.name).foregroundStyle(Palette.ink)
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                Text("„\(pdf.title)“ wird ein Heft zum Hineinschreiben. In welches Fach?")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }
            .navigationTitle("PDF öffnen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// ⌘1, ⌘2, ⌘3 with a keyboard on the iPad.
private struct TabShortcuts: View {
    @Binding var selection: RootView.Tab

    var body: some View {
        Group {
            Button("Übersicht") { selection = .overview }.keyboardShortcut("1", modifiers: .command)
            Button("Fächer") { selection = .subjects }.keyboardShortcut("2", modifiers: .command)
            Button("Termine") { selection = .deadlines }.keyboardShortcut("3", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// Shown while the saved data comes from a newer version of the app and nothing can be saved.
private struct ReadOnlyBar: View {
    var body: some View {
        Text("Daten aus einer neueren Version der App: nur ansehen. Änderungen werden nicht gespeichert.")
            .font(.footnote)
            .foregroundStyle(Palette.alert)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Palette.card)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.rule).frame(height: 0.5) }
    }
}

/// Shown while the example is open: it lives only in memory, and one tap goes back to the empty start.
private struct SampleBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            Text("Beispieldaten. Nichts davon wird gespeichert.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Beispiel beenden") { store.endSample() }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.rule).frame(height: 0.5) }
    }
}
