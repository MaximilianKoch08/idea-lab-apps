import SwiftUI
import PrueferCore

@main
struct PrueferApp: App {
    @State private var store = ExamStore()

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let scene = UserDefaults.standard.string(forKey: "screenshotScene") { SceneView(scene: scene).environment(store) }
            else { StartView().environment(store) }
            #else
            StartView().environment(store)
            #endif
        }
    }
}
