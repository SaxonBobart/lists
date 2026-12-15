import SwiftUI

struct DatabaseViewManager: View {
    let store: ItemStore
    let listID: String
    /// False opens straight to properties: views are managed from the tab strip.
    var showsViews = true
    let onSelect: (DatabaseView) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editingView: DatabaseView?
    @State private var editingField: DatabaseField?
    @State private var error: String?
    private var list: ItemList? { store.lists.first { $0.id == listID && $0.deletedAt == nil } }
    private var fields: [DatabaseField] { list.map { store.databaseFields(in: $0) } ?? [] }
    var body: some View {
        NavigationStack {
            List {
                if let list {
                    if showsViews {
                    Section("Saved views") {
                        ForEach(list.databaseViews) { view in
                            HStack {
                                Button {
                                    onSelect(view); dismiss()
                                } label: { Label(view.name, systemImage: ListViewPreferences.ViewMode(rawValue: view.layout)?.systemImage ?? "tablecells") }
                                .accessibilityIdentifier("database.view.use.\(view.id.uuidString.lowercased())")
                                Spacer()
                                Menu {
                                    Button("Edit", systemImage: "pencil") { editingView = view }
                                        .accessibilityIdentifier("database.view.edit.\(view.id.uuidString.lowercased())")
                                    Button("Duplicate", systemImage: "doc.on.doc") {
                                        editingView = view.duplicate(in: list.databaseViews)
                                    }.accessibilityIdentifier("database.view.duplicate.\(view.id.uuidString.lowercased())")
                                    Button("Delete View", systemImage: "trash", role: .destructive) {
                                        Task {
                                            do {
                                                guard var latest = self.list else { return }
                                                latest.databaseViews.removeAll { $0.id == view.id }; try await store.updateList(latest)
                                            } catch { self.error = error.localizedDescription }
                                        }
                                    }.accessibilityIdentifier("database.view.delete.\(view.id.uuidString.lowercased())")
                                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                                .accessibilityLabel("View options").accessibilityIdentifier("database.view.options.\(view.id.uuidString.lowercased())")
                            }
                        }
                        Button("New View", systemImage: "plus") {
                            var view = DatabaseView(); view.name = ""; view.columns += fields.map(\.key); editingView = view
                        }.accessibilityIdentifier("database.view.add")
                    }
                    }
                    Section {
                        ForEach(fields) { field in
                            Button { editingField = field } label: {
                                Label(field.name, systemImage: field.kind?.symbol ?? "questionmark.square")
                            }.accessibilityIdentifier("database.field.edit.\(field.key)")
                        }
                        Button("New Property", systemImage: "plus") { editingField = .init(name: "") }
                            .accessibilityIdentifier("database.field.add")
                    } header: { if showsViews { Text("Properties") } } footer: {
                        if !showsViews { Text("Properties are extra details every item in this list can have, like a status or a due date. Show them as columns in the Table.") }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(showsViews ? "Views & Properties" : "Properties").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly).accessibilityIdentifier("database.manager.done")
            } }
            .sheet(item: $editingView) { view in
                if let list {
                    DatabaseViewEditor(view: view, fields: fields, list: list, items: store.items,
                                       isNew: !list.databaseViews.contains { $0.id == view.id }) { updated in
                        guard var list = self.list else { throw CocoaError(.fileNoSuchFile) }
                        if let index = list.databaseViews.firstIndex(where: { $0.id == updated.id }) { list.databaseViews[index] = updated }
                        else { list.databaseViews.append(updated) }
                        try await store.updateList(list)
                    }
                }
            }
            .sheet(item: $editingField) { field in
                DatabaseFieldEditor(field: field, existingFields: fields) { updated in
                    var definitions = fields
                    if let index = definitions.firstIndex(where: { $0.id == updated.id }) { definitions[index] = updated }
                    else { definitions.append(updated) }
                    try await store.saveDatabaseFields(definitions, in: listID)
                }
            }
        }.tint(ListsTokens.accent)
    }
}
