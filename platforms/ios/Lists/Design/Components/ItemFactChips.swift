import SwiftUI

/// Date/end/repeat/reminder/alarm/priority/flag chips for row-like item
/// surfaces. Tags stay separate because normal rows render tag text, while
/// inline editing swaps the tag line for an editable field.
struct ItemFactChips: View {
    let item: Item
    let isOverdue: Bool
    var wraps: Bool = true
    var todayListName: String?

    var body: some View {
        if Self.hasFacts(for: item) {
            Group {
                if todayListName != nil {
                    ViewThatFits(in: .horizontal) {
                        chipsLine
                        VStack(alignment: .leading, spacing: 2) {
                            WrapLayout(verticalSpacing: 2) { dateChip; endChip; repeatChip }
                            WrapLayout(verticalSpacing: 2) { reminderChip; alarmChip; priorityChip; flagChip }
                            sourceChip
                        }
                    }
                } else if wraps {
                    ViewThatFits(in: .horizontal) {
                        chipsLine
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) { dateChip; endChip; repeatChip }
                            HStack(spacing: 6) { reminderChip; alarmChip; priorityChip; flagChip }
                        }
                    }
                } else {
                    chipsLine
                }
            }
            .font(ListsTypography.footnote)
            .foregroundStyle(ListsTokens.Foreground.secondary)
            .lineLimit(1)
        }
    }

    static func hasFacts(for item: Item) -> Bool {
        dateString(for: item) != nil
            || endString(for: item) != nil
            || item.recurrence?.rrule != nil
            || item.reminder?.enabled == true
            || item.triggers?.alarm?.enabled == true
            || item.priority != .none
            || item.flagged
    }

    static func dateString(
        for item: Item, inToday: Bool = false, now: Date = .now, calendar: Calendar = .current
    ) -> String? {
        guard let due = item.due else { return nil }
        if inToday && calendar.isDate(due, inSameDayAs: now) {
            guard item.dueAllDay else { return time(due, calendar: calendar) }
            return item.type == .event ? "All day" : nil
        }
        let day = DatabaseDateText.dayText(due, now: now, calendar: calendar)
        return item.dueAllDay ? day : "\(day), \(time(due, calendar: calendar))"
    }

    static func endString(for item: Item, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard item.type == .event, let end = item.end else { return nil }
        if let due = item.due {
            if item.dueAllDay {
                let last = EventDefaults.lastDay(start: due, end: end, calendar: calendar)
                guard !calendar.isDate(due, inSameDayAs: last) else { return nil }
                return DatabaseDateText.dayText(last, now: now, calendar: calendar)
            }
            if calendar.isDate(end, inSameDayAs: due) { return time(end, calendar: calendar) }
        }
        let day = DatabaseDateText.dayText(end, now: now, calendar: calendar)
        return item.dueAllDay ? day : "\(day), \(time(end, calendar: calendar))"
    }

    /// A bell next to a time normally means "at this time". Show the
    /// actual delivery time when that would be ambiguous.
    static func alertTime(for item: Item, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard item.reminder?.enabled == true,
              item.dueAllDay || item.reminder?.early != nil || item.snoozedUntil != nil,
              !item.isComplete(at: now),
              let fire = NotificationScheduler.effectiveFireDate(for: item, calendar: calendar)
        else { return nil }
        let clock = time(fire, calendar: calendar)
        guard !calendar.isDate(fire, inSameDayAs: now) else { return clock }
        return "\(DatabaseDateText.dayText(fire, now: now, calendar: calendar)), \(clock)"
    }

    static func todayReminder(for item: Item, now: Date, calendar: Calendar = .current) -> (text: String?, passed: Bool) {
        guard item.reminder?.enabled == true, !item.isComplete(at: now),
              let fire = NotificationScheduler.effectiveFireDate(for: item, calendar: calendar)
        else { return (nil, false) }
        if let until = item.snoozedUntil,
           let snooze = ScheduleSummary.snoozeDescription(until: until, now: now, calendar: calendar) {
            return (snooze, false)
        }
        let time = alertTime(for: item, now: now, calendar: calendar)
        guard fire <= now else { return (time, false) }
        return (time.map { "Reminder passed · \($0)" } ?? "Reminder passed", true)
    }

    private static func time(_ date: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                        calendar: calendar, timeZone: calendar.timeZone))
    }

    @ViewBuilder private var sourceChip: some View {
        if let name = todayListName {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .accessibilityHidden(true)
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityLabel(Text("List, \(name)"))
            }
        }
    }

    private var chipsLine: some View {
        HStack(spacing: 6) {
            dateChip
            endChip
            repeatChip
            reminderChip
            alarmChip
            priorityChip
            flagChip
            sourceChip
        }
    }

    @ViewBuilder private var dateChip: some View {
        if let date = Self.dateString(for: item, inToday: todayListName != nil) {
            Text(date)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isOverdue
                                 ? ListsTokens.Semantic.danger
                                 : ListsTokens.Foreground.secondary)
        }
    }

    @ViewBuilder private var endChip: some View {
        if let end = Self.endString(for: item) {
            Text("→ \(end)")
                .lineLimit(1)
                .fixedSize()
        }
    }

    @ViewBuilder private var repeatChip: some View {
        if let rrule = item.recurrence?.rrule {
            HStack(spacing: 3) {
                Image(systemName: "repeat")
                    .accessibilityHidden(true)
                Text(RepeatPreset.summary(forRRule: rrule))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var priorityChip: some View {
        if item.priority != .none {
            Text(priorityText)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(priorityColor)
                .accessibilityLabel("Priority, \(item.priority.displayName)")
        }
    }

    @ViewBuilder private var reminderChip: some View {
        if item.reminder?.enabled == true {
            if todayListName != nil {
                ReminderTimeline(fire: NotificationScheduler.effectiveFireDate(for: item)) { now in
                    let status = Self.todayReminder(for: item, now: now)
                    HStack(spacing: 4) {
                        if !status.passed { reminderBell }
                        if let text = status.text { Text(text).lineLimit(2) }
                    }
                }
            } else if let until = item.snoozedUntil {
                ReminderTimeline(fire: until) { now in
                    let title = ScheduleSummary.snoozeDescription(until: until, now: now)
                    HStack(spacing: 4) {
                        reminderBell
                        if let title { Text(title).lineLimit(2) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title ?? "Reminder")
                }
            } else {
                reminderBell
            }
        }
    }

    private var reminderBell: some View {
        Image(systemName: "bell.fill")
            .foregroundStyle(ListsTokens.Semantic.info)
            .accessibilityLabel("Reminder")
    }

    @ViewBuilder private var alarmChip: some View {
        if item.triggers?.alarm?.enabled == true {
            Image(systemName: "alarm.waves.left.and.right")
                .foregroundStyle(ListsTokens.Semantic.danger)
                .accessibilityLabel("Alarm")
        }
    }

    @ViewBuilder private var flagChip: some View {
        if item.flagged {
            Image(systemName: "flag.fill")
                .foregroundStyle(ListsTokens.Semantic.warning)
                .accessibilityLabel("Flagged")
        }
    }

    private var priorityText: String {
        switch item.priority {
        case .high:   return "!!!"
        case .medium: return "!!"
        case .low:    return "!"
        case .none:   return ""
        }
    }

    private var priorityColor: Color {
        switch item.priority {
        case .high:   return .red
        case .medium: return .orange
        case .low:    return .yellow
        case .none:   return .clear
        }
    }
}
