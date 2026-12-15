import Foundation

/// Build one snapshot for preview and approval. A later edit can never
/// silently add another title to the television.
enum TelevisionListBuilder {
    static func preview(of list: ItemList, items: [Item], includeNotes: Bool,
                        filterID: UUID? = nil, now: Date = .now, calendar: Calendar = .current) -> TelevisionList? {
        guard list.deletedAt == nil else { return nil }
        var sections: [String: (Int, String)] = [:]
        for (index, section) in list.sections.sorted(by: { $0.position < $1.position }).enumerated() {
            sections[section.id.uuidString.lowercased()] = (index, clipped(section.name, bytes: 120))
        }
        func group(_ item: Item) -> (index: Int, name: String?) {
            guard let section = item.section, let result = sections[section.lowercased()] else { return (-1, nil) }
            return (result.0, result.1)
        }
        var visible = items.filter {
            $0.listId == list.id && $0.parentId == nil && $0.deletedAt == nil
                && (includeNotes || $0.type != .note) && !$0.isComplete(at: now)
                && !$0.isRolledOffPastEvent(now: now, calendar: calendar)
        }.sorted { left, right in
            let a = group(left).index, b = group(right).index
            if a != b { return a < b }
            if left.sortIndex != right.sortIndex { return left.sortIndex < right.sortIndex }
            if left.createdAt != right.createdAt { return left.createdAt < right.createdAt }
            return left.id.uuidString < right.id.uuidString
        }
        if let filterID {
            guard let view = list.databaseViews.first(where: { $0.id == filterID && !$0.filters.isEmpty }) else { return nil }
            let fields = DatabaseSchema.fields(for: list, items: visible)
            guard view.filters.allSatisfy({ rule in
                DatabaseSchema.builtins.contains(rule.field) || fields.contains(where: { $0.key == rule.field })
            }) else { return nil }
            visible = visible.filter { DatabaseQuery.matches($0, view: view, list: list, fields: fields) }
            if !view.sorts.isEmpty {
                visible = DatabaseQuery.sorted(visible, view: view, list: list, fields: fields)
            }
        }
        let rows = visible.prefix(TelevisionList.rowLimit).enumerated().map { index, item in
            let kind: TelevisionList.Kind = switch item.type {
            case .event: .event
            case .note: .note
            case .task: .task
            }
            return TelevisionList.Row(
                id: index, title: clipped(item.title, bytes: 480), kind: kind, group: group(item).name,
                flagged: item.flagged, schedule: item.due.map {
                    clipped($0.formatted(date: .abbreviated, time: item.dueAllDay ? .omitted : .shortened), bytes: 160)
                }
            )
        }
        return TelevisionList(title: clipped(list.name, bytes: 200), rows: rows, omitted: visible.count - rows.count)
    }

    private static func clipped(_ text: String, bytes: Int) -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        guard value.utf8.count > bytes else { return value }
        var result = ""
        var remaining = bytes - "…".utf8.count
        for character in value {
            remaining -= character.utf8.count
            guard remaining >= 0 else { break }
            result.append(character)
        }
        return result + "…"
    }
}
