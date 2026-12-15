import SwiftUI

struct WatchDayView: View {
    let library: WatchLibrary
    @State private var adding = false
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        List {
            if let queue = library.outbox {
                if !queue.entries.isEmpty { activity(queue) }
                if let status = library.status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("watch.status")
                }
                if let agenda = queue.agenda {
                    ForEach(agenda.groups) { group in
                        if group.id == .today || !group.rows.isEmpty {
                            section(group, agenda: agenda, queue: queue)
                        }
                    }
                } else {
                    Section {
                        Text("Open Lists on your paired iPhone to load your day. You can still add items here.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button(action: library.refresh) {
                    Label(library.refreshing ? "Updating…" : "Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(library.refreshing || library.connection == .sample)
                .accessibilityIdentifier("watch.refresh")
            } footer: {
                if library.connection == .sample {
                    Text("Sample library · Offline")
                } else if let agenda = library.outbox?.agenda {
                    VStack(alignment: .leading, spacing: 2) {
                        if library.connection == .offline { Text("iPhone offline") }
                        Text("Updated \(agenda.generated, style: .relative) ago")
                    }
                } else if library.connection == .offline {
                    Text("Waiting for iPhone")
                }
            }
        }
        .navigationTitle("Lists")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("New Item", systemImage: "plus") { adding = true }
                    .tint(.blue)
                    .disabled(library.outbox == nil)
                    .accessibilityIdentifier("watch.add")
            }
        }
        .watchErrors(library, enabled: !adding)
        .sheet(isPresented: $adding) {
            WatchCaptureView(library: library).watchErrors(library)
        }
    }

    private func activity(_ queue: WatchOutbox) -> some View {
        let attention = queue.entries.filter(\.needsAttention).count
        return NavigationLink {
            WatchActivityView(library: library, queue: queue)
        } label: {
            if attention > 0 {
                Label("\(attention) to review", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            } else {
                Label("\(queue.entries.count) waiting", systemImage: "clock.arrow.circlepath")
            }
        }
        .accessibilityIdentifier("watch.activity")
    }

    private func section(_ group: WatchAgenda.Group, agenda: WatchAgenda, queue: WatchOutbox) -> some View {
        Section {
            if group.rows.isEmpty {
                Text("No items").foregroundStyle(.secondary)
            }
            ForEach(group.rows) { row in
                let checked = queue.hasCompletion(for: row)
                NavigationLink {
                    WatchEntryView(row: row, library: library, queue: queue)
                } label: {
                    WatchEntryLabel(row: row, checked: checked)
                        .privacySensitive()
                        .redacted(reason: dimmed ? .privacy : [])
                }
                .accessibilityIdentifier("watch.item.\(row.id.uuidString.lowercased())")
                .swipeActions {
                    if let revision = row.revision, !checked {
                        Button("Complete", systemImage: "checkmark") { library.submit(.complete(row.id, revision: revision)) }
                            .tint(.green)
                            .accessibilityIdentifier("watch.item.complete")
                    }
                }
            }
            if group.omitted > 0 {
                Text("\(group.omitted) more on iPhone").font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            switch group.id {
            case .today:
                if Calendar.current.isDateInToday(agenda.generated) {
                    Text("Today")
                } else {
                    Text(agenda.generated, format: .dateTime.weekday().day().month())
                }
            case .overdue: Text("Overdue").foregroundStyle(.red)
            case .next: Text("Scheduled")
            case .tasks: Text(agenda.defaultList ?? "Tasks").privacySensitive()
            }
        }
    }
}

private struct WatchEntryLabel: View {
    let row: WatchAgenda.Row
    let checked: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityLabel(checked ? "Marked complete" : row.kind.description)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .strikethrough(checked)
                    .lineLimit(2)
                    .foregroundStyle(checked ? .secondary : .primary)
                HStack(spacing: 4) {
                    WatchTime(row: row)
                    if row.alert { Image(systemName: "bell.fill").accessibilityLabel("Reminder") }
                    if row.repeats { Image(systemName: "repeat").accessibilityLabel("Repeats") }
                    if row.flagged { Image(systemName: "flag.fill").foregroundStyle(.orange).accessibilityLabel("Flagged") }
                }
                .font(.caption2)
                .foregroundStyle(overdue ? Color.red : .secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var overdue: Bool {
        !checked && row.revision != nil && (row.start.map { $0 < Calendar.current.startOfDay(for: .now) } ?? false)
    }

    private var color: Color {
        if checked { return .green }
        switch row.kind {
        case .task: return .blue
        case .note: return .yellow
        case .event: return .red
        }
    }

    private var symbol: String {
        if checked { return "checkmark.circle.fill" }
        if row.revision != nil { return "circle" }
        return row.kind == .note ? "note.text" : "calendar"
    }
}

private struct WatchTime: View {
    let row: WatchAgenda.Row

    var body: some View {
        if let date = row.start {
            if Calendar.current.isDateInToday(date) {
                if row.allDay { Text("All day") }
                else { Text(date, style: .time) }
            } else {
                Text(date, format: .dateTime.day().month(.abbreviated))
            }
        }
    }
}

private struct WatchEntryView: View {
    let row: WatchAgenda.Row
    let library: WatchLibrary
    let queue: WatchOutbox
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.title).font(.headline)
                Text(row.list).font(.footnote).foregroundStyle(.secondary)
                if let start = row.start {
                    schedule(from: start)
                }
                if row.alert { Label("Reminder", systemImage: "bell").font(.caption) }
                if row.repeats { Label("Repeats", systemImage: "repeat").font(.caption) }
                if row.flagged { Label("Flagged", systemImage: "flag").font(.caption) }
            }
            .padding(.vertical, 4)
            .privacySensitive()
            if queue.hasCompletion(for: row) {
                Label("Marked complete", systemImage: "checkmark")
            } else if queue.agenda?.row(row.id) != row {
                Text("This item changed. Check the updated list.").font(.footnote)
            } else if let revision = row.revision {
                Button("Mark Complete", systemImage: "checkmark") {
                    if library.submit(.complete(row.id, revision: revision)) { dismiss() }
                }
                .tint(.green)
                .accessibilityIdentifier("watch.detail.complete")
            }
        }
        .navigationTitle(row.kind.description)
    }

    @ViewBuilder
    private func schedule(from start: Date) -> some View {
        let calendar = Calendar.current
        let end = row.end.flatMap { $0 > start ? $0 : nil }
        if row.allDay {
            if let last = end?.addingTimeInterval(-1), last > start, !calendar.isDate(start, inSameDayAs: last) {
                Text((start..<last).formatted(date: .abbreviated, time: .omitted))
            } else {
                Text(start.formatted(date: .abbreviated, time: .omitted))
            }
            Text("All day").font(.caption)
        } else if calendar.isDateInToday(start), end.map({ calendar.isDateInToday($0) }) ?? true {
            if let end {
                Text("Today, \((start..<end).formatted(date: .omitted, time: .shortened))")
            } else {
                Text("Today, \(start, style: .time)")
            }
        } else if let end {
            Text((start..<end).formatted(date: .abbreviated, time: .shortened))
        } else {
            Text(start.formatted(date: .abbreviated, time: .shortened))
        }
    }
}

private extension WatchAgenda.Kind {
    var description: String {
        switch self {
        case .task: "Task"
        case .note: "Note"
        case .event: "Event"
        }
    }
}

private extension View {
    func watchErrors(_ library: WatchLibrary, enabled: Bool = true) -> some View {
        alert("Lists", isPresented: Binding(
            get: { enabled && library.problem != nil },
            set: { if !$0 { library.problem = nil } }
        )) {
            Button("OK", role: .cancel) { library.problem = nil }
                .accessibilityIdentifier("watch.error.close")
        } message: { Text(library.problem ?? "") }
    }
}
