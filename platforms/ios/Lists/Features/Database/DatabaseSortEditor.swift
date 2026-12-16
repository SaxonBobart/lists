import SwiftUI

struct DatabaseSortEditor: View {
    @Binding var sorts: [DatabaseSort]
    let fields: [DatabaseField]

    var body: some View {
        let keys = fields.map(\.key) + DatabaseSchema.builtins
        List {
            Section {
                ForEach($sorts) { $sort in
                    let id = sort.id.uuidString.lowercased()
                    VStack(spacing: 0) {
                        Picker("Property", selection: $sort.field) {
                            ForEach(keys, id: \.self) { key in
                                Label(DatabaseSchema.label(key, fields: fields), systemImage: DatabaseField.symbol(for: key, fields: fields)).tag(key)
                            }
                            if !keys.contains(sort.field) { Text("Unavailable property").tag(sort.field) }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("database.view.sort.field.\(id)")
                        Divider()
                        Picker("Order", selection: $sort.ascending) {
                            Text("Ascending").tag(true)
                            Text("Descending").tag(false)
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("database.view.sort.order.\(id)")
                    }
                    .pickerStyle(.menu)
                    .buttonStyle(.borderless)
                }
                .onDelete { sorts.remove(atOffsets: $0) }
                .onMove { sorts.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                if !sorts.isEmpty { Text("Rules apply from top to bottom. Edit to reorder or remove a rule.") }
            }
            let available = keys.filter { key in !sorts.contains { $0.field == key } }
            if !available.isEmpty {
                Section {
                    Menu {
                        ForEach(available, id: \.self) { key in
                            Button(DatabaseSchema.label(key, fields: fields), systemImage: DatabaseField.symbol(for: key, fields: fields)) {
                                sorts.append(DatabaseSort(field: key))
                            }
                            .accessibilityIdentifier("database.view.sort.add.\(key)")
                        }
                    } label: {
                        Label("Add Sort", systemImage: "plus")
                    }
                    .accessibilityIdentifier("database.view.sort.add")
                } footer: {
                    if sorts.isEmpty { Text("This view follows the list’s own order.") }
                }
            }
        }
        .navigationTitle("Sort")
        .navigationBarTitleDisplayMode(.inline)
        .tint(ListsTokens.neutralControlTint)
        .toolbar {
            if !sorts.isEmpty {
                EditButton().accessibilityIdentifier("database.view.sort.edit")
            }
        }
    }
}
