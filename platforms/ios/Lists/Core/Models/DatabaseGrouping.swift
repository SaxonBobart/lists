import Foundation

extension DatabaseQuery {
    struct Group: Identifiable {
        let id: String
        let title: String
        let rows: [Row]
    }

    /// A subitem stays with its root. Empty columns are valid drop and
    /// insertion targets even before the first item has that value.
    static func groups(rows: [Row], view: DatabaseView, list: ItemList, fields: [DatabaseField]) -> [Group] {
        guard let key = view.groupBy else { return [Group(id: "", title: "", rows: rows)] }
        var grouped: [String: [Row]] = [:]
        var current = ""
        for row in rows {
            if row.depth == 0 {
                current = key == "section" ? row.item.section ?? ""
                    : DatabaseSchema.raw(key, item: row.item, list: list, fields: fields)
            }
            grouped[current, default: []].append(row)
        }

        let field = fields.first { $0.key == key }
        var order: [String]
        switch key {
        case "section":
            order = list.sections.sorted { $0.position < $1.position }.map { $0.id.uuidString }
            if grouped[""] != nil || order.isEmpty { order.insert("", at: 0) }
        case "type":
            order = Item.ItemType.compactMenuOrder.map(\.rawValue)
        case "priority":
            order = [Item.Priority.high, .medium, .low, .none].map(\.rawValue)
        case "flag": order = ["true", "false"]
        case "done": order = ["false", "true"]
        default:
            if field?.kind == .select { order = (field?.options ?? []).map { $0.id.uuidString } + [""] }
            else if field?.kind == .checkbox { order = ["true", "false", ""] }
            else { order = [] }
        }

        var seen = Set<String>()
        if order.isEmpty && grouped.isEmpty { order = [""] }
        let keys = (order + grouped.keys.sorted()).filter { seen.insert($0).inserted }
        return keys.compactMap { value in
            let children = grouped[value] ?? []
            if view.layout == "list" && children.isEmpty { return nil }
            let title: String
            switch key {
            case "section" where value.isEmpty: title = view.layout == "columns" ? "No Section" : ""
            case "section": title = list.sections.first { $0.id.uuidString == value }?.name ?? "Unavailable section"
            case "flag": title = value == "true" ? "Flagged" : "Unflagged"
            case "done": title = value == "true" ? "Completed" : "Incomplete"
            case "priority" where value == "none": title = "No Priority"
            default:
                if value.isEmpty { title = "No " + DatabaseSchema.label(key, fields: fields) }
                else if let field { title = DatabaseSchema.display(value, field: field) }
                else { title = value.capitalized }
            }
            return Group(id: value, title: title, rows: children)
        }
    }
}

extension DatabaseField {
    func supportsGrouping(in view: DatabaseView) -> Bool {
        kind == .select || kind == .checkbox || (view.layout == "columns" && kind == .text)
    }


    /// Filters may contain a portable option name or a stored option ID.
    /// Distinct options with the same name cannot be inferred safely.
    func option(matching value: String) -> DatabaseOption? {
        if let id = UUID(uuidString: value), let match = options.first(where: { $0.id == id }) { return match }
        let name = DatabaseSchema.normalized(value)
        guard !name.isEmpty else { return nil }
        let matches = options.filter { DatabaseSchema.normalized($0.name) == name }
        return matches.count == 1 ? matches[0] : nil
    }
}

extension DatabaseView {
    /// A single required type already determines what a new row will be.
    /// Creating a scheduled event always takes a separate choice.
    var requiredEntryType: Item.ItemType? {
        guard !matchAny || filters.count == 1 else { return nil }
        let rules = filters.filter { $0.field == "type" }
        guard rules.count == 1, let rule = rules.first, rule.operation == "equals",
              let type = Item.ItemType(rawValue: DatabaseSchema.normalized(rule.value)), type != .event else { return nil }
        return type
    }
}

enum DatabaseInlineEntry {
    struct Property: Identifiable, Equatable, Sendable {
        let field: DatabaseField
        var raw: String
        var id: UUID { field.id }
    }

    struct Context: Equatable {
        let type: Item.ItemType
        let groupBy: String?
        let filters: [DatabaseFilter]
        let matchAny: Bool
        let showCompleted: Bool
    }

    /// Respect the column explicitly chosen by the user. Only fill
    /// unambiguous categories required by the view. A filter never creates
    /// a completion, a scheduled event, a price, or a date on the user's behalf.
    static func makeItem(title: String, defaultType: Item.ItemType, group: String,
                         view: DatabaseView, list: ItemList, fields: [DatabaseField],
                         items: [Item], now: Date = .now) -> Item {
        let type = view.requiredEntryType ?? view.newItemType.flatMap(Item.ItemType.init(rawValue:)) ?? defaultType
        var item = Item(type: type, title: title, listId: list.id)
        if !view.matchAny || view.filters.count == 1 {
            let rules = Dictionary(grouping: view.filters, by: \.field)
            for rule in view.filters where rule.operation == "equals" && rule.field != view.groupBy
                && rules[rule.field]?.count == 1 && !rule.value.isEmpty {
                let value = DatabaseSchema.normalized(rule.value)
                switch rule.field {
                case "section":
                    let matches = list.sections.filter { DatabaseSchema.normalized($0.name) == value }
                    if matches.count == 1 { item.section = matches[0].id.uuidString }
                case "priority":
                    if let priority = Item.Priority(rawValue: value) { item.priority = priority }
                case "flag": item.flagged = value == "true"
                default:
                    guard let field = fields.first(where: { $0.key == rule.field }) else { continue }
                    if field.kind == .select, let option = field.option(matching: rule.value) {
                        _ = DatabaseSchema.set(option.id.uuidString, field: field, in: &item)
                    } else if field.kind == .checkbox, value == "true" || value == "false" {
                        _ = DatabaseSchema.set(value, field: field, in: &item)
                    }
                }
            }
        }
        if let key = view.groupBy, !group.isEmpty {
            switch key {
            case "section": item.section = group
            case "type": if let type = Item.ItemType(rawValue: group) { item.type = type }
            case "priority": if let priority = Item.Priority(rawValue: group) { item.priority = priority }
            case "flag": item.flagged = group == "true"
            case "done" where group == "true":
                item.type = .task
                item.done = true
                item.completedAt = now
            default:
                if let field = fields.first(where: { $0.key == key }), field.supportsGrouping(in: view) {
                    _ = DatabaseSchema.set(group, field: field, in: &item)
                }
            }
        }
        EventDefaults.normalize(&item, now: now)
        let section = item.section
        let last = items.lazy.filter {
            $0.listId == list.id && $0.section == section && $0.parentId == nil && $0.deletedAt == nil
        }.map(\.sortIndex).max() ?? -1
        item.sortIndex = last == Int.max ? last : last + 1
        return item
    }
}
