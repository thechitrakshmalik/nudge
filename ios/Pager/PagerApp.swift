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
                    // Read the current setting without prompting; the prompt
                    // itself waits until there is a team to justify it.
                    await model.refreshPushAuthorization()
                    await model.start()
                }
                .onChange(of: scenePhase) { _, phase in
                    // Coming back to the app should show the truth immediately,
                    // not whatever the last poll happened to catch.
                    if phase == .active {
                        Task {
                            // Coming back from the error screen is the most
                            // likely moment for the network to be working
                            // again, so retry rather than wait for a tap.
                            await model.resumeFromForeground()
                            // Notifications can be switched off in Settings
                            // while we're in the background, and an app that
                            // can't buzz has to say so.
                            await model.refreshPushAuthorization()
                        }
                    }
                }
        }
    }
}
