import SwiftUI

struct DatabaseFilterCount: View {
    let view: DatabaseView
    let fields: [DatabaseField]
    let list: ItemList
    let items: [Item]

    var body: some View {
        let count = view.matchCount(items: items, list: list, fields: fields)
        Text(count.total == 1 ? "Matches \(count.matching) of 1 item" : "Matches \(count.matching) of \(count.total) items")
            .accessibilityIdentifier("database.view.matches")
    }
}

struct DatabaseFilterEditor: View {
    @Binding var view: DatabaseView
    let fields: [DatabaseField]
    let list: ItemList
    let items: [Item]
    private var keys: [String] { fields.map(\.key) + DatabaseSchema.builtins }

    var body: some View {
        Form {
            if view.filters.count > 1 {
                Picker("Match", selection: $view.matchAny) {
                    Text("All Rules").tag(false)
                    Text("Any Rule").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("database.view.filter.match")
            }
            ForEach($view.filters) { $filter in
                let id = filter.id
                Section {
                    DatabaseFilterFields(filter: $filter, fields: fields, sections: list.sections)
                    Button("Remove Filter", role: .destructive) {
                        view.filters.removeAll { $0.id == id }
                    }
                    .accessibilityIdentifier("database.view.filter.remove.\(id.uuidString.lowercased())")
                }
            }
            Section {
                Menu {
                    ForEach(keys, id: \.self) { key in
                        Button(DatabaseSchema.label(key, fields: fields), systemImage: DatabaseField.symbol(for: key, fields: fields)) {
                            view.filters.append(.starting(field: key, fields: fields, sections: list.sections))
                        }
                        .accessibilityIdentifier("database.view.filter.add.\(key)")
                    }
                } label: {
                    Label("Add Filter", systemImage: "plus")
                }
                .accessibilityIdentifier("database.view.filter.add")
            } footer: {
                if view.filters.isEmpty { Text("Choose which items appear in this view.") }
                else { DatabaseFilterCount(view: view, fields: fields, list: list, items: items) }
            }
        }
        .navigationTitle("Filter")
        .navigationBarTitleDisplayMode(.inline)
        .tint(ListsTokens.neutralControlTint)
    }
}

private struct DatabaseFilterFields: View {
    @Binding var filter: DatabaseFilter
    let fields: [DatabaseField]
    let sections: [ListSection]
    private var id: String { filter.id.uuidString.lowercased() }
    private var definition: DatabaseField? { fields.first { $0.key == filter.field } }
    private var valueBinding: Binding<String> {
        Binding(get: { filter.selection(fields: fields) }, set: { filter.value = $0 })
    }
    private var choices: [(key: String, label: String)]? {
        if definition?.kind == .select {
            return [("", "None")] + (definition?.options ?? []).map { ($0.id.uuidString, $0.name) }
        }
        if definition?.kind == .checkbox || filter.field == "done" || filter.field == "flag" {
            return [("true", "Yes"), ("false", "No")]
        }
        if filter.field == "type" { return Item.ItemType.allCases.map { ($0.rawValue, $0.rawValue.capitalized) } }
        if filter.field == "priority" { return Item.Priority.allCases.map { ($0.rawValue, $0.rawValue.capitalized) } }
        if filter.field == "section" {
            var seen: Set<String> = [""]
            return [("", "No Section")] + sections.compactMap { seen.insert($0.name).inserted ? ($0.name, $0.name) : nil }
        }
        return nil
    }

    var body: some View {
        let keys = fields.map(\.key) + DatabaseSchema.builtins
        Picker("Property", selection: Binding(get: { filter.field }, set: { key in
            guard key != filter.field else { return }
            var new = DatabaseFilter.starting(field: key, fields: fields, sections: sections)
            new.id = filter.id
            filter = new
        })) {
            ForEach(keys, id: \.self) { key in Label(DatabaseSchema.label(key, fields: fields), systemImage: DatabaseField.symbol(for: key, fields: fields)).tag(key) }
            if !keys.contains(filter.field) { Text("Unavailable property").tag(filter.field) }
        }
        .accessibilityIdentifier("database.view.filter.field.\(id)")
        let operations = filter.operations(fields: fields)
        Picker("Condition", selection: $filter.operation) {
            ForEach(operations, id: \.self) { operation in
                Text(filter.condition(operation, fields: fields)).tag(operation)
            }
            if !operations.contains(filter.operation) {
                Text(filter.condition(filter.operation, fields: fields)).tag(filter.operation)
            }
        }
        .accessibilityIdentifier("database.view.filter.operation.\(id)")
        if filter.needsValue {
            valueControl.accessibilityIdentifier("database.view.filter.value.\(id)")
            if filter.invalidNumber(fields: fields) {
                Text("Enter a number, such as 12500.").font(.footnote).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private var valueControl: some View {
        if definition?.kind == .date || filter.field == "date" {
            DatePicker("Value", selection: Binding(get: { ISO8601.date(from: filter.value) ?? .now },
                set: { filter.value = ISO8601.string(from: $0) }), displayedComponents: .date)
        } else if let choices {
            Picker("Value", selection: valueBinding) {
                ForEach(choices, id: \.key) { option in Text(option.label).tag(option.key) }
                if !choices.contains(where: { $0.key == valueBinding.wrappedValue }) {
                    Text(filter.value.isEmpty ? "None" : filter.value).tag(valueBinding.wrappedValue)
                }
            }
        } else {
            LabeledContent("Value") {
                TextField(definition?.kind == .number ? "Number" : "Text", text: $filter.value)
                    .keyboardType(definition?.kind == .number ? .numbersAndPunctuation : .default)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Value")
            }
        }
    }
}
