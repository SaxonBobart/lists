import Foundation

/// Match the phone's Today and Scheduled queries. Keep the watch payload
/// independent of note length, attachments, tags, and custom fields.
enum WatchAgendaBuilder {
    @concurrent static func make(
        items: [Item], lists: [ItemList], defaultListID: String?,
        now: Date = .now, calendar: Calendar = .current
    ) async throws -> WatchAgenda {
        var names: [String: String] = [:]
        for list in lists where list.deletedAt == nil {
            names[list.id] = short(list.name, bytes: 96)
        }
        let visible = items.filter {
            names[$0.listId] != nil && $0.deletedAt == nil && !$0.isRolledOffPastEvent(now: now, calendar: calendar)
        }
        let active = visible.filter { SmartList.today.matches($0, now: now, calendar: calendar) }.sorted(by: byDue)
        let today = TodaySmartListSections.split(active, now: now, calendar: calendar)
        let next = visible.filter {
            guard let due = $0.due, !calendar.isDate(due, inSameDayAs: now) else { return false }
            return SmartList.scheduled.matches($0, now: now, calendar: calendar)
        }.sorted(by: byDue)
        let tasks = visible.filter {
            $0.type == .task && $0.listId == defaultListID && $0.due == nil && !$0.done
        }.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        try Task.checkCancellation()

        func group(_ section: WatchAgenda.Section, items: [Item], limit: Int) throws -> WatchAgenda.Group {
            let rows = try items.prefix(limit).map { item -> WatchAgenda.Row in
                try Task.checkCancellation()
                let kind: WatchAgenda.Kind = switch item.type {
                case .task: .task
                case .event: .event
                case .note: .note
                }
                var revision: String?
                if (item.type == .task || item.type == .event && item.completable),
                   let document = try? FrontmatterCodec.encode(item) {
                    revision = FrontmatterCodec.revision(document)
                }
                return WatchAgenda.Row(
                    id: item.id, kind: kind,
                    title: short(item.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled", bytes: 240),
                    list: names[item.listId] ?? "", start: item.due, end: item.end, allDay: item.dueAllDay,
                    alert: item.reminder?.enabled == true, repeats: item.recurrence != nil,
                    flagged: item.flagged, revision: revision
                )
            }
            return .init(id: section, rows: rows, omitted: items.count - rows.count)
        }

        return try WatchAgenda(
            generated: now, defaultList: defaultListID.flatMap { names[$0] },
            groups: [
                group(.today, items: today.today, limit: 16),
                group(.overdue, items: today.overdue, limit: 10),
                group(.next, items: next, limit: 8),
                group(.tasks, items: tasks, limit: 8)
            ]
        )
    }

    private static func byDue(_ lhs: Item, _ rhs: Item) -> Bool {
        if lhs.due != rhs.due { return (lhs.due ?? .distantFuture) < (rhs.due ?? .distantFuture) }
        if lhs.title != rhs.title { return lhs.title < rhs.title }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func short(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var result = ""
        var remaining = bytes - "…".utf8.count
        for character in text {
            remaining -= character.utf8.count
            guard remaining >= 0 else { break }
            result.append(character)
        }
        return result + "…"
    }
}
