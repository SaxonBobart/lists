import SwiftUI

/// Notion-style tab strip of a list's saved views. "All" is the list itself
/// in its current layout; each saved view is one tap away; "+" starts a new
/// view. Press and hold a saved view to edit or delete it.
struct SavedViewTabs: View {
    let views: [DatabaseView]
    let selectedID: UUID?
    let tint: Color
    let onSelect: (DatabaseView?) -> Void
    let onNew: () -> Void
    let onEdit: (DatabaseView) -> Void
    let onDelete: (DatabaseView) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tab(title: "All", symbol: "square.grid.2x2", isSelected: selectedID == nil, id: "all") { onSelect(nil) }
                    ForEach(views) { view in
                        tab(title: view.name,
                            symbol: ListViewPreferences.ViewMode(rawValue: view.layout)?.systemImage ?? "tablecells",
                            isSelected: selectedID == view.id,
                            id: view.id.uuidString.lowercased()) { onSelect(view) }
                            .contextMenu {
                                Button("Edit View", systemImage: "pencil") { onEdit(view) }
                                    .accessibilityIdentifier("list.viewtabs.edit.\(view.id.uuidString.lowercased())")
                                Button("Delete View", systemImage: "trash", role: .destructive) { onDelete(view) }
                                    .accessibilityIdentifier("list.viewtabs.delete.\(view.id.uuidString.lowercased())")
                            }
                            .id(view.id)
                    }
                    Button(action: onNew) {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .background(Color(.secondarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New View")
                    .accessibilityIdentifier("list.viewtabs.new")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .onAppear { if let selectedID { proxy.scrollTo(selectedID) } }
        }
        .accessibilityIdentifier("list.viewtabs")
    }

    private func tab(title: String, symbol: String, isSelected: Bool, id: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? tint : Color(.secondarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("list.viewtabs.\(id)")
    }
}
