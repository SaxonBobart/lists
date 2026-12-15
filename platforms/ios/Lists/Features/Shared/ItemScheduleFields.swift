import SwiftUI

enum SchedulePicker {
    case none, date, time
}

/// One set of scheduling controls for capture, document, list and calendar.
struct ItemScheduleFields: View {
    let store: ItemStore
    @Binding var draft: QuickCaptureDraft
    @Binding var expandedPicker: SchedulePicker
    let showsDetails: Bool
    let idPrefix: String
    var endEditing: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showRepeatCustom = false
    @State private var showEarlyCustom = false
    @State private var showTimeZonePicker = false

    var body: some View {
        let item = draft.makeItem()
        let fire = draft.hasReminder ? NotificationScheduler.effectiveFireDate(for: item) : nil
        return Group {
            ReminderTimeline(fire: fire) { now in
                schedule(item: item, fire: fire, now: now)
            }
            if draft.hasScheduledDate && (showsDetails || draft.repeatPreset != .never || draft.earlyPreset != .none) {
                repeats
            }
        }
        .sheet(isPresented: $showRepeatCustom) {
            CustomRepeatSheet(initialRRule: draft.customRRule, startDate: draft.due) { rule in
                draft.customRRule = rule
                draft.repeatPreset = .custom
            }
        }
        .sheet(isPresented: $showEarlyCustom) {
            EarlyReminderCustomSheet(
                initialValue: draft.customEarly?.value ?? 5,
                initialUnit: draft.customEarly?.unit ?? .minute
            ) { value, unit in
                draft.customEarly = EarlyReminder(value: value, unit: unit)
                draft.earlyPreset = .custom
            }
        }
        .sheet(isPresented: $showTimeZonePicker) {
            TimeZonePickerSheet(identifier: $draft.dueTimeZone)
        }
    }

    private func schedule(item: Item, fire: Date?, now: Date) -> some View {
        let snoozed = item.snoozedUntil.map { $0 > now } == true
        return ScheduleDateSection(
            store: store,
            idPrefix: idPrefix,
            selectedType: draft.selectedType,
            due: Binding(get: { draft.due }, set: { draft.moveStart(to: $0) }),
            endDate: Binding(get: {
                draft.allDay ? EventDefaults.lastDay(start: draft.due, end: draft.endDate) : draft.endDate
            }, set: { draft.setEventEnd($0) }),
            allDay: Binding(get: { draft.allDay }, set: { draft.setEventAllDay($0) }),
            expanded: showsDetails,
            reminderSubtitle: draft.reminderSubtitle,
            pastReminder: fire.map { $0 <= now } == true,
            cancelSnooze: snoozed ? { draft.snooze = nil } : nil,
            hasDate: Binding(get: { draft.hasDate }, set: { enabled in
                changePicker(enabled ? .date : .none) { draft.setDateEnabled(enabled) }
            }),
            hasTime: Binding(get: { draft.hasTime }, set: { enabled in
                changePicker(enabled ? .time : .none) { draft.setTimeEnabled(enabled) }
            }),
            hasReminder: Binding(get: { draft.hasReminder }, set: { enabled in
                let pickTime = enabled && !draft.hasScheduledDate
                changePicker(pickTime ? .time : .none) { draft.setReminderEnabled(enabled) }
            }),
            hasAlarm: Binding(get: { draft.hasAlarm }, set: { enabled in
                changePicker(enabled && draft.selectedType != .event ? .time : .none) {
                    draft.setAlarmEnabled(enabled)
                }
            }),
            datePickerExpanded: expandedPicker == .date,
            timePickerExpanded: expandedPicker == .time,
            dateSubtitle: ScheduleFormatting.relativeDateSubtitle(for: draft.due),
            timeSubtitle: ScheduleFormatting.timeSubtitle(for: draft.due),
            timeZoneLabel: TimeZoneLabel.display(for: draft.dueTimeZone),
            onToggleDatePicker: { changePicker(expandedPicker == .date ? .none : .date) {} },
            onToggleTimePicker: { changePicker(expandedPicker == .time ? .none : .time) {} },
            onShowTimeZonePicker: { showTimeZonePicker = true }
        )
    }

    private var repeats: some View {
        ScheduleRepeatSection(
            idPrefix: idPrefix,
            repeatPresets: RepeatPreset.taskOptions,
            repeatPreset: $draft.repeatPreset,
            repeatDisplay: currentRepeatDisplay,
            endRepeatOn: $draft.endRepeatOn,
            endRepeatDate: $draft.endRepeatDate,
            endRepeatSubtitle: ScheduleFormatting.longDate(draft.endRepeatDate),
            hasReminder: draft.hasReminder,
            earlyPreset: $draft.earlyPreset,
            earlyDisplay: currentEarlyDisplay,
            onShowRepeatCustom: { showRepeatCustom = true },
            onShowEarlyCustom: { showEarlyCustom = true }
        )
        .onChange(of: draft.repeatPreset) { _, preset in
            if preset == .never { draft.endRepeatOn = false }
            else if draft.selectedType == .event { draft.keepEventSchedule() }
        }
    }

    private var currentRepeatDisplay: String {
        if draft.repeatPreset == .custom {
            return draft.customRRule.flatMap { RecurrenceRule.parse($0)?.shortLabel } ?? "Custom"
        }
        return draft.repeatPreset.displayName
    }

    private var currentEarlyDisplay: String {
        if draft.earlyPreset == .custom {
            return CustomEarlyReminder.displayName(for: draft.customEarly)
        }
        return draft.earlyPreset.displayName
    }

    private func changePicker(_ picker: SchedulePicker, update: () -> Void) {
        if picker != .none { endEditing() }
        withAnimation(reduceMotion ? nil : .smooth) {
            update()
            expandedPicker = picker
        }
    }

}
