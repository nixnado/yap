import SwiftUI

@main
struct YapAppleWatchApp: App {
    @StateObject private var session = WatchSessionManager()

    var body: some Scene {
        WindowGroup {
            AloWatchRootView(
                session: session,
                recorder: session.recorder,
                sensors: session.sensors
            )
        }
    }
}
