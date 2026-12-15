import SwiftUI

/// Plain-language values shared by the compact capture row and the page.
struct ScheduleSummary: Equatable {
    let date: String
    let reminder: String?
    let repeats: String?
    let isPastReminder: Bool
    let isEvent: Bool
    let isAlarm: Bool

    init?(_ item: Item, now: Date = .now, calendar: Calendar = .current) {
        guard let start = item.due else { return nil }
        isEvent = item.type == .event
        isAlarm = item.triggers?.alarm?.enabled == true
        func day(_ date: Date) -> String {
            if calendar.isDate(date, inSameDayAs: now) { return "Today" }
            if let next = calendar.date(byAdding: .day, value: 1, to: now),
               calendar.isDate(date, inSameDayAs: next) { return "Tomorrow" }
            return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
        }
        func time(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
        }
        let startDay = day(start)
        if isEvent {
            let end = item.end ?? EventDefaults.defaultEnd(for: start, allDay: item.dueAllDay, calendar: calendar)
            if item.dueAllDay {
                let last = EventDefaults.lastDay(start: start, end: end, calendar: calendar)
                let span = calendar.isDate(start, inSameDayAs: last) ? startDay : "\(startDay) – \(day(last))"
                date = "\(span) · All day"
            } else if calendar.isDate(start, inSameDayAs: end) {
                date = "\(startDay) · \(time(start)) – \(time(end))"
            } else {
                date = "\(startDay), \(time(start)) – \(day(end)), \(time(end))"
            }
        } else {
            date = item.dueAllDay ? startDay : "\(startDay), \(time(start))"
        }
        if item.reminder?.enabled == true, !item.isComplete(at: now),
           let fire = NotificationScheduler.effectiveFireDate(for: item, calendar: calendar) {
            reminder = "\(day(fire)), \(time(fire))"
            isPastReminder = fire <= now
        } else {
            reminder = nil
            isPastReminder = false
        }
        repeats = item.recurrence.map { RepeatPreset.summary(forRRule: RRuleParts.splitUntil(from: $0.rrule).base) }
    }

    var symbol: String {
        if isEvent || reminder == nil { return "calendar" }
        return isAlarm ? "alarm" : "bell"
    }

    var additionalReminder: String? {
        guard let reminder else { return nil }
        if reminder == date && !isEvent && !isPastReminder { return nil }
        return isPastReminder ? "Reminder passed · \(reminder)" : "Reminder · \(reminder)"
    }
}

struct ScheduleSummaryButton: View {
    let summary: ScheduleSummary
    let identifier: String
    let onEdit: () -> Void

    var body: some View {
        Button(action: onEdit) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: summary.symbol)
                    .frame(width: 24)
                    .foregroundStyle(ListsTokens.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.date)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let reminder = summary.additionalReminder {
                        Text(reminder)
                            .font(.subheadline)
                            .foregroundStyle(summary.isPastReminder ? Color.primary : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let repeats = summary.repeats {
                        Label(repeats, systemImage: "repeat")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([summary.isEvent ? "Event" : "Due", summary.date,
                             summary.reminder.map { "Reminder \($0)" }, summary.repeats]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Edit date and time")
        .accessibilityIdentifier(identifier)
    }
}

/// The schedule describes the requested time. Delivery is a separate system
/// choice, so never present an authorization prompt just by opening a page.
struct ReminderDeliveryNotice: View {
    let store: ItemStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var status: NotificationDeliveryStatus?
    @State private var requesting = false

    static func message(for status: NotificationDeliveryStatus) -> String? {
        switch status {
        case .notDetermined: "Allow notifications to receive reminders."
        case .denied: "Notifications are off for Lists."
        case .quiet: "Reminders are delivered quietly."
        case .summarized: "Scheduled Summary may delay reminders."
        case .enabled: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let status, let message = Self.message(for: status) {
                Text(message)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .fixedSize(horizontal: false, vertical: true)
                Button(status == .notDetermined ? "Allow Notifications" : "Notification Settings") {
                    if status == .notDetermined {
                        requesting = true
                        Task {
                            if await NotificationScheduler.shared.requestAuthorizationIfNeeded() {
                                store.reminderPreferencesChanged()
                            }
                            self.status = await NotificationScheduler.shared.deliveryStatus()
                            requesting = false
                        }
                    } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        openURL(url)
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(ListsTokens.accent)
                .fontWeight(.medium)
                .disabled(requesting)
                .accessibilityIdentifier("schedule.delivery.settings")
            }
        }
        .font(.footnote)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let previous = status
            status = await NotificationScheduler.shared.deliveryStatus()
            if previous == .denied && status != .denied {
                store.reminderPreferencesChanged()
            }
        }
    }
}
