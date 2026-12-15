import Foundation

/// Narrow commands shared by Shortcuts and Siri. Capture follows the
/// same title, Markdown and date rules as the in-app sheet.
@MainActor
final class ShortcutLibrary {
    struct Capture: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case task(due: Date?)
            case reminder(at: Date)
            case note
            case event(start: Date, end: Date?, allDay: Bool = false)
        }

        let kind: Kind
        var title: String
        var body: String = ""
        var listID: String?
    }

    struct Saved: Equatable, Sendable {
        let id: UUID
        let destination: String
        let delivery: Delivery

        var link: URL { DocumentMarkdownIndex.internalLinkURL(for: id) }

        enum Delivery: Equatable, Sendable {
            case none, scheduled, quiet, summarized, unconfirmed
        }
    }

    enum Failure: LocalizedError, Equatable {
        case invalidTitle, endedBeforeStart, pastReminder, notificationsOff, noDestination, cannotSave, cannotRead

        var errorDescription: String? {
            switch self {
            case .invalidTitle: "Provide some text for the item."
            case .endedBeforeStart: "Choose an end time after the start."
            case .pastReminder: "Choose a future time for the reminder."
            case .notificationsOff: "Enable notifications for Lists before creating a reminder. Nothing was added."
            case .noDestination: "Choose an available list and try again."
            case .cannotSave: "Lists couldn’t save the item. Open Lists to check your library."
            case .cannotRead: "Open Lists and check your library before running this shortcut."
            }
        }
    }

    private let library: ListsLibrary
    private let preferences: @MainActor () -> AutoListPreferences
    private let deliveryStatus: @Sendable () async -> NotificationDeliveryStatus

    init(library: ListsLibrary, preferences: @escaping @MainActor () -> AutoListPreferences = { AutoListPreferences() },
         deliveryStatus: @escaping @Sendable () async -> NotificationDeliveryStatus = {
            await NotificationScheduler.shared.deliveryStatus()
         }) {
        self.library = library
        self.preferences = preferences
        self.deliveryStatus = deliveryStatus
    }

    func show(_ page: LibraryPage) async throws {
        do { try await library.prepare() } catch { throw Failure.cannotRead }
        library.openings.request(.page(page))
    }

    func availableLists() async throws -> [ItemList] {
        do { try await library.prepare() } catch { throw Failure.cannotRead }
        return library.store.lists.filter { $0.deletedAt == nil }
    }

    func save(_ capture: Capture, now: Date = .now, itemID: UUID? = nil) async throws -> Saved {
        let lists = try await availableLists()
        let selected: ItemList?
        if let id = capture.listID {
            selected = lists.first { $0.id == id }
        } else {
            selected = preferences().resolvedDefaultCaptureList(in: lists)
        }
        guard let list = selected else { throw Failure.noDestination }

        let type: Item.ItemType
        let schedule: CalendarCaptureSchedule?
        var delivery: Saved.Delivery = .none
        switch capture.kind {
        case .task(let due):
            type = .task
            schedule = due.map { CalendarCaptureSchedule(start: $0, isAllDay: false) }
        case .reminder(let time):
            guard time.timeIntervalSince(now) >= 1 else { throw Failure.pastReminder }
            switch await deliveryStatus() {
            case .notDetermined, .denied: throw Failure.notificationsOff
            case .enabled: delivery = .scheduled
            case .quiet: delivery = .quiet
            case .summarized: delivery = .summarized
            }
            type = .task
            schedule = CalendarCaptureSchedule(start: time, isAllDay: false)
        case .note:
            type = .note
            schedule = nil
        case .event(let start, let end, let allDay):
            let first = allDay ? Calendar.current.startOfDay(for: start) : start
            let last = allDay ? EventDefaults.exclusiveEnd(through: end ?? start) : end
            if let last, last <= first { throw Failure.endedBeforeStart }
            type = .event
            schedule = CalendarCaptureSchedule(start: first, end: last, isAllDay: allDay)
        }

        var draft = QuickCaptureDraft.newItem(type: type, listID: list.id, section: nil, schedule: schedule, now: now)
        draft.hasReminder = delivery != .none
        draft.notes = capture.body
        let title = capture.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.insertMultilineTitle(title, in: NSRange(location: 0, length: 0)) == nil { draft.title = title }
        guard !draft.saveTitle.isEmpty else { throw Failure.invalidTitle }
        var item = draft.makeItem()
        if let itemID { item.id = itemID }
        try Task.checkCancellation()
        do { try await library.store.add(item) } catch { throw Failure.cannotSave }
        if delivery != .none {
            guard let current = library.store.item(item.id), await library.store.hasCurrentRequest(for: current) else {
                return Saved(id: item.id, destination: list.name, delivery: .unconfirmed)
            }
        }
        return Saved(id: item.id, destination: list.name, delivery: delivery)
    }
}
