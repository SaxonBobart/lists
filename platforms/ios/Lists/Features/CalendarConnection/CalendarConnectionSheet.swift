import SwiftUI
import EventKit

/// One screen: permission, then every Apple calendar with an on/off switch.
/// Switching a calendar on imports it straight away into the list this
/// screen was opened from (or Inbox); each connected calendar can be pointed
/// at another list from its row.
struct CalendarConnectionSheet: View {
    let store: ItemStore
    var initialListID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var service = CalendarConnections.shared
    @State private var status = EKEventStore.authorizationStatus(for: .event)

    private var defaultListID: String {
        if let initialListID, store.lists.contains(where: { $0.id == initialListID && $0.deletedAt == nil }) { return initialListID }
        return ItemList.inboxId
    }
    private var activeLists: [ItemList] { store.lists.filter { $0.deletedAt == nil } }
    private var accounts: [(String, [CalendarConnectionSource])] {
        Dictionary(grouping: service.calendars, by: \.account)
            .map { ($0.key, $0.value) }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }
    private var unavailable: [CalendarConnections.Connection] {
        service.connections.filter { connection in
            connection.enabled && !service.calendars.contains { $0.id == connection.calendarID }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if service.authorized {
                    calendarSections
                } else {
                    permissionSection
                }
                if let error = service.error {
                    Text(error).foregroundStyle(.red).accessibilityIdentifier("calendar.connection.error")
                }
            }
            .navigationTitle("Connect Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
                        .accessibilityIdentifier("calendar.connection.done")
                }
                if service.busy {
                    ToolbarItem(placement: .topBarLeading) { ProgressView().accessibilityIdentifier("calendar.connection.busy") }
                }
            }
            .task {
                // Opening this screen is the request: ask straight away
                // instead of making people find an "Allow" button first.
                if status == .notDetermined || service.authorized { await service.requestAccess() }
                status = EKEventStore.authorizationStatus(for: .event)
            }
            .refreshable { await service.refresh(store: store) }
        }
        .tint(ListsTokens.accent)
    }

    @ViewBuilder private var permissionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "calendar").font(.largeTitle).foregroundStyle(ListsTokens.accent)
                Text("See your Apple Calendar events in Lists").font(.headline)
                Text("Pick which calendars to show. Lists only reads them; nothing you do here changes Apple Calendar.")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
            if status == .denied || status == .restricted || status == .writeOnly {
                Button("Turn On Calendar Access in Settings", systemImage: "gear") {
                    openURL(URL(string: UIApplication.openSettingsURLString)!)
                }.accessibilityIdentifier("calendar.connection.settings")
            } else {
                Button("Allow Calendar Access", systemImage: "calendar.badge.plus") {
                    Task { await service.requestAccess(); status = EKEventStore.authorizationStatus(for: .event) }
                }.accessibilityIdentifier("calendar.connection.authorize")
            }
        }
    }

    @ViewBuilder private var calendarSections: some View {
        if service.calendars.isEmpty {
            Section {
                Text("No calendars on this iPhone yet. Add an account in the Calendar app, then come back.")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(accounts, id: \.0) { account, calendars in
            Section {
                ForEach(calendars) { calendar in
                    calendarRow(calendar)
                }
            } header: {
                Text(account)
            } footer: {
                if account == accounts.last?.0 {
                    Text("Switched-on calendars stay up to date while Lists is open. Edit the copies freely; Apple Calendar never changes.")
                }
            }
        }
        if !unavailable.isEmpty {
            Section("No Longer Available") {
                ForEach(unavailable) { connection in
                    HStack {
                        Text(connection.name)
                        Spacer()
                        Button("Remove") { service.disconnect(connection.id) }
                            .accessibilityIdentifier("calendar.connection.remove.\(connection.id.uuidString.lowercased())")
                    }
                }
            }
        }
    }

    private func calendarRow(_ calendar: CalendarConnectionSource) -> some View {
        let connection = service.connection(forCalendar: calendar.id)
        let isOn = connection?.enabled == true
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                if on { Task { await service.turnOn(calendar, listID: defaultListID, store: store) } }
                else if let connection { service.disconnect(connection.id) }
            })) {
                HStack(spacing: 10) {
                    Circle().fill(calendar.color.map { Color(cgColor: $0) } ?? ListsTokens.accent)
                        .frame(width: 12, height: 12)
                    Text(calendar.title)
                }
            }
            .disabled(service.busy)
            .accessibilityIdentifier("calendar.connection.toggle.\(calendar.id.lowercased())")
            if let connection, isOn {
                Menu {
                    Picker("Show in", selection: Binding(get: { connection.listID }, set: { service.move(connection.id, toList: $0) })) {
                        ForEach(activeLists) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    Label("Shows in \(activeLists.first { $0.id == connection.listID }?.name ?? "a removed list")",
                          systemImage: "arrow.turn.down.right")
                        .font(.subheadline)
                }
                .accessibilityIdentifier("calendar.connection.destination.\(calendar.id.lowercased())")
                if let error = service.connectionErrors[connection.id] {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                let conflicts = store.items.filter {
                    $0.deletedAt == nil && $0.calendarImport?.connectionID == connection.id && $0.calendarImport?.conflicts.isEmpty == false
                }
                if !conflicts.isEmpty {
                    NavigationLink("Review \(conflicts.count) changed in both apps") {
                        List(conflicts) { item in
                            NavigationLink(item.title) { CalendarSourceView(store: store, itemID: item.id) }
                                .accessibilityIdentifier("calendar.connection.item.\(item.id.uuidString.lowercased())")
                        }.navigationTitle("Changed in Both Apps")
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("calendar.connection.conflicts.\(connection.id.uuidString.lowercased())")
                }
            }
        }
    }
}

struct CalendarSourceView: View {
    let store: ItemStore
    let itemID: UUID
    @State private var error: String?
    var body: some View {
        Form {
            if let item = store.item(itemID), let origin = item.calendarImport {
                Section("Apple Calendar · \(origin.calendarName)") {
                    Text(item.title).font(.headline)
                    Text(origin.detached ? "Updates stopped" : "Incoming connection")
                    Text("Last checked \(origin.checkedAt.formatted())")
                    if origin.sourceUnavailable { Text("No longer returned by the source. It may have been removed or moved outside the import range. Your item has been kept.") }
                }
                Section("Latest Source Values") {
                    LabeledContent("Title", value: origin.baseline.title)
                    Text(origin.baseline.body)
                    Text("\(origin.baseline.start.formatted()) – \(origin.baseline.end.formatted())")
                }
                ForEach(origin.conflicts, id: \.self) { field in
                    Section("\(field.label) Changed in Both Apps") {
                        Button("Keep Mine") { resolve(field, source: false, item: item) }
                            .accessibilityIdentifier("calendar.source.keep.\(field.rawValue)")
                        Button("Use Apple Calendar’s \(field.label)") { resolve(field, source: true, item: item) }
                            .accessibilityIdentifier("calendar.source.accept.\(field.rawValue)")
                    }
                }
                if !origin.detached {
                    Button("Stop Receiving Updates") {
                        var updated = item; updated.calendarImport?.detached = true
                        updated.calendarImport?.conflicts = []
                        save(updated)
                    }.accessibilityIdentifier("calendar.source.detach")
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Calendar Source")
    }
    private func resolve(_ field: CalendarImport.Field, source: Bool, item: Item) {
        save(CalendarImport.resolve(field, useSource: source, item: item))
    }
    private func save(_ item: Item) {
        Task { do { try await store.update(item) } catch { self.error = error.localizedDescription } }
    }
}
