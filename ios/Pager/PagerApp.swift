import SwiftUI

@main
struct PagerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.light)
                .task {
                    model.connectPush()
                    await model.start()
                    await model.requestNotifications()
                }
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
