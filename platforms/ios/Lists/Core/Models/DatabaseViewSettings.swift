import Foundation

extension DatabaseView {
    /// Only known keys can be displayed. Preserve every unknown key on disk
    /// when a person edits this view with an older version of the app.
    func visibleColumns(fields: [DatabaseField]) -> [String] {
        var seen: Set<String> = ["title"]
        let visible = Set(DatabaseSchema.builtins).union(fields.map(\.key))
        return ["title"] + columns.filter { visible.contains($0) && seen.insert($0).inserted }
    }

    mutating func setVisibleColumns(_ ordered: [String], fields: [DatabaseField]) {
        let known = Set(DatabaseSchema.builtins).union(fields.map(\.key))
        let unavailable = columns.filter { !known.contains($0) }
        var seen: Set<String> = ["title"]
        columns = ["title"] + ordered.filter { known.contains($0) && seen.insert($0).inserted } + unavailable
    }

    func suggestedName(layoutName: String, existing: [DatabaseView]) -> String {
        let names = Set(existing.filter { $0.id != id }.map { DatabaseSchema.normalized($0.name) })
        var suggested = layoutName
        var index = 2
        while names.contains(DatabaseSchema.normalized(suggested)) {
            suggested = "\(layoutName) \(index)"
            index += 1
        }
        return suggested
    }

    func duplicate(in existing: [DatabaseView]) -> DatabaseView {
        var copy = self
        copy.id = UUID()
        copy.name = copy.suggestedName(layoutName: name + " Copy", existing: existing)
        return copy
    }

    func matchCount(items: [Item], list: ItemList, fields: [DatabaseField]) -> (matching: Int, total: Int) {
        var total = 0, matching = 0
        for item in items where item.listId == list.id && item.deletedAt == nil {
            total += 1
            if DatabaseQuery.matches(item, view: self, list: list, fields: fields) { matching += 1 }
        }
        return (matching, total)
    }
}

extension DatabaseFilter {
    var needsValue: Bool { operation != "empty" && operation != "notEmpty" }

    func operations(fields: [DatabaseField]) -> [String] {
        let kind = fields.first { $0.key == field }?.kind
        if kind == .date || kind == .number || field == "date" {
            return ["equals", "notEquals", "empty", "notEmpty", "greater", "less"]
        }
        if kind == .select || kind == .checkbox || ["done", "flag", "type", "priority", "section"].contains(field) {
            return ["equals", "notEquals", "empty", "notEmpty"]
        }
        return ["contains", "equals", "notEquals", "empty", "notEmpty"]
    }

    func condition(_ operation: String, fields: [DatabaseField]) -> String {
        let date = field == "date" || fields.contains { $0.key == field && $0.kind == .date }
        switch operation {
        case "greater": return date ? "is after" : "is greater than"
        case "less": return date ? "is before" : "is less than"
        default: return Self.label(operation)
        }
    }

    static func starting(field: String, fields: [DatabaseField], sections: [ListSection],
                         now: Date = .now) -> DatabaseFilter {
        var rule = DatabaseFilter(field: field)
        let definition = fields.first { $0.key == field }
        rule.operation = rule.operations(fields: fields).first ?? "contains"
        if field == "date" || definition?.kind == .date { rule.value = ISO8601.string(from: now) }
        else if ["done", "flag"].contains(field) || definition?.kind == .checkbox { rule.value = "true" }
        else if definition?.kind == .select { rule.value = definition?.options.first?.id.uuidString ?? "" }
        else if field == "type" { rule.value = "task" }
        else if field == "priority" { rule.value = "high" }
        else if field == "section" { rule.value = sections.first?.name ?? "" }
        return rule
    }

    /// The picker uses stable IDs. A name typed directly in YAML should show
    /// the matching option and stay a name until the user changes it.
    func selection(fields: [DatabaseField]) -> String {
        let definition = fields.first { $0.key == field }
        if definition?.kind == .select, let match = definition?.option(matching: value) {
            return match.id.uuidString
        }
        if field == "type" || field == "priority" || field == "done" || field == "flag" {
            return DatabaseSchema.normalized(value)
        }
        return value
    }

    func valueLabel(fields: [DatabaseField]) -> String {
        if let definition = fields.first(where: { $0.key == field }), definition.kind == .select {
            return definition.option(matching: value)?.name ?? value
        }
        if let definition = fields.first(where: { $0.key == field }) {
            if definition.kind == .number { return value }
            return DatabaseSchema.display(value, field: definition)
        }
        if field == "date", let date = ISO8601.date(from: value) { return DatabaseDateText.dayText(date) }
        if field == "flag" || field == "done" { return value == "true" ? "Yes" : "No" }
        if field == "type" || field == "priority" { return value.capitalized }
        return value
    }

    func summary(fields: [DatabaseField]) -> String {
        let label = DatabaseSchema.label(field, fields: fields)
        let condition = condition(operation, fields: fields)
        guard needsValue else { return "\(label) \(condition)" }
        let display = valueLabel(fields: fields)
        return "\(label) \(condition) \(display.isEmpty ? "Empty" : display)"
    }

    func invalidNumber(fields: [DatabaseField]) -> Bool {
        needsValue && fields.contains { $0.key == field && $0.kind == .number } && DatabaseSchema.number(value) == nil
    }
}

extension ItemList {
    /// A legacy list has a native List in addition to its saved views.
    /// Materialize it only as part of an explicit view change.
    func includingListView(id: UUID) -> ItemList {
        guard defaultViewID == nil || databaseViews.isEmpty else { return self }
        var copy = self
        var base = DatabaseView()
        base.id = id
        base.layout = "list"
        base.name = base.suggestedName(layoutName: "List", existing: databaseViews)
        copy.databaseViews.insert(base, at: 0)
        copy.defaultViewID = id
        return copy
    }
}
