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
            RootView(initialTab: RootView.tab(for: scene), openSubjectChat: scene == "chat")
                .environment(store)
                .tint(Palette.accent)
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
    let openSubjectChat: Bool

    init(initialTab: Tab, openSubjectChat: Bool) {
        _selection = State(initialValue: initialTab)
        self.openSubjectChat = openSubjectChat
    }

    static func tab(for scene: String?) -> Tab {
        switch scene {
        case "subjects", "chat": return .subjects
        case "deadlines": return .deadlines
        default: return .overview
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.isSample { SampleBar() }
            tabs
        }
        .task { await store.refreshCalendarIfDue() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, store.fixedNow == nil { BackgroundRefresh.schedule() }
            guard phase == .active else { return }
            Task { await store.refreshCalendarIfDue() }
            store.publishWidgetSnapshot()
        }
        .onOpenURL { url in
            guard let id = DeepLink.deadlineID(from: url) else { return }
            selection = .deadlines
            store.requestedDeadline = id
        }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            OverviewView()
                .tabItem { Label("Übersicht", systemImage: "house") }
                .tag(Tab.overview)
            SubjectsView(openFirstChat: openSubjectChat)
                .tabItem { Label("Fächer", systemImage: "books.vertical") }
                .tag(Tab.subjects)
            DeadlinesView()
                .tabItem { Label("Termine", systemImage: "calendar") }
                .tag(Tab.deadlines)
        }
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
