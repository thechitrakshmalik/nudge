import SwiftUI

@main
struct PagerApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { await model.start() }
                .onChange(of: scenePhase) { _, phase in
                    // Coming back to the app should show the truth immediately,
                    // not whatever the last poll happened to catch.
                    if phase == .active {
                        Task { await model.refresh() }
                    }
                }
        }
    }
}
