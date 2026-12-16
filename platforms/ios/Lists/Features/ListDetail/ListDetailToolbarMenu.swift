import SwiftUI

/// Overflow menu for a user list. Owns menu layout and preference bindings;
/// `ListDetailView` supplies the screen-routing actions.
struct ListDetailToolbarMenu: View {
    let listId: String
    let hasSections: Bool
    let prefs: ListViewPreferences
    var isMoving = false
    let onNewSection: () -> Void
    let onEditSections: () -> Void
    let onNewSublist: () -> Void
    let onSelectItems: () -> Void
    let onEditList: () -> Void
    let onDeleteList: () -> Void
    /// The first saved view gives the list a tab strip. Before then,
    /// view controls live together inside this menu.
    var viewMode: ListViewPreferences.ViewMode = .list
    /// Only lists with events offer Show/Hide Past Events.
    var hasEvents = false
    var viewActions: ListViewActions? = nil
    var selectsInList = false
    var onPaste: (() -> Void)? = nil

    var body: some View {
        Menu {
            CalendarOverflowActions()
            if let onPaste, ItemClipboard.shared.canPaste {
                Button("Paste", systemImage: "doc.on.clipboard", action: onPaste)
                    .accessibilityIdentifier("list.menu.paste")
                    .disabled(isMoving)
            }
            Divider()
            if let actions = viewActions {
                if let edit = actions.edit {
                    Menu("Views", systemImage: "rectangle.stack") {
                        if viewMode != .calendar {
                            ListSortMenu(listId: listId, prefs: prefs)
                        }
                        Button("New View", systemImage: "plus", action: actions.newView)
                            .accessibilityIdentifier("list.menu.view.new")
                        Button("Edit View", systemImage: "pencil", action: edit)
                            .accessibilityIdentifier("list.menu.view.edit")
                        Button("Duplicate View", systemImage: "plus.square.on.square", action: actions.duplicate)
                            .accessibilityIdentifier("list.menu.view.duplicate")
                        Button("Edit Properties", systemImage: "slider.horizontal.3", action: actions.editProperties)
                            .accessibilityIdentifier("list.menu.view.properties")
                    }
                    .accessibilityIdentifier("list.menu.views")
                    .disabled(isMoving)
                } else { viewMenu(actions).disabled(isMoving) }
            }
            if UIDevice.current.userInterfaceIdiom == .phone {
                Menu("Display Options", systemImage: "eye") {
                    showCompletedButton
                    if viewMode != .calendar && hasEvents { showPastEventsButton }
                }
                .accessibilityIdentifier("list.menu.display")
                if viewMode != .calendar { manageSectionsMenu.disabled(isMoving) }
            } else if viewMode != .calendar {
                ListSortMenu(listId: listId, prefs: prefs)
                showCompletedButton
                if hasEvents { showPastEventsButton }
                manageSectionsMenu.disabled(isMoving)
            } else {
                showCompletedButton
            }
            Divider()
            Button(action: onNewSublist) {
                Label("New Sublist", systemImage: "folder.badge.plus")
            }
            .accessibilityIdentifier("list.menu.newSublist")
            .disabled(isMoving)
            Button(action: onSelectItems) {
                Label(selectsInList ? "Select in List" : "Select Items", systemImage: "checkmark.circle")
            }
            .accessibilityIdentifier("list.menu.selectMode")
            .disabled(isMoving)
            Button(action: onEditList) {
                Label("Edit List", systemImage: "info.circle")
            }
            .accessibilityIdentifier("list.menu.edit")
            .disabled(isMoving)
            Button(role: .destructive, action: onDeleteList) {
                Label("Delete List", systemImage: "trash")
            }
            .tint(.red)
            .accessibilityIdentifier("list.menu.delete")
            .disabled(isMoving)
        } label: {
            Label("List Options", systemImage: "ellipsis")
                .foregroundStyle(.primary)
                .labelStyle(.iconOnly)
        }
        .accessibilityIdentifier("list.menu")
    }

    private func viewMenu(_ actions: ListViewActions) -> some View {
        Menu {
            Picker("Show As", selection: Binding(get: { viewMode }, set: { actions.setLayout($0) })) {
                ForEach(ListViewPreferences.ViewMode.availableForUserList(hasSections: hasSections), id: \.self) { mode in
                    Label(mode.label, systemImage: mode.systemImage)
                        .tag(mode)
                        .accessibilityIdentifier("list.menu.view.\(mode.rawValue)")
                }
            }
            .pickerStyle(.inline)
            .accessibilityIdentifier("list.menu.view.layout")
            Button("Edit Properties", systemImage: "slider.horizontal.3", action: actions.editProperties)
                .accessibilityIdentifier("list.menu.view.properties")
            Button("New View", systemImage: "plus", action: actions.newView)
                .accessibilityIdentifier("list.menu.view.new")
        } label: {
            Label {
                Text("View As")
                Text(viewMode.label)
            } icon: { Image(systemName: viewMode.systemImage) }
        }
        .accessibilityIdentifier("list.menu.view")
    }

    private var manageSectionsMenu: some View {
        Menu {
            Button(action: onNewSection) {
                Label("New Section", systemImage: "plus")
            }
            .accessibilityIdentifier("list.menu.newSection")
            Button(action: onEditSections) {
                Label("Edit Sections", systemImage: "pencil")
            }
            .disabled(!hasSections)
            .accessibilityIdentifier("list.menu.editSections")
        } label: {
            Label("Sections", systemImage: "list.bullet.below.rectangle")
        }
    }

    @ViewBuilder
    private var showCompletedButton: some View {
        Button {
            showCompletedBinding.wrappedValue.toggle()
        } label: {
            Label(
                showCompletedBinding.wrappedValue ? "Hide Completed Items" : "Show Completed Items",
                systemImage: showCompletedBinding.wrappedValue ? "eye.slash" : "eye"
            )
        }
        .accessibilityIdentifier("list.menu.showCompleted")
    }

    private var showPastEventsButton: some View {
        Button {
            showPastEventsBinding.wrappedValue.toggle()
        } label: {
            Label(
                showPastEventsBinding.wrappedValue ? "Hide Past Events" : "Show Past Events",
                systemImage: showPastEventsBinding.wrappedValue ? "calendar.badge.minus" : "calendar.badge.clock"
            )
        }
        .accessibilityIdentifier("list.menu.showPastEvents")
    }

    private var showCompletedBinding: Binding<Bool> {
        Binding(
            get: { prefs.showCompleted(for: listId) },
            set: { prefs.setShowCompleted($0, for: listId) }
        )
    }

    private var showPastEventsBinding: Binding<Bool> {
        Binding(
            get: { prefs.showPastEvents(for: listId) },
            set: { prefs.setShowPastEvents($0, for: listId) }
        )
    }
}

@MainActor
struct ListViewActions {
    let setLayout: (ListViewPreferences.ViewMode) -> Void
    let newView: () -> Void
    let editProperties: () -> Void
    var edit: (() -> Void)? = nil
    var duplicate: () -> Void = {}
}

struct ListSortMenu: View {
    let listId: String
    let prefs: ListViewPreferences

    var body: some View {
        let currentMode = prefs.sort(for: listId)
        Menu {
            Picker(selection: sortBinding) {
                ForEach(ListViewPreferences.SortMode.allCases, id: \.self) { mode in
                    Label(mode.label, systemImage: mode.systemImage).tag(mode)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)

            if currentMode != .manual {
                Picker(selection: sortDirectionBinding) {
                    ForEach(ListViewPreferences.SortDirection.allCases, id: \.self) { direction in
                        Text(currentMode.directionLabel(direction)).tag(direction)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
            }
        } label: {
            Label {
                Text("Sort By")
                Text(currentMode.label)
            } icon: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityIdentifier("list.menu.sort")
        }
    }

    private var sortBinding: Binding<ListViewPreferences.SortMode> {
        Binding(
            get: { prefs.sort(for: listId) },
            set: { prefs.setSort($0, for: listId) }
        )
    }

    private var sortDirectionBinding: Binding<ListViewPreferences.SortDirection> {
        Binding(
            get: { prefs.sortDirection(for: listId) },
            set: { prefs.setSortDirection($0, for: listId) }
        )
    }
}
