import SwiftUI

/// A list with saved views keeps them one tap away.
/// "All" is the list itself in its own layout; each saved view is one tap
/// away; "+" starts a new view. Tapping the tab you're already on (or
/// pressing and holding any tab) opens its options: the layout for "All",
/// Edit / Delete for a saved view, and the list's properties.
struct SavedViewTabs: View {
    let views: [DatabaseView]
    let selectedID: UUID?
    let tint: Color
    /// Layout "All" shows; never changed by picking a saved view.
    let allLayout: ListViewPreferences.ViewMode
    let availableLayouts: [ListViewPreferences.ViewMode]
    let onSelect: (DatabaseView?) -> Void
    let onSetAllLayout: (ListViewPreferences.ViewMode) -> Void
    let onNew: () -> Void
    let onEdit: (DatabaseView) -> Void
    let onEditProperties: () -> Void
    let onDelete: (DatabaseView) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tab(title: "All", symbol: allLayout.systemImage, isSelected: selectedID == nil, id: "all",
                        action: { onSelect(nil) }) {
                        Picker("Show As", selection: Binding(get: { allLayout }, set: { onSetAllLayout($0) })) {
                            ForEach(availableLayouts, id: \.self) { mode in
                                Label(mode.label, systemImage: mode.systemImage).tag(mode)
                                    .accessibilityIdentifier("list.viewtabs.all.layout.\(mode.rawValue)")
                            }
                        }
                        .pickerStyle(.inline)
                        .accessibilityIdentifier("list.viewtabs.all.layout")
                        propertiesButton
                    }
                    .id("all")
                    ForEach(views) { view in
                        let id = view.id.uuidString.lowercased()
                        tab(title: view.name,
                            symbol: ListViewPreferences.ViewMode(rawValue: view.layout)?.systemImage ?? "tablecells",
                            isSelected: selectedID == view.id, id: id,
                            action: { onSelect(view) }) {
                            Button("Edit View", systemImage: "pencil") { onEdit(view) }
                                .accessibilityIdentifier("list.viewtabs.edit.\(id)")
                            Button("Duplicate View", systemImage: "plus.square.on.square") {
                                onEdit(view.duplicate(in: views))
                            }
                            .accessibilityIdentifier("list.viewtabs.duplicate.\(id)")
                            propertiesButton
                            Button("Delete View", systemImage: "trash", role: .destructive) { onDelete(view) }
                                .accessibilityIdentifier("list.viewtabs.delete.\(id)")
                        }
                        .id(view.id)
                    }
                    Button(action: onNew) {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .background(Color(.secondarySystemFill), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New View")
                    .accessibilityIdentifier("list.viewtabs.new")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            .onAppear { if let selectedID { proxy.scrollTo(selectedID) } }
            .onChange(of: selectedID) {
                if let selectedID { proxy.scrollTo(selectedID) }
                else { proxy.scrollTo("all") }
            }
        }
        .accessibilityIdentifier("list.viewtabs")
    }

    private var propertiesButton: some View {
        Button("Edit Properties", systemImage: "slider.horizontal.3", action: onEditProperties)
            .accessibilityIdentifier("list.viewtabs.properties")
    }

    /// The current tab opens its options on a tap (a small chevron says so);
    /// other tabs switch on a tap and open their options on press-and-hold.
    private func tab<Options: View>(title: String, symbol: String, isSelected: Bool, id: String,
                                    action: @escaping () -> Void,
                                    @ViewBuilder options: () -> Options) -> some View {
        // Explicit HStack, not Label: inside a list row a Label picks up the
        // row's wide icon spacing.
        let label = HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(title)
            if isSelected {
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
        }
        .font(.subheadline.weight(isSelected ? .semibold : .regular))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .foregroundStyle(Color.primary)
        .background(isSelected ? tint.opacity(0.24) : Color(.tertiarySystemFill), in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())

        return Group {
            if isSelected {
                Menu { options() } label: { label }
            } else {
                Menu { options() } label: { label } primaryAction: { action() }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isSelected ? "Shows options for this view" : "Touch and hold for options")
        .accessibilityIdentifier("list.viewtabs.\(id)")
    }
}
