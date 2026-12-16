import SwiftUI

struct DatabaseColumnEditor: View {
    @Binding var view: DatabaseView
    let fields: [DatabaseField]
    private var visible: [String] { Array(view.visibleColumns(fields: fields).dropFirst()) }

    var body: some View {
        List {
            Section {
                LabeledContent { Text("Always shown") } label: { Label("Title", systemImage: "textformat") }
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
        .tint(ListsTokens.neutralControlTint)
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
                Label(label, systemImage: DatabaseField.symbol(for: key, fields: fields))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: selected ? "eye" : "eye.slash")
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected ? "Hide \(label)" : "Show \(label)")
        .accessibilityIdentifier("database.view.column.\(key)")
    }
}

extension DatabaseField {
    static func symbol(for key: String, fields: [DatabaseField]) -> String {
        if let field = fields.first(where: { $0.key == key }) { return field.kind?.symbol ?? "questionmark.square" }
        switch key {
        case "title": return "textformat"
        case "type": return "square.stack"
        case "date": return "calendar"
        case "done": return "checkmark.circle"
        case "flag": return "flag"
        case "priority": return "exclamationmark"
        case "tags": return "number"
        case "section": return "rectangle.3.group"
        default: return "text.alignleft"
        }
    }
}
