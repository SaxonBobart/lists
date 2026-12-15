import Foundation

/// Only the visible fields travel to the text view. In particular a card
/// cannot host another editor, read another body or expand a reference cycle.
struct DocumentPreview: Equatable {
    struct Row: Equatable, Identifiable {
        let id: UUID
        let title: String
        let subtitle: String?
        let type: Item.ItemType
        let canComplete: Bool
        let done: Bool

        init(_ item: Item, subtitle: String?) {
            id = item.id
            title = item.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
            self.subtitle = subtitle
            type = item.type
            canComplete = item.type == .task || (item.type == .event && item.completable)
            done = item.isComplete
        }
    }

    struct Header: Equatable {
        let title: String
        let count: Int
    }

    let tint: ItemList.ListColor
    let header: Header?
    let rows: [Row]

    static let unavailable = Self(tint: .grey, header: nil, rows: [])
    var isMissing: Bool { header == nil && rows.isEmpty }

    @MainActor static func resolve(_ targets: Set<DocumentPreviewTarget>, sourceID: UUID,
                                   items: [Item], lists: [ItemList], retaining: Set<UUID> = [],
                                   preferences: ListViewPreferences? = nil,
                                   calendar: CalendarProjectionPreferences? = nil,
                                   now: Date = .now) -> [DocumentPreviewTarget: Self] {
        var result: [DocumentPreviewTarget: Self] = [:]
        var listPreferences = preferences
        for target in targets {
            result[target] = .unavailable
            switch target {
            case .item(let id):
                guard id != sourceID, let item = items.first(where: { $0.id == id && $0.deletedAt == nil }),
                      let list = lists.first(where: { $0.id == item.listId && $0.deletedAt == nil }) else { continue }
                let subtitle = ScheduleSummary(item, now: now)?.date ?? list.name
                result[target] = Self(tint: list.color, header: nil, rows: [Row(item, subtitle: subtitle)])
            case .list(let destination):
                guard let list = destination.resolve(in: lists) else { continue }
                let view = list.databaseViews.first { $0.id == destination.viewID }
                let prefs = listPreferences ?? ListViewPreferences()
                listPreferences = prefs
                let active = items.filter { $0.listId == list.id && $0.deletedAt == nil && $0.id != sourceID }
                let fields = DatabaseSchema.fields(for: list, items: active, knownFields: lists.flatMap(\.databaseFields))
                let sorted = active.sortedBy(prefs.sort(for: list.id), direction: prefs.sortDirection(for: list.id))
                let showCompleted = prefs.showCompleted(for: list.id)
                let showPast = prefs.showPastEvents(for: list.id)
                let filtered = sorted.filter {
                    retaining.contains($0.id)
                        || ((showCompleted || !$0.isComplete(at: now))
                            && (showPast || !$0.isRolledOffPastEvent(now: now)))
                }
                let matches: [Item]
                var dateField: DatabaseField?
                if view?.layout == "calendar" || (view == nil && prefs.viewMode(for: list.id) == .calendar) {
                    let settings = calendar ?? CalendarPreferences().snapshot
                    var dated = active.filter { item in
                        guard settings.includes(item.type),
                              settings.showCompletedItems || !item.isComplete || retaining.contains(item.id) else { return false }
                        guard let view else { return true }
                        return retaining.contains(item.id) || DatabaseQuery.matches(item, view: view, list: list, fields: fields)
                    }
                    if let key = view?.calendarDate,
                       let field = fields.first(where: { $0.key == key && $0.kind == .date }) {
                        dateField = field
                        dated = DatabaseQuery.calendarProjection(dated, dateField: field)
                    }
                    matches = dated.filter { $0.due != nil }.sorted { lhs, rhs in
                        let a = lhs.due ?? .distantFuture, b = rhs.due ?? .distantFuture
                        if a == b { return lhs.id.uuidString < rhs.id.uuidString }
                        return a < b
                    }
                } else if let view {
                    let order = Dictionary(sorted.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
                    matches = DatabaseQuery.rows(items: filtered, view: view, list: list, fields: fields,
                                                 retaining: retaining, fallbackOrder: order)
                        .compactMap { $0.isContext ? nil : $0.item }
                } else {
                    matches = filtered.filter { $0.parentId == nil }
                }

                let rows = matches.prefix(3).map { item -> Row in
                    if let dateField, let due = item.due {
                        return Row(item, subtitle: dateField.name + " · " + due.formatted(date: .abbreviated, time: .omitted))
                    }
                    let custom = (view?.columns ?? []).compactMap { key -> String? in
                        guard let field = fields.first(where: { $0.key == key }) else { return nil }
                        let raw = DatabaseSchema.raw(key, item: item, list: list, fields: fields)
                        return raw.isEmpty ? nil : "\(field.name) · \(DatabaseSchema.display(raw, field: field))"
                    }
                    return Row(item, subtitle: custom.first ?? ScheduleSummary(item, now: now)?.date)
                }
                let name = list.name + (view.map { " · \($0.name)" } ?? "")
                result[target] = Self(tint: list.color, header: Header(title: name, count: matches.count), rows: rows)
            }
        }
        return result
    }
}

enum DocumentPreviewAction {
    case open(DocumentPreviewTarget)
    case toggle(UUID)
    case replace
    case showLink
    case remove
}

struct DocumentPreviewContext {
    var cards: [DocumentPreviewTarget: DocumentPreview] = [:]
    var onAction: ((DocumentPreviewBlock, DocumentPreviewAction) -> Void)?
}
