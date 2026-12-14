import SwiftUI
import WohnflaecheCore

@main
struct WohnflaecheApp: App {
    @State private var store: Store
    private let scene: String?

    init() {
        let args = ProcessInfo.processInfo.arguments
        var scene: String? = nil
        if let i = args.firstIndex(of: "-screenshotScene"), i + 1 < args.count { scene = args[i + 1] }
        self.scene = scene
        if let scene {
            // Fixed moment for screenshots: Saturday 12 Dec 2026, 16:20 in Germany.
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
            let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 16, minute: 20)) ?? Date()
            var sample = SampleData.flat(now: now)
            // "flatbv": the same flat calculated under the II. BV (contract before 2004).
            if scene == "flatbv" { sample.method = .zweiteBV }
            let data = scene == "empty" ? AppData() : AppData(flats: [sample])
            _store = State(initialValue: Store(memory: data, fixedNow: now))
        } else {
            _store = State(initialValue: Store())
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(initialPath: RootView.path(for: scene, data: store.data))
                .environment(store)
                .tint(Palette.accent)
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @State private var path: [Route]

    init(initialPath: [Route]) {
        _path = State(initialValue: initialPath)
    }

    /// Screenshot scenes open straight on the page they show.
    static func path(for scene: String?, data: AppData) -> [Route] {
        guard let flat = data.flats.first else { return [] }
        switch scene {
        case "flat", "flatbv": return [.flat(flat.id)]
        case "room":
            let room = flat.rooms.first { !$0.slopes.isEmpty } ?? flat.rooms.first
            return room.map { [.flat(flat.id), .room(flat: flat.id, room: $0.id)] } ?? [.flat(flat.id)]
        case "report": return [.flat(flat.id), .report(flat.id)]
        default: return []
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.isSample { SampleBar(path: $path) }
            NavigationStack(path: $path) {
                HomeView(path: $path)
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .flat(let id): FlatView(flatID: id)
                        case .room(let flatID, let roomID): RoomDetailView(flatID: flatID, roomID: roomID)
                        case .report(let id): ReportView(flatID: id)
                        }
                    }
            }
            .alert("Gespeicherte Daten", isPresented: loadProblemShown) {
                Button("OK", role: .cancel) { store.loadProblem = nil }
            } message: {
                Text(store.loadProblem ?? "")
            }
        }
        .background(Palette.paper)
        .alert("Nicht gespeichert", isPresented: saveProblemShown) {
            Button("OK", role: .cancel) { store.saveProblem = nil }
        } message: {
            Text(store.saveProblem ?? "")
        }
    }

    private var loadProblemShown: Binding<Bool> {
        Binding(get: { store.loadProblem != nil }, set: { if !$0 { store.loadProblem = nil } })
    }

    private var saveProblemShown: Binding<Bool> {
        Binding(get: { store.saveProblem != nil }, set: { if !$0 { store.saveProblem = nil } })
    }
}

/// Shown while the example is open: it lives only in memory, and one tap goes back to the empty start.
private struct SampleBar: View {
    @Environment(Store.self) private var store
    @Binding var path: [Route]

    var body: some View {
        HStack(spacing: 12) {
            Text("Beispielwohnung. Nichts davon wird gespeichert.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Beispiel beenden") {
                path = []
                store.endSample()
            }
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
