import SwiftUI

/// The phone supplies every tab, including List. Other platforms keep
/// their leading All tab with its own layout picker.
struct SavedViewTabs: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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

    enum Action { case makeDefault, moveLeft, moveRight }
    var defaultID: UUID?
    var onManage: ((DatabaseView, Action) -> Void)?
    var fields: [DatabaseField] = []
    var sortMenu: ListSortMenu? = nil
    var onGroup: ((DatabaseView, String?) -> Void)?

    private var labelFont: Font {
        #if targetEnvironment(macCatalyst)
        // Optimized Mac controls keep subheadline at caption size even
        // with an accessibility-size request. Keep these titles readable.
        dynamicTypeSize.isAccessibilitySize ? .title2 : .body
        #else
        .subheadline
        #endif
    }

    var body: some View {
        // Use smaller gaps if that saves a scroll. When even the compact
        // strip won't fit, keep full labels and comfortable scrolling.
        ViewThatFits(in: .horizontal) {
            row(compact: false).fixedSize(horizontal: true, vertical: false)
            row(compact: true).fixedSize(horizontal: true, vertical: false)
            scrollingRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scrollingRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                row(compact: false)
            }
            // Reopening the sidebar can narrow this row without changing
            // the selected tab. Keep its options chevron on screen.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 0, let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
            }
            .onChange(of: selectedID) {
                if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
                else { proxy.scrollTo("all") }
            }
        }
        // On a plain HStack an identifier would replace each button's own ID.
        .accessibilityIdentifier("list.viewtabs")
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 8) {
            if onManage == nil {
                tab(compact: compact, title: "All", symbol: allLayout.systemImage, isSelected: selectedID == nil, id: "all",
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
            }
            ForEach(views) { view in
                let id = view.id.uuidString.lowercased()
                tab(compact: compact, title: view.name,
                    symbol: ListViewPreferences.ViewMode(rawValue: view.layout)?.systemImage ?? "tablecells",
                    isSelected: selectedID == view.id, id: id,
                    action: { onSelect(view) }) {
                    if view.layout != "calendar", let sortMenu { sortMenu }
                    if view.layout == "columns", DatabaseGroupPicker.isPhone, let onGroup {
                        Menu("Group By", systemImage: "rectangle.3.group") {
                            DatabaseGroupPicker(view: view, fields: fields) { onGroup(view, $0) }
                                .pickerStyle(.inline)
                        }
                        .accessibilityIdentifier("list.viewtabs.group.\(id)")
                    }
                    Button("Edit View", systemImage: "pencil") { onEdit(view) }
                        .accessibilityIdentifier("list.viewtabs.edit.\(id)")
                    Button("Duplicate View", systemImage: "plus.square.on.square") {
                        onEdit(view.duplicate(in: views))
                    }
                    .accessibilityIdentifier("list.viewtabs.duplicate.\(id)")
                    if let onManage {
                        Button("Make Default", systemImage: "star") { onManage(view, .makeDefault) }
                            .disabled(defaultID == view.id)
                            .accessibilityIdentifier("list.viewtabs.default.\(id)")
                        Button("Move Left", systemImage: "arrow.left") { onManage(view, .moveLeft) }
                            .disabled(views.first?.id == view.id)
                            .accessibilityIdentifier("list.viewtabs.left.\(id)")
                        Button("Move Right", systemImage: "arrow.right") { onManage(view, .moveRight) }
                            .disabled(views.last?.id == view.id)
                            .accessibilityIdentifier("list.viewtabs.right.\(id)")
                    }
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
        .padding(.horizontal, compact ? 8 : 16)
        .padding(.vertical, 2)
    }

    private var propertiesButton: some View {
        Button("Edit Properties", systemImage: "slider.horizontal.3", action: onEditProperties)
            .accessibilityIdentifier("list.viewtabs.properties")
    }

    /// The current tab opens its options on a tap (a small chevron says so);
    /// other tabs switch on a tap and open their options on press-and-hold.
    private func tab<Options: View>(compact: Bool, title: String, symbol: String, isSelected: Bool, id: String,
                                    action: @escaping () -> Void,
                                    @ViewBuilder options: () -> Options) -> some View {
        // Explicit HStack, not Label: inside a list row a Label picks up the
        // row's wide icon spacing.
        let label = HStack(spacing: compact ? 4 : 6) {
            Image(systemName: symbol)
            Text(title)
            if isSelected {
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
        }
        .font(labelFont.weight(isSelected ? .semibold : .regular))
        .lineLimit(1)
        .padding(.horizontal, compact ? 8 : 14)
        .frame(minHeight: 36)
        .foregroundStyle(Color.primary)
        .background(isSelected ? tint.opacity(0.24) : Color(.tertiarySystemFill), in: Capsule())
        .frame(minWidth: 44, minHeight: 44)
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
        #if targetEnvironment(macCatalyst)
        .accessibilityHint(isSelected ? "Shows options for this view" : "Right-click for options")
        #else
        .accessibilityHint(isSelected ? "Shows options for this view" : "Touch and hold for options")
        #endif
        .accessibilityIdentifier("list.viewtabs.\(id)")
    }
}
