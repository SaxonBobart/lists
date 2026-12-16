import SwiftUI

/// Compact, native label/value rail shared by the on-page property controls.
struct DocumentPropertyRow<Value: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        LabeledContent {
            value()
                .foregroundStyle(.primary)
        } label: {
            Label(title, systemImage: systemImage)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .frame(minHeight: ListsDensity.actionSize)
        .contentShape(Rectangle())
    }
}

struct DocumentPropertyToggle: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    let identifier: String

    var body: some View {
        DocumentPropertyRow(title: title, systemImage: systemImage) {
            Toggle(isOn: $isOn) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize)
            }
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .tint(ListsTokens.accent)
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? "On" : "Off")
            .accessibilityIdentifier(identifier)
        }
    }
}

/// Page visibility is local UI preference; it never changes Markdown or item values.
struct DocumentPropertyVisibility: Equatable {
    var selected: Set<String> = []
    var hidden: Set<String> = []
    var collapsed = false

    func shows(_ field: DocumentPropertyKind, active: Bool) -> Bool {
        !hidden.contains(field.rawValue) && (active || selected.contains(field.rawValue))
    }

    mutating func add(_ field: DocumentPropertyKind) {
        selected.insert(field.rawValue)
        hidden.remove(field.rawValue)
    }

    mutating func hide(_ field: DocumentPropertyKind) {
        selected.remove(field.rawValue)
        hidden.insert(field.rawValue)
    }

    static func load(for id: UUID, defaults: UserDefaults = .standard) -> Self {
        Self(selected: Set(defaults.stringArray(forKey: key(id, "selected")) ?? []),
             hidden: Set(defaults.stringArray(forKey: key(id, "hidden")) ?? []),
             collapsed: defaults.bool(forKey: key(id, "collapsed")))
    }

    func save(for id: UUID, defaults: UserDefaults = .standard) {
        defaults.set(collapsed, forKey: Self.key(id, "collapsed"))
        defaults.set(selected.sorted(), forKey: Self.key(id, "selected"))
        defaults.set(hidden.sorted(), forKey: Self.key(id, "hidden"))
    }

    private static func key(_ id: UUID, _ kind: String) -> String {
        "lists.document.properties.\(kind).v1.\(id.uuidString.lowercased())"
    }
}

enum DocumentPropertyKind: String, CaseIterable, Identifiable {
    case flag, priority, tags, date, time, reminder, alarm, repeatRule, earlyReminder
    case allDay, completable, timeZone, history, source, section, list
    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .flag: "Flag"
        case .priority: "Priority"
        case .tags: "Tags"
        case .date: "Date & time"
        case .time: "Time"
        case .reminder: "Reminder"
        case .alarm: "Alarm"
        case .repeatRule: "Repeat"
        case .earlyReminder: "Early reminder"
        case .allDay: "All day"
        case .completable: "Completable"
        case .timeZone: "Time zone"
        case .history: "Completion history"
        case .source: "Calendar source"
        case .section: "Section"
        case .list: "List"
        }
    }

    var icon: String {
        switch self {
        case .flag: "flag"
        case .priority: "exclamationmark"
        case .tags: "number"
        case .date: "calendar"
        case .time: "clock"
        case .reminder: "bell"
        case .alarm: "alarm"
        case .repeatRule: "repeat"
        case .earlyReminder, .history: "clock.arrow.circlepath"
        case .allDay: "sun.max"
        case .completable: "checkmark.circle"
        case .timeZone: "globe"
        case .source: "calendar.badge.clock"
        case .section: "square.dashed"
        case .list: "tray"
        }
    }
}

struct DocumentAddPropertyPicker: View {
    let fields: [DocumentPropertyKind]
    let visible: Set<String>
    let hidden: Set<String>
    let unavailable: Set<String>
    let onAdd: (DocumentPropertyKind) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(fields) { field in
                        Button {
                            onAdd(field)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label(String(localized: field.title), systemImage: field.icon)
                                    if unavailable.contains(field.rawValue) {
                                        Text(field == .earlyReminder ? "Enable a reminder first" : field == .timeZone ? "Set a time first" : "Add a date first")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if visible.contains(field.rawValue) {
                                    Image(systemName: "checkmark").foregroundStyle(.secondary)
                                } else if hidden.contains(field.rawValue) {
                                    Text("Hidden · value kept").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(visible.contains(field.rawValue) || unavailable.contains(field.rawValue))
                        .accessibilityIdentifier("document.property.add.\(field.rawValue.lowercased())")
                    }
                } footer: {
                    Text("Long-press a property to hide it without clearing its value. Time and repeat need a date; early reminders need an enabled reminder.")
                }
            }
            .navigationTitle("Add property")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("document.property.picker.close")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DocumentPropertyToolbar<Controls: View, CompactControls: View, AddControl: View>: View {
    @ViewBuilder let controls: Controls
    @ViewBuilder let compactControls: CompactControls
    @ViewBuilder let addControl: AddControl

    var body: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { controls }.fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 4) { compactControls }.fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            addControl
        }
        .padding(.vertical, 4)
    }
}

/// Full-screen destination picker sharing the Home list row and disclosure style.
struct DocumentListHierarchyPicker: View {
    let store: ItemStore
    let selectedListID: String
    let onSelect: (ItemList) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var collapsed = Set(UserDefaults.standard.stringArray(forKey: "sidebar.collapsed.v1") ?? [])

    private var rows: [ListHierarchy.FlatRow] {
        ListHierarchy.flattenedRows(in: store.lists, expanded: { !collapsed.contains($0) })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button { onSelect(row.list) } label: {
                            SidebarListCellContent(list: row.list, depth: row.depth,
                                hasChildren: row.hasChildren, isCollapsed: collapsed.contains(row.id),
                                count: store.openItemCount(in: row.id))
                            .padding(.vertical, 7).padding(.horizontal, 16)
                            .frame(minHeight: ListsDensity.actionSize)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(row.list.name)
                        .accessibilityValue(row.id == selectedListID ? "Current list" : "")
                        .accessibilityIdentifier("document.listPicker.list.\(row.id.lowercased())")
                        .overlay(alignment: .trailing) {
                            if row.hasChildren {
                                Button {
                                    if collapsed.contains(row.id) { collapsed.remove(row.id) }
                                    else { collapsed.insert(row.id) }
                                    UserDefaults.standard.set(Array(collapsed).sorted(), forKey: "sidebar.collapsed.v1")
                                } label: {
                                    Color.clear.frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(collapsed.contains(row.id) ? "Expand \(row.list.name)" : "Collapse \(row.list.name)")
                                .accessibilityIdentifier("document.listPicker.disclosure.\(row.id.lowercased())")
                                .padding(.trailing, 8)
                            }
                        }
                        if row.id != rows.last?.id { Divider().padding(.leading, 64) }
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Move to List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("document.listPicker.cancel")
                }
            }
        }
    }
}

struct PropertyDisclosureButton: View {
    let count: Int
    let collapsed: Bool
    let identifier: String
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { toggle() }
        } label: {
            HStack(spacing: 6) {
                Text("Properties").font(.subheadline.weight(.semibold))
                Text(count, format: .number).font(.subheadline)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityIdentifier(identifier)
    }
}
