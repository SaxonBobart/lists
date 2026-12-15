import SwiftUI


struct CalendarAgendaEntryRow: View {
    let entry: CalendarEntry
    let color: Color
    let canToggle: Bool
    let onToggle: () -> Void
    let onOpen: () -> Void
    var onDuplicate: (() -> Void)?
    var actions: ItemActions? = nil
    var instanceIdentifier: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 4, height: 34)
                .accessibilityHidden(true)

            if entry.isCompletable {
                Button(action: onToggle) {
                    Image(systemName: entry.status == .completed ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(entry.status == .completed ? color : .secondary)
                }
                .buttonStyle(.plain)
                .disabled(!canToggle)
                .opacity(canToggle ? 1 : 0.45)
                .accessibilityLabel(entry.status == .completed ? "Mark incomplete" : "Mark complete")
                .accessibilityValue(entry.title.isEmpty ? "Untitled" : entry.title)
                .accessibilityIdentifier(
                    "\(resolvedIdentifier).toggle"
                )
            }

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title.isEmpty ? "Untitled" : entry.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .strikethrough(entry.status == .completed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        Label(timeLabel, systemImage: entry.type.calendarSystemImage)
                        if entry.hasRecurrence {
                            Image(systemName: "repeat")
                                .accessibilityLabel("Repeats")
                        }
                        if entry.reminderEnabled { Image(systemName: "bell").accessibilityLabel("Reminder") }
                        if entry.alarmEnabled { Image(systemName: "alarm").accessibilityLabel("Alarm") }
                        if entry.priority != .none {
                            Text(entry.priority == .high ? "!!!" : entry.priority == .medium ? "!!" : "!")
                                .accessibilityLabel("Priority, \(entry.priority.displayName)")
                        }
                        if entry.flagged {
                            Image(systemName: "flag.fill")
                                .accessibilityLabel("Flagged")
                        }
                        if entry.status == .missed {
                            Text("Missed")
                        } else if entry.isProjected {
                            Text("Future occurrence")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(resolvedIdentifier)
        }
        .padding(.vertical, 8)
        .contextMenu {
            if let actions { ItemActionsMenu(actions: actions) }
            else if let onDuplicate {
                Button(action: onDuplicate) {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
            }
        }
    }

    private var timeLabel: String {
        if entry.isAllDay { return "All day" }
        if entry.isTimeMarker { return entry.start.formatted(date: .omitted, time: .shortened) }
        return "\(entry.start.formatted(date: .omitted, time: .shortened))–\(entry.end.formatted(date: .omitted, time: .shortened))"
    }

    private var resolvedIdentifier: String {
        instanceIdentifier
            ?? "calendar.agenda.entry.\(entry.itemId.uuidString).\(entry.id.source.rawValue)"
    }
}

extension Item.ItemType {
    var calendarSystemImage: String {
        switch self {
        case .task:  return "checkmark.circle"
        case .note:  return "text.document"
        case .event: return "calendar"
        }
    }
}
