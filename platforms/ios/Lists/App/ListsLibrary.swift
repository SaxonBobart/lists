import Foundation
import Observation

/// The app, alert actions and shortcuts must wait for the same load and use
/// the same ordered writer. An early second call to ItemStore.bootstrap()
/// alone would return while the first call was still reading the library.
@MainActor
final class ListsLibrary {
    static let shared = makeDefault()
    let store: ItemStore
    let openings: LibraryOpenings
    private var startup: Task<Void, Error>?
    private let seedExamples: Bool
    private let prepareSamples: (@MainActor () async throws -> Void)?

    init(store: ItemStore, openings: LibraryOpenings = LibraryOpenings(),
         seedExamples: Bool = false, prepareSamples: (@MainActor () async throws -> Void)? = nil) {
        self.store = store
        self.openings = openings
        self.seedExamples = seedExamples
        self.prepareSamples = prepareSamples
    }

    private static func makeDefault() -> ListsLibrary {
        let root = StorageRoot.defaultListsDirectory()
        var seedExamples = false
        var samples: (@MainActor () async throws -> Void)?
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing-reset-data") {
            try? FileManager.default.removeItem(at: root)
        }
        if arguments.contains("--reminder-sample-data") {
            samples = { try await SampleData.prepareLinkedSamples(at: root, snoozedAt: .now) }
        } else if arguments.contains("--linked-document-sample-data") {
            samples = { try await SampleData.prepareLinkedSamples(at: root) }
        } else if arguments.contains("--attachment-sample-data") {
            samples = { try await SampleData.prepareAttachmentSamples(at: root) }
        } else {
            seedExamples = StorageRoot.sampleDirectory(in: arguments) != nil
        }
        #endif
        return ListsLibrary(store: ItemStore(store: FileStore(root: root)),
                            openings: LibraryOpenings(defaults: .standard),
                            seedExamples: seedExamples, prepareSamples: samples)
    }

    func prepare() async throws {
        if let startup { return try await startup.value }
        let load = Task { @MainActor [store, seedExamples, prepareSamples] in
            try await prepareSamples?()
            try await store.bootstrap(seedingExamplesIfEmpty: seedExamples)
        }
        startup = load
        try await load.value
    }

    func handle(_ response: ReminderResponse) async {
        switch response {
        case .open(let id):
            // The root consumes this only once the live library is visible.
            openings.request(.document(id, heading: nil))
        case .snooze(let receipt, let delay):
            do {
                try await prepare()
                let scheduled = try await store.snooze(receipt, by: delay)
                if !scheduled { openings.warn(.snoozeFailed(receipt.itemID)) }
            } catch {
                openings.warn(.snoozeFailed(receipt.itemID))
            }
        case .complete(let receipt):
            do {
                try await prepare()
                try await store.completeFromReminder(receipt)
            } catch {
                openings.warn(.completionFailed(receipt.itemID))
            }
        }
    }
}

enum LibraryPage: Hashable, Sendable {
    case today, calendar
}

@Observable @MainActor
final class LibraryOpenings {
    enum Destination: Equatable, Sendable {
        case document(UUID, heading: String?)
        case page(LibraryPage)
        case capture(Item.ItemType)
    }

    enum Notice: Hashable, Sendable {
        case unavailable, noLists
        case completionFailed(UUID)
        case snoozeFailed(UUID)

        var itemID: UUID? {
            switch self {
            case .unavailable, .noLists: nil
            case .completionFailed(let id), .snoozeFailed(let id): id
            }
        }

        var title: String {
            switch self {
            case .unavailable: "Item Unavailable"
            case .noLists: "No Lists Available"
            case .completionFailed: "Couldn’t Mark Complete"
            case .snoozeFailed: "Couldn’t Confirm the Reminder"
            }
        }

        var message: String {
            switch self {
            case .noLists:
                "Create a list or restore one from Recently Deleted before adding an item."
            case .unavailable:
                "This item is missing or in Recently Deleted."
            case .snoozeFailed:
                "The item may have changed, or Lists couldn’t confirm the new alert. Check the reminder before relying on it."
            case .completionFailed:
                "The item may have changed since the reminder was sent, or the update couldn’t be saved. Check the current item before trying again."
            }
        }
    }

    struct Request: Equatable, Identifiable, Sendable {
        let id = UUID()
        let destination: Destination
    }

    private(set) var pending: Request?
    private(set) var notice: Notice?

    // A background alert action may be the only reason this process ran.
    // Keep the last unresolved failure across termination, without its text.
    private let defaults: UserDefaults?
    private static let failedItemKey = "lists.reminder.unresolved"

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let value = defaults?.string(forKey: Self.failedItemKey) {
            if let id = UUID(uuidString: value) {
                notice = .completionFailed(id)
            } else if value.hasPrefix("later."), let id = UUID(uuidString: String(value.dropFirst(6))) {
                notice = .snoozeFailed(id)
            }
        }
    }

    func request(_ destination: Destination) { pending = Request(destination: destination) }

    func warn(_ notice: Notice) {
        switch notice {
        case .completionFailed(let id): defaults?.set(id.uuidString, forKey: Self.failedItemKey)
        case .snoozeFailed(let id): defaults?.set("later." + id.uuidString, forKey: Self.failedItemKey)
        case .unavailable, .noLists: break
        }
        self.notice = notice
    }

    func clearNotice() {
        defaults?.removeObject(forKey: Self.failedItemKey)
        notice = nil
    }

    func take(_ id: UUID) -> Destination? {
        guard let pending, pending.id == id else { return nil }
        self.pending = nil
        return pending.destination
    }

    /// Only navigation and blank drafts. A URL cannot save, complete,
    /// edit, delete or import anything.
    func open(_ url: URL) {
        if let route = ListsRoute(url: url) {
            switch route {
            case .today: request(.page(.today))
            case .calendar: request(.page(.calendar))
            case .newTask: request(.capture(.task))
            case .newNote: request(.capture(.note))
            case .newEvent: request(.capture(.event))
            }
            return
        }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "lists", parts.host == "item",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil,
              let id = DocumentMarkdownIndex.itemId(from: url),
              parts.percentEncodedPath.lowercased() == "/" + id.uuidString.lowercased(),
              (parts.percentEncodedFragment?.utf8.count ?? 0) <= 4096 else { return }
        request(.document(id, heading: DocumentMarkdownIndex.heading(from: url)))
    }
}
