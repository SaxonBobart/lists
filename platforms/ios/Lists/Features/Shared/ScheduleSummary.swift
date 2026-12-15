import SwiftUI

/// Plain-language values shared by the compact capture row and the page.
struct ScheduleSummary: Equatable {
    let date: String
    private(set) var stackedDate: String?
    let reminder: String?
    let repeats: String?
    let isPastReminder: Bool
    let snooze: String?
    let isEvent: Bool
    let isAlarm: Bool

    init?(_ item: Item, now: Date = .now, calendar: Calendar = .current) {
        guard let start = item.due else { return nil }
        snooze = item.snoozedUntil.flatMap { Self.snoozeDescription(until: $0, now: now, calendar: calendar) }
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
                let times = "\(time(start)) – \(time(end))"
                date = "\(startDay) · \(times)"
                stackedDate = "\(startDay)\n\(times)"
            } else {
                let first = "\(startDay), \(time(start))"
                let last = "\(day(end)), \(time(end))"
                date = "\(first) – \(last)"
                stackedDate = "\(first) –\n\(last)"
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

    static func snoozeDescription(until date: Date, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard date > now else { return nil }
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened,
                                                   calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return "Snoozed until \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Snoozed until tomorrow at \(time)"
        }
        let formatted = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                        calendar: calendar, timeZone: calendar.timeZone))
        return "Snoozed until \(formatted)"
    }

    var symbol: String {
        if isEvent || reminder == nil { return "calendar" }
        return isAlarm ? "alarm" : "bell"
    }

    var spokenReminder: String? {
        if let snooze { return snooze }
        guard let reminder else { return nil }
        if reminder == date && !isEvent {
            if isPastReminder { return "Reminder passed" }
            return isAlarm ? "Alarm" : "Reminder"
        }
        return isPastReminder ? "Reminder passed, \(reminder)" : "Reminder \(reminder)"
    }

    var additionalReminder: String? {
        guard let reminder else { return nil }
        if let snooze { return snooze }
        if reminder == date && !isEvent { return isPastReminder ? "Reminder passed" : nil }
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
                    if let split = summary.stackedDate {
                        ViewThatFits(in: .horizontal) {
                            Text(summary.date).fixedSize()
                            Text(split).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(.primary)
                    } else {
                        Text(summary.date)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
                             summary.spokenReminder, summary.repeats]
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

/// Refresh visible content at the alert, on return and after a clock change.
/// Read the actual wall time even if a scheduled update arrives early.
struct ReminderTimeline<Content: View>: View {
    let fire: Date?
    @ViewBuilder var content: (Date) -> Content

    @Environment(\.scenePhase) private var phase
    @State private var now = Date.now
    @State private var revision = 0

    private struct Update: Equatable {
        let fire: Date?
        let phase: ScenePhase
        let revision: Int
    }

    var body: some View {
        content(now)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                revision += 1
            }
            .task(id: Update(fire: fire, phase: phase, revision: revision)) {
                now = .now
                guard let fire, phase != .background else { return }
                while fire > now && !Task.isCancelled {
                    let delay = min(fire.timeIntervalSince(now), 86_400)
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    now = .now
                }
            }
    }
}
