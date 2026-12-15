import SwiftUI

struct DatabaseColumnEditor: View {
    @Binding var view: DatabaseView
    let fields: [DatabaseField]
    private var visible: [String] { Array(view.visibleColumns(fields: fields).dropFirst()) }

    var body: some View {
        List {
            Section {
                LabeledContent("Title", value: "Always shown")
            }
            Section {
                ForEach(visible, id: \.self) { key in
                    row(key, visible: true)
                }
                .onMove { offsets, destination in
                    var updated = visible
                    updated.move(fromOffsets: offsets, toOffset: destination)
                    view.setVisibleColumns(updated, fields: fields)
                }
            } header: {
                if !visible.isEmpty { Text("Shown") }
            } footer: {
                if visible.count > 1 { Text("Drag to change the order.") }
            }
            let shown = Set(visible + ["title"])
            let available = (fields.map(\.key) + DatabaseSchema.builtins).filter { !shown.contains($0) }
            if !available.isEmpty {
                Section("Hidden") {
                    ForEach(available, id: \.self) { key in
                        row(key, visible: false)
                    }
                }
            }
        }
        .navigationTitle("Properties")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, .constant(.active))
    }

    private func row(_ key: String, visible selected: Bool) -> some View {
        let label = DatabaseSchema.label(key, fields: fields)
        return Button {
            var updated = visible.filter { $0 != key }
            if !selected { updated.append(key) }
            withAnimation { view.setVisibleColumns(updated, fields: fields) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.title3).foregroundStyle(selected ? .red : .green)
                Text(label).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected ? "Hide \(label)" : "Show \(label)")
        .accessibilityIdentifier("database.view.column.\(key)")
    }
}
