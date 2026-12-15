import Foundation
@testable import Lists

/// Builds an in-memory ItemStore against a fresh temp directory and runs
/// the seed bootstrap. Use in snapshot tests that need a populated store
/// (Sidebar, ListDetail, TodayView, smart lists).
enum TestStore {
    /// Simulator evidence remains visible to local snapshot tooling.
    /// A sandboxed app on Mac or device writes inside its own container.
    static var renderingDirectory: URL {
        #if targetEnvironment(simulator)
        URL(fileURLWithPath: "/tmp", isDirectory: true)
        #else
        FileManager.default.temporaryDirectory
        #endif
    }

    struct SilentScheduler: NotificationScheduling {
        func schedule(_ item: Item) async {}
        func cancel(_ id: UUID) async {}
    }

    @MainActor
    static func seeded() async throws -> ItemStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ListsSnapshot-\(UUID().uuidString)")
        let store = ItemStore(store: FileStore(root: root), scheduler: SilentScheduler())
        try await store.bootstrap(seedingExamplesIfEmpty: true)
        return store
    }
}
