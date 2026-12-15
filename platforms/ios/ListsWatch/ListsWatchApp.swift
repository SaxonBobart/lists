import SwiftUI

@main
struct ListsWatchApp: App {
    @State private var library = WatchLibrary.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                WatchDayView(library: library)
            }
            .onChange(of: phase, initial: true) { _, value in
                if value == .active { library.refresh() }
            }
        }
        .backgroundTask(.watchConnectivity) {
            await WatchLibrary.shared.backgroundRefresh()
        }
    }
}
