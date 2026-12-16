import SwiftUI

struct DatabaseViewEditor: View {
    let fields: [DatabaseField]
    let list: ItemList
    let items: [Item]
    let isNew: Bool
    let onSave: (DatabaseView) async throws -> Void
    @State private var view: DatabaseView
    @State private var saving = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(view: DatabaseView, fields: [DatabaseField], list: ItemList, items: [Item],
         isNew: Bool = false, onSave: @escaping (DatabaseView) async throws -> Void) {
        _view = State(initialValue: view)
        self.fields = fields
        self.list = list
        self.items = items
        self.isNew = isNew
        self.onSave = onSave
    }

    private var calendar: Bool { view.layout == "calendar" }
    private var invalid: Bool { view.filters.contains { $0.invalidNumber(fields: fields) } }
    private var trimmed: String { view.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var suggestedName: String {
        let layout = ListViewPreferences.ViewMode(rawValue: view.layout)?.label ?? "View"
        return view.suggestedName(layoutName: layout, existing: list.databaseViews)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField(suggestedName, text: $view.name)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("View name")
                            .accessibilityIdentifier("database.view.name")
                    }
                    Picker("Layout", selection: $view.layout) {
                        ForEach(ListViewPreferences.ViewMode.allCases, id: \.rawValue) { mode in
                            Label(mode.label, systemImage: mode.systemImage).tag(mode.rawValue)
                        }
                    }
                    .accessibilityIdentifier("database.view.layout")
                    .onChange(of: view.layout) { _, layout in
                        guard layout == "columns", view.groupBy == nil else { return }
                        view.groupBy = fields.first { $0.kind == .select }?.key ?? (list.sections.isEmpty ? "type" : "section")
                    }
                    if !calendar || view.calendarDate != nil {
                        if let type = view.requiredEntryType {
                            LabeledContent("New Items", value: type.documentDisplayName)
                                .accessibilityHint("Set by the Type filter")
                        } else {
                            Picker("New Items", selection: $view.newItemType) {
                                Text("Use Settings").tag(String?.none)
                                ForEach(Item.ItemType.allCases, id: \.self) { type in
                                    Label(type.documentDisplayName, systemImage: type.documentGlyph).tag(Optional(type.rawValue))
                                }
                                if let raw = view.newItemType, Item.ItemType(rawValue: raw) == nil {
                                    Text(raw).tag(Optional(raw))
                                }
                            }
                            .accessibilityIdentifier("database.view.new.type")
                        }
                    }
                }
                Section {
                    if calendar {
                        datePicker
                    } else {
                        NavigationLink {
                            DatabaseColumnEditor(view: $view, fields: fields)
                        } label: {
                            let count = view.visibleColumns(fields: fields).count - 1
                            LabeledContent("Properties", value: count == 0 ? "Title only" : "\(count) shown")
                        }
                        .accessibilityIdentifier("database.view.properties")
                        DatabaseGroupPicker(view: view, fields: fields) { view.groupBy = $0 }
                            .accessibilityIdentifier("database.view.group")
                    }
                    NavigationLink {
                        DatabaseFilterEditor(view: $view, fields: fields, list: list, items: items)
                    } label: {
                        LabeledContent("Filter", value: filterLabel)
                    }
                    .accessibilityIdentifier("database.view.filters")
                    if !calendar {
                        NavigationLink {
                            DatabaseSortEditor(sorts: $view.sorts, fields: fields)
                        } label: {
                            LabeledContent("Sort", value: sortLabel)
                        }
                        .accessibilityIdentifier("database.view.sorts")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if calendar {
                            Text("A date property places items on that day. Moving one changes only that property.")
                        }
                        if invalid {
                            Text("Check the number in Filter.").foregroundStyle(.red)
                        } else if !view.filters.isEmpty {
                            DatabaseFilterCount(view: view, fields: fields, list: list, items: items)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(isNew ? "New View" : "Edit View")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).accessibilityIdentifier("database.view.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", action: save)
                        .labelStyle(.iconOnly).disabled(saving || invalid || (!isNew && trimmed.isEmpty))
                        .accessibilityIdentifier("database.view.save")
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
        }.tint(ListsTokens.accent)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        var result = view
        result.name = trimmed.isEmpty ? suggestedName : trimmed
        Task {
            defer { saving = false }
            do {
                try await onSave(result)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }

    private var datePicker: some View {
        Picker("Place Items By", selection: Binding(get: { view.calendarDate ?? "" },
                                                    set: { view.calendarDate = $0.isEmpty ? nil : $0 })) {
            Text("Item Date").tag("")
            ForEach(fields.filter { $0.kind == .date }) { Text($0.name).tag($0.key) }
            if let key = view.calendarDate, !fields.contains(where: { $0.kind == .date && $0.key == key }) {
                Text("Unavailable property").tag(key)
            }
        }.accessibilityIdentifier("database.view.calendar.date")
    }

    private var filterLabel: String {
        guard let first = view.filters.first else { return "None" }
        if view.filters.count == 1 { return first.summary(fields: fields) }
        return view.matchAny ? "Any of \(view.filters.count)" : "All \(view.filters.count) rules"
    }

    private var sortLabel: String {
        guard let first = view.sorts.first else { return "List Order" }
        if view.sorts.count > 1 { return "\(view.sorts.count) rules" }
        return DatabaseSchema.label(first.field, fields: fields) + (first.ascending ? " ↑" : " ↓")
    }
}

struct DatabaseGroupPicker: View {
    let view: DatabaseView
    let fields: [DatabaseField]
    let onChange: (String?) -> Void

    static var isPhone: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    var body: some View {
        let choices = ["section", "type", "priority", "done", "flag"] + fields.filter {
            $0.supportsGrouping(in: view) && ($0.kind != .text || Self.isPhone || view.groupBy == $0.key)
        }.map(\.key)
        Picker("Group By", selection: Binding(get: { view.groupBy ?? "" },
                                              set: { onChange($0.isEmpty ? nil : $0) })) {
            Text("None").tag("").accessibilityIdentifier("database.group.none")
            ForEach(choices, id: \.self) { key in
                Text(DatabaseSchema.label(key, fields: fields)).tag(key)
                    .accessibilityIdentifier("database.group.\(key.lowercased())")
            }
            if let key = view.groupBy, !choices.contains(key) {
                Text("Unavailable property").tag(key).accessibilityIdentifier("database.group.unavailable")
            }
        }
    }
}
