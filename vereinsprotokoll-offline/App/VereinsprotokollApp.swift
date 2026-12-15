import SwiftUI
import VereinsprotokollCore

enum Route: Hashable {
    case meeting(UUID)
    case recording(UUID)
    case review(meeting: UUID, item: UUID)
    case protocolPreview(UUID)
    case settings
}

@main
struct VereinsprotokollApp: App {
    @State private var store: Store
    @State private var transcriber = Transcriber()
    @Environment(\.scenePhase) private var scenePhase
    private let scene: String?

    init() {
        let args = ProcessInfo.processInfo.arguments
        var scene: String? = nil
        if let i = args.firstIndex(of: "-screenshotScene"), i + 1 < args.count { scene = args[i + 1] }
        self.scene = scene
        if let scene {
            // Fixed moment for screenshots: Tuesday 15 Dec 2026, 16:20 in Germany.
            let now = GermanFormat.day(2026, 12, 15, hour: 16, minute: 20)
            let store = Store(memory: RootView.data(for: scene, now: now), fixedNow: now)
            if scene == "recording" {
                // 50 minutes in, during "Wahl des Kassenwarts" (TOP 5).
                store.demoRecording = (elapsed: 3012, index: 4)
            }
            _store = State(initialValue: store)
        } else {
            _store = State(initialValue: Store())
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(initialPath: RootView.path(for: scene))
                .environment(store)
                .environment(transcriber)
                .tint(Palette.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.saveNow() }
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @State private var path: [Route]

    init(initialPath: [Route]) {
        _path = State(initialValue: initialPath)
    }

    static func data(for scene: String, now: Date) -> AppData {
        switch scene {
        case "empty":
            return AppData(settings: AppSettings())
        case "recording":
            return AppData(meetings: [SampleData.meeting(stage: .geplant, now: now)], settings: SampleData.settings)
        case "review":
            return AppData(meetings: [SampleData.meeting(stage: .pruefen, now: now)], settings: SampleData.settings)
        case "protocol":
            return AppData(meetings: [SampleData.meeting(stage: .fertig, now: now)], settings: SampleData.settings)
        default:
            return SampleData.data(now: now)
        }
    }

    /// Screenshot scenes open straight on the page they show.
    static func path(for scene: String?) -> [Route] {
        let id = SampleData.meetingID
        switch scene {
        case "recording": return [.meeting(id), .recording(id)]
        case "review": return [.meeting(id), .review(meeting: id, item: SampleData.itemID(6))]
        case "protocol": return [.meeting(id), .protocolPreview(id)]
        case "settings": return [.settings]
        default: return []
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack(path: $path) {
                MeetingListView(path: $path)
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .meeting(let id): MeetingView(meetingID: id, path: $path)
                        case .recording(let id): RecordingView(meetingID: id)
                        case .review(let m, let item): ReviewView(meetingID: m, itemID: item, path: $path)
                        case .protocolPreview(let id): ProtocolView(meetingID: id, path: $path)
                        case .settings: SettingsView()
                        }
                    }
            }
            .alert("Gespeicherte Daten", isPresented: shown(\.loadProblem)) {
                Button("OK", role: .cancel) { store.loadProblem = nil }
            } message: {
                Text(store.loadProblem ?? "")
            }
        }
        .alert("Nicht gespeichert", isPresented: shown(\.saveProblem)) {
            Button("OK", role: .cancel) { store.saveProblem = nil }
        } message: {
            Text(store.saveProblem ?? "")
        }
    }

    private func shown(_ key: ReferenceWritableKeyPath<Store, String?>) -> Binding<Bool> {
        Binding(get: { store[keyPath: key] != nil }, set: { if !$0 { store[keyPath: key] = nil } })
    }
}
