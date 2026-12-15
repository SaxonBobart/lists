import SwiftUI

/// The remote moves through a native list. Select a row to read its title
/// at full size. Neither selection nor focus changes anything on iPhone.
struct TelevisionDisplay: View {
    let list: TelevisionList
    let stop: () -> Void
    @FocusState private var focused: Int?

    var body: some View {
        NavigationStack {
            HStack(alignment: .center, spacing: 72) {
                summary
                    .frame(maxWidth: 540, maxHeight: .infinity, alignment: .leading)
                    .focusSection()
                List(list.rows) { row in
                    NavigationLink {
                        TelevisionTitle(row: row, listName: list.title)
                    } label: {
                        TelevisionRow(row: row)
                    }
                    .focused($focused, equals: row.id)
                    .accessibilityIdentifier("tv.row.\(row.id)")
                }
                .focusSection()
                .defaultFocus($focused, list.rows.first?.id)
            }
            .onExitCommand(perform: stop)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 28) {
            Image(systemName: "checklist")
                .font(.system(size: 78, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            Text(list.title)
                .font(.largeTitle.bold())
                .lineLimit(4)
                .minimumScaleFactor(0.68)
                .accessibilityAddTraits(.isHeader)
            if list.omitted > 0 {
                Text("First \(list.rows.count) of \(list.rows.count + list.omitted) items")
                    .foregroundStyle(.secondary)
            } else {
                Text(list.rows.count == 1 ? "1 item" : "\(list.rows.count) items").foregroundStyle(.secondary)
            }
            Button("Stop Showing", systemImage: "stop.circle", action: stop)
                .accessibilityIdentifier("tv.display.stop")
                .padding(.top, 22)
        }
    }
}

private struct TelevisionRow: View {
    let row: TelevisionList.Row

    var body: some View {
        HStack(spacing: 22) {
            Image(systemName: row.symbol)
                .frame(width: 54)
                .accessibilityLabel(row.kind.description)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).lineLimit(2)
                if let group = row.group {
                    Text(group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if row.flagged { Image(systemName: "flag.fill").accessibilityLabel("Flagged") }
            if let schedule = row.schedule {
                Text(schedule)
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 250, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, 10)
    }
}

private struct TelevisionTitle: View {
    let row: TelevisionList.Row
    let listName: String
    @Environment(\.dismiss) private var dismiss

    private var fullTitle: some View {
        Text(row.title)
            .font(.title.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 1400)
            .padding(.horizontal)
            .accessibilityIdentifier("tv.title.body")
    }

    var body: some View {
        VStack(spacing: 26) {
            Label(row.group ?? listName, systemImage: row.symbol)
                .font(.title3).foregroundStyle(.secondary)
                .lineLimit(2)
            ViewThatFits(in: .vertical) {
                fullTitle
                ScrollView { fullTitle }
                    .scrollBounceBehavior(.basedOnSize)
                    .focusable()
                    .accessibilityIdentifier("tv.title.scroll")
            }
            if let schedule = row.schedule {
                Text(schedule).font(.title3)
            }
            if row.flagged { Label("Flagged", systemImage: "flag.fill").foregroundStyle(.orange) }
            Button("Back to List") { dismiss() }
                .accessibilityIdentifier("tv.title.done")
        }
        .padding(.vertical)
    }
}

private extension TelevisionList.Kind {
    var description: String {
        switch self {
        case .task: "Task"
        case .note: "Note"
        case .event: "Event"
        }
    }
}

#if DEBUG
extension TelevisionList {
    static var example: TelevisionList {
        var rows: [Row] = []
        let beach = "By the water"
        let camp = "Camping"
        func add(_ title: String, group: String?, kind: Kind = .task, flagged: Bool = false, due: Date? = nil) {
            rows.append(Row(id: rows.count, title: title, kind: kind, group: group, flagged: flagged,
                            schedule: due?.formatted(date: .abbreviated, time: .shortened)))
        }
        add("Collect the kayaks", group: beach, kind: .event, due: .now.addingTimeInterval(7_200))
        add("Pack life jackets", group: beach, flagged: true)
        add("Check the tide times", group: beach)
        add("Bring two dry bags", group: beach)
        add("Book a powered campsite", group: camp, flagged: true)
        add("Borrow the folding chairs", group: camp)
        add("Check which tracks are open after the rain and pick a breakfast spot on the way home", group: camp)
        add("Tent poles and pegs", group: camp)
        return TelevisionList(title: "Weekend away", rows: rows, omitted: 0)
    }
}
#endif
