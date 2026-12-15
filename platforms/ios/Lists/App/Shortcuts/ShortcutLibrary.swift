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

extension ShortcutLibrary {
    /// Use the same day boundaries as Today. A timed calendar event that
    /// ended this morning stays in Calendar but needn't be read as upcoming.
    func readToday(now: Date = .now) async throws -> String {
        let active = Set(try await availableLists().map(\.id))
        guard library.store.loadIssues.isEmpty else { throw Failure.cannotRead }
        let open = library.store.items(for: .today, now: now).filter { item in
            guard active.contains(item.listId), item.type != .note, !item.done else { return false }
            if item.type == .event, !item.completable, let end = item.end { return end > now }
            return true
        }
        let day = TodaySmartListSections.split(open, now: now)
        var lines: [String] = []
        if day.today.isEmpty {
            lines.append("Nothing left for today.")
        } else {
            lines.append(day.today.count == 1 ? "One item left today." : "\(day.today.count) items left today.")
            for item in day.today.prefix(3) {
                let title = Self.spoken(item.title)
                if item.dueAllDay {
                    lines.append("All day, \(title).")
                } else if let due = item.due {
                    if item.type == .event, due < now, let end = item.end, end > now {
                        lines.append("In progress, \(title).")
                    } else {
                        let time = due.formatted(date: .omitted, time: .shortened)
                        let prefix = item.type == .task ? "Due at \(time)" : "At \(time)"
                        lines.append("\(prefix), \(title).")
                    }
                }
            }
        }
        if !day.overdue.isEmpty {
            lines.append(day.overdue.count == 1 ? "One item is overdue." : "\(day.overdue.count) items are overdue.")
        }
        return lines.joined(separator: " ")
    }

    struct TaskChoice: Sendable, Equatable {
        let id: UUID
        let revision: String
        let title: String
        let context: String
        let repeats: Bool
    }

    enum SelectionError: LocalizedError, Equatable {
        case noMatch, ambiguous, changed, cannotComplete

        var errorDescription: String? {
            switch self {
            case .noMatch: "No open task has that name. Try its full title."
            case .ambiguous: "Several tasks match. Choose a list or open Lists to check the right one."
            case .changed: "That task changed. Check it in Lists before trying again."
            case .cannotComplete: "Lists couldn’t complete the task. Open Lists to review it."
            }
        }
    }

    func findTasks(named name: String, listID: String?) async throws -> [TaskChoice] {
        let lists = try await availableLists()
        guard library.store.loadIssues.isEmpty else { throw Failure.cannotRead }
        let paths = Self.listPaths(lists)
        if let listID, paths[listID] == nil { throw Failure.noDestination }
        let query = Self.normalized(name)
        guard !query.isEmpty else { throw SelectionError.noMatch }
        var choices: [TaskChoice] = []
        for item in library.store.items where item.type == .task && !item.done && item.deletedAt == nil {
            guard listID == nil || listID == item.listId,
                  let path = paths[item.listId], Self.normalized(item.title) == query else { continue }
            guard choices.count < 6 else { throw SelectionError.ambiguous }
            choices.append(try choice(for: item, path: path))
        }
        guard !choices.isEmpty else { throw SelectionError.noMatch }
        let contexts = Set(choices.map { Self.normalized($0.context) })
        guard contexts.count == choices.count else { throw SelectionError.ambiguous }
        return choices.sorted { $0.context.localizedStandardCompare($1.context) == .orderedAscending }
    }

    func complete(_ choice: TaskChoice) async throws {
        let paths = Self.listPaths(try await availableLists())
        guard library.store.loadIssues.isEmpty, let item = library.store.item(choice.id),
              let path = paths[item.listId], item.type == .task, !item.done, item.deletedAt == nil,
              try self.choice(for: item, path: path) == choice else { throw SelectionError.changed }
        try Task.checkCancellation()
        do {
            try await library.store.completeIfUnchanged(choice.id, revision: choice.revision)
        } catch is ItemCompletionChange.Unavailable {
            throw SelectionError.changed
        } catch {
            throw SelectionError.cannotComplete
        }
    }

    private func choice(for item: Item, path: String) throws -> TaskChoice {
        var parts = [path]
        if let parentID = item.parentId {
            guard let parent = library.store.item(parentID), parent.listId == item.listId, parent.deletedAt == nil
            else { throw SelectionError.ambiguous }
            parts.append("Under \(Self.spoken(parent.title))")
        }
        if let due = item.due {
            parts.append("Due \(due.formatted(date: .abbreviated, time: item.dueAllDay ? .omitted : .shortened))")
        }
        if item.recurrence != nil { parts.append("This occurrence only") }
        guard let document = try? FrontmatterCodec.encode(item) else { throw Failure.cannotRead }
        return TaskChoice(id: item.id, revision: FrontmatterCodec.revision(document), title: Self.spoken(item.title),
                          context: parts.joined(separator: ". "), repeats: item.recurrence != nil)
    }

    private static func listPaths(_ lists: [ItemList]) -> [String: String] {
        var paths: [String: String] = [:]
        for list in DestinationList.choices(in: lists) {
            paths[list.id] = [list.path, list.name].compactMap { $0 }.joined(separator: " › ")
        }
        return paths
    }

    private static func normalized(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func spoken(_ value: String) -> String {
        let line = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if line.isEmpty { return "Untitled" }
        return line.count > 100 ? String(line.prefix(99)) + "…" : line
    }
}
