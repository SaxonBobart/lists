import AppIntents
import OSLog
import SwiftUI
import UIKit

@main
struct ListsApp: App {
    private static let logger = Logger(subsystem: "io.github.saxonbobart.lists", category: "bootstrap")

    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingWriteFlusher = PendingWriteFlusher()
    @UIApplicationDelegateAdaptor private var notificationDelegate: ListsNotificationDelegate
    private let library = ListsLibrary.shared

    init() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        PhoneWatchSession.shared.start()
        TelevisionSharing.shared.start(onLaunch: true)
        #endif
        let shortcuts = ShortcutLibrary(library: library)
        AppDependencyManager.shared.add(dependency: shortcuts)
        let routes = ListsRouteHandler { [library] route in library.openings.open(route.url) }
        AppDependencyManager.shared.add(dependency: routes)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(store: library.store)
                .environment(library.openings)
                .onOpenURL { library.openings.open($0) }
                .fontDesign(.default)
                .task {
                    do {
                        try await library.prepare()
                    } catch {
                        // Keep the app from hanging on the loading screen. A
                        // user-visible recovery surface belongs in Settings.
                        Self.logger.error("Lists.bootstrap failed: \(String(describing: error), privacy: .private)")
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    #if os(iOS) && !targetEnvironment(macCatalyst)
                    if phase == .active {
                        PhoneWatchSession.shared.publishSoon()
                        TelevisionSharing.shared.start()
                    } else if phase == .background {
                        TelevisionSharing.shared.stopDisplaying()
                    }
                    #endif
                    guard phase == .inactive else { return }
                    pendingWriteFlusher.flush(store: library.store)
                }
        }
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1152, height: 768)
        #elseif os(visionOS)
        .defaultSize(width: 1240, height: 820)
        #endif
        .commands { ListsCommands(openings: library.openings) }
    }

    /// Retained editor writes are memory-backed until FileStore accepts them.
    /// Ask iOS for a short, balanced background execution window as the scene
    /// becomes inactive so suspension cannot routinely strand the last edit.
    @MainActor
    private final class PendingWriteFlusher {
        private var identifier: UIBackgroundTaskIdentifier = .invalid
        private var flushTask: Task<Void, Never>?

        func flush(store: ItemStore) {
            guard flushTask == nil else { return }
            let application = UIApplication.shared
            identifier = application.beginBackgroundTask(
                withName: "Finish pending Lists writes"
            ) { [weak self] in
                guard let self else { return }
                ListsApp.logger.error("Background time expired while saving pending edits")
                self.flushTask?.cancel()
                self.endBackgroundAssertion()
            }

            flushTask = Task { @MainActor [weak self] in
                defer {
                    self?.flushTask = nil
                    self?.endBackgroundAssertion()
                }
                do {
                    try await store.flushPendingWrites()
                } catch {
                    ListsApp.logger.error("""
                        Lists could not flush pending edits while becoming inactive: \
                        \(String(describing: error), privacy: .private)
                        """)
                }
            }
        }

        private func endBackgroundAssertion() {
            guard identifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }
    }
}
