import SwiftUI

struct SmartListToolbarMenu: View {
    let smartList: SmartList
    let prefs: ListViewPreferences
    @Bindable var calendarPreferences: CalendarPreferences

    private var prefsKey: String { "smart:\(smartList.rawValue)" }
    @Binding var currentViewMode: ListViewPreferences.ViewMode

    var body: some View {
        Menu {
            if smartList != .notes {
                CalendarOverflowActions()
                viewMenu
                Divider()
            }
            if smartList == .notes {
                sortControls
            } else if currentViewMode == .calendar {
                if smartList != .completed {
                    calendarCompletedToggle
                }
            } else {
                if smartList != .scheduled {
                    sortMenu
                }
                if smartList != .completed {
                    showCompletedButton
                    showPastEventsButton
                }
                if smartList == .scheduled {
                    showOverdueToggle
                }
            }
        } label: {
            Label("View Options", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu")
    }

    private var viewMenu: some View {
        let current = currentViewMode
        return Menu {
            Picker(selection: $currentViewMode) {
                ForEach(ListViewPreferences.ViewMode.queryModes, id: \.self) { mode in
                    Label(mode.label, systemImage: mode.systemImage)
                        .tag(mode)
                        .accessibilityIdentifier(
                            "smartlist.\(smartList.rawValue).menu.view.\(mode.rawValue)"
                        )
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            Label {
                Text("View As")
                Text(current.label)
            } icon: {
                Image(systemName: current == .calendar ? "square.grid.2x2" : current.systemImage)
            }
            .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.view")
        }
    }

    private var availableSortModes: [ListViewPreferences.SortMode] {
        smartList == .notes ? [.modified, .created, .alphabetical] : ListViewPreferences.SortMode.allCases
    }

    @ViewBuilder private var sortControls: some View {
        let currentMode = prefs.sort(for: prefsKey)
        Picker(selection: sortBinding) {
            ForEach(availableSortModes, id: \.self) { mode in
                Label(mode.label, systemImage: mode.systemImage)
                    .tag(mode)
                    .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.sort.\(mode.rawValue)")
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.inline)

        if currentMode != .manual {
            Picker(selection: sortDirectionBinding) {
                ForEach(ListViewPreferences.SortDirection.allCases, id: \.self) { direction in
                    Text(currentMode.directionLabel(direction)).tag(direction)
                        .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.sort.\(direction.rawValue)")
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        }
    }

    private var sortMenu: some View {
        let currentMode = prefs.sort(for: prefsKey)
        return Menu {
            sortControls
        } label: {
            Label {
                Text("Sort By")
                Text(currentMode.label)
            } icon: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.sort")
        }
    }

    private var showCompletedButton: some View {
        Button {
            showCompletedBinding.wrappedValue.toggle()
        } label: {
            Label(
                showCompletedBinding.wrappedValue ? "Hide Completed Items" : "Show Completed Items",
                systemImage: showCompletedBinding.wrappedValue ? "eye.slash" : "eye"
            )
        }
        .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.showCompleted")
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
        .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.showPastEvents")
    }

    private var showOverdueToggle: some View {
        Toggle(isOn: showOverdueBinding) {
            Label("Show Overdue", systemImage: "exclamationmark.triangle")
        }
        .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.showOverdue")
    }


    private var calendarCompletedToggle: some View {
        Toggle(isOn: $calendarPreferences.showCompletedItems) {
            Label("Show Completed Items", systemImage: "checkmark.circle")
        }
        .accessibilityIdentifier("smartlist.\(smartList.rawValue).menu.showCompleted")
    }

    private var sortBinding: Binding<ListViewPreferences.SortMode> {
        Binding(
            get: { prefs.sort(for: prefsKey) },
            set: { prefs.setSort($0, for: prefsKey) }
        )
    }

    private var sortDirectionBinding: Binding<ListViewPreferences.SortDirection> {
        Binding(
            get: { prefs.sortDirection(for: prefsKey) },
            set: { prefs.setSortDirection($0, for: prefsKey) }
        )
    }

    private var showPastEventsBinding: Binding<Bool> {
        Binding(
            get: { prefs.showPastEvents(for: prefsKey) },
            set: { prefs.setShowPastEvents($0, for: prefsKey) }
        )
    }

    private var showCompletedBinding: Binding<Bool> {
        Binding(
            get: { prefs.showCompleted(for: prefsKey) },
            set: { prefs.setShowCompleted($0, for: prefsKey) }
        )
    }

    private var showOverdueBinding: Binding<Bool> {
        Binding(
            get: { prefs.showOverdue(for: prefsKey) },
            set: { prefs.setShowOverdue($0, for: prefsKey) }
        )
    }
}
