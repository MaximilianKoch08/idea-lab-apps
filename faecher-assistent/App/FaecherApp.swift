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
        Settings.takeOverOldNames()
        if scene != nil {
            // Fixed moment for screenshots: Thursday 10 Dec 2026, 16:20.
            let cal = Schedule.germanCalendar()
            let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 16, minute: 20))!
            _store = State(initialValue: Store(sample: true, fixedNow: now))
        } else {
            #if DEBUG
            // Touch tests with the real store: nothing but these subjects.
            if let i = args.firstIndex(of: "-nurFaecher"), i + 1 < args.count { ScreenshotScenes.startOver(args[i + 1]) }
            #endif
            let store = Store()
            _store = State(initialValue: store)
            BackgroundRefresh.store = store
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(initialTab: RootView.tab(for: scene), openSubjectPart: RootView.subjectPart(for: scene), noteScene: scene)
                .environment(store)
                .tint(Palette.accent)
                .task {
                    #if DEBUG
                    if let scene { await ScreenshotScenes.run(scene, store) }
                    #endif
                }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
    }
}

struct RootView: View {
    enum Tab: Hashable { case overview, subjects, questions, deadlines }

    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State var selection: Tab
    /// Screenshot scenes "chat" and "grades": the first subject opens on that part.
    let openSubjectPart: SubjectDetailView.Part?
    /// Which screenshot scene runs, for the few that set something up in a view.
    let noteScene: String?
    @State private var incoming: IncomingFile?

    init(initialTab: Tab, openSubjectPart: SubjectDetailView.Part?, noteScene: String? = nil) {
        self.noteScene = noteScene
        _selection = State(initialValue: initialTab)
        self.openSubjectPart = openSubjectPart
    }

    static func tab(for scene: String?) -> Tab {
        switch scene {
        case nil, "overview", "ticked", "selftest": return .overview
        case "deadlines", "tag", "woche", "liste", "ohneplan", "leertag", "leerwoche", "stunde", "uni": return .deadlines
        case "alles", "verlauf", "fragen": return .questions
        default: return .subjects
        }
    }

    static func subjectPart(for scene: String?) -> SubjectDetailView.Part? {
        switch scene {
        case "chat", "ask", "heftfrage", "ki", "kieinstellungen": return .fragen
        case "grades": return .noten
        case nil, "subjects", "suche", "moodle", "moodlefertig": return nil
        default: return .dateien
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.isReadOnly { ReadOnlyBar() }
            if store.isSample { SampleBar() }
            tabs
        }
        .background(Palette.paper.ignoresSafeArea())
        .background { TabShortcuts(selection: $selection) }
        .task {
            store.deleteForGood()
            store.readPendingPages()
            await store.refreshCalendarIfDue()
            store.refreshMoodleIfDue()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.savePending() }
            if phase == .background, store.fixedNow == nil { BackgroundRefresh.schedule() }
            guard phase == .active else { return }
            store.reloadIfNeeded()
            Task { await store.refreshCalendarIfDue(); store.refreshMoodleIfDue() }
            store.publishWidgetSnapshot()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            store.reloadIfNeeded()
        }
        .alert("Fächer", isPresented: loadProblemShown) {
            Button("OK", role: .cancel) { store.loadProblem = nil }
        } message: {
            Text(store.loadProblem ?? "")
        }
        .noteViewer(Binding(get: { store.openNote }, set: { store.openNote = $0 }), beside: store.openBeside,
                    startZoom: noteScene == "heftzoom" ? 2.6 : noteScene == "heftpdf" ? 2.2 : nil)
        .sheet(isPresented: Binding(get: { store.showsMoodle }, set: { store.showsMoodle = $0 })) { MoodleView() }
        .onChange(of: store.requestedFiles) { _, id in if id != nil { selection = .subjects } }
        .sheet(item: $incoming) { file in
            SubjectPicker(file: file) { subject in
                incoming = nil
                Task {
                    let added = await store.addFile(file.url, subject: subject)
                    try? FileManager.default.removeItem(at: file.url)
                    // The picker has to be gone before the file can open.
                    try? await Task.sleep(for: .milliseconds(500))
                    switch added {
                    case .added(let n): store.open(n)
                    case .problem(let p): store.loadProblem = p
                    }
                }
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

    /// "Öffnen in" from Safari, Files, Mail or Moodle. The file only needs a subject.
    private func receive(_ url: URL) {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(url.lastPathComponent)
        let ok = url.startAccessingSecurityScopedResource()
        try? FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        let copied = (try? FileManager.default.copyItem(at: url, to: copy)) != nil
        if ok { url.stopAccessingSecurityScopedResource() }
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        guard copied else { store.loadProblem = "Die Datei ließ sich nicht öffnen."; return }
        guard !store.data.subjects.isEmpty else { store.loadProblem = "Leg zuerst ein Fach an, dann kannst du die Datei dort ablegen."; return }
        store.savePending()
        store.openNote = nil
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            incoming = IncomingFile(url: copy)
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
            SubjectsView(openFirstPart: openSubjectPart, query: noteScene == "suche" ? "ableitung" : "")
                .tabItem { Label("Fächer", systemImage: "books.vertical") }
                .tag(Tab.subjects)
            NavigationStack {
                ChatView(subject: .everything)
                    .background(Palette.paper)
                    .navigationTitle("Fragen zu \(Subject.everything.name)")
                    .navigationBarTitleDisplayMode(.inline)
            }
                .tabItem { Label("Fragen", systemImage: "text.bubble") }
                .tag(Tab.questions)
            DeadlinesView()
                .tabItem { Label("Termine", systemImage: "calendar") }
                .tag(Tab.deadlines)
        }
    }
}

private struct IncomingFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct SubjectPicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let file: IncomingFile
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
                Text("In welches Fach soll „\(file.url.lastPathComponent)“?")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }
            .navigationTitle("Datei ablegen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// ⌘1 to ⌘4 with a keyboard on the iPad.
private struct TabShortcuts: View {
    @Binding var selection: RootView.Tab

    var body: some View {
        Group {
            Button("Übersicht") { selection = .overview }.keyboardShortcut("1", modifiers: .command)
            Button("Fächer") { selection = .subjects }.keyboardShortcut("2", modifiers: .command)
            Button("Fragen") { selection = .questions }.keyboardShortcut("3", modifiers: .command)
            Button("Termine") { selection = .deadlines }.keyboardShortcut("4", modifiers: .command)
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

/// Names of what `@AppStorage` keeps must have no dot: the system reads one as a path and may never tell the screen that the
/// value changed. Until build 80 nine had one, and the switch between "Tag" and "Woche" did nothing when tapped. CI checks it.
enum Settings {
    private static let old = ["plan.hinweis.zu": "planHinweisZu", "plan.art": "planArt", "plan.dauer": "planDauer", "termine.ansicht": "termineAnsicht", "heft.finger": "heftFinger",
                              "dateien.sortierung": "dateienSortierung", "assistent.reichweite": "assistentReichweite", "assistent.breite": "assistentBreite", "assistent.offen": "assistentOffen"]

    /// What was chosen under the old name stays chosen.
    static func takeOverOldNames() {
        let d = UserDefaults.standard
        for (a, b) in old {
            guard let value = d.object(forKey: a) else { continue }
            if d.object(forKey: b) == nil { d.set(value, forKey: b) }
            d.removeObject(forKey: a)
        }
        // A touch test starts like on the first day, not with what the test before it has tapped.
        if d.bool(forKey: "ohneGemerktes") { for b in old.values { d.removeObject(forKey: b) } }
    }
}
