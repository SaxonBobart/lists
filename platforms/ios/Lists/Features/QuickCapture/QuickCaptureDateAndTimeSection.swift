import SwiftUI

struct QuickCaptureDateAndTimeSection: View {
    let selectedType: Item.ItemType
    @Binding var due: Date
    @Binding var endDate: Date
    @Binding var allDay: Bool
    let expanded: Bool
    let reminderSubtitle: String?
    let pastReminder: Bool
    @Binding var hasDate: Bool
    @Binding var hasTime: Bool
    @Binding var hasReminder: Bool
    @Binding var hasAlarm: Bool
    let datePickerExpanded: Bool
    let timePickerExpanded: Bool
    let dateSubtitle: String
    let timeSubtitle: String
    let timeZoneLabel: String
    let onToggleDatePicker: () -> Void
    let onToggleTimePicker: () -> Void
    let onShowTimeZonePicker: () -> Void

    var body: some View {
        Section {
            if selectedType == .event {
                QuickCaptureEventScheduleRows(
                    due: $due,
                    endDate: $endDate,
                    allDay: $allDay
                )
            } else {
                taskDateAndTimeRows
            }

            Toggle(isOn: $hasReminder) {
                DetailFormRowLabel(title: "Reminder", subtitle: reminderSubtitle, systemImage: "bell")
            }
            .tint(.green)
            .accessibilityIdentifier("quickcapture.reminder")

            if expanded || hasAlarm {
                Toggle(isOn: $hasAlarm) {
                    DetailFormRowLabel(title: "Alarm", systemImage: "alarm.waves.left.and.right")
                }
                .tint(.green)
                .accessibilityIdentifier("quickcapture.alarm")
            }
        } footer: {
            if hasAlarm {
                Text("Adds this item to Alarms. It uses a regular notification.")
            }
            if pastReminder {
                Text("This reminder time has passed. Choose a later time to get a notification.")
                    .foregroundStyle(ListsTokens.Semantic.warning)
                    .accessibilityIdentifier("quickcapture.reminder.past")
            }
        }
    }

    @ViewBuilder
    private var taskDateAndTimeRows: some View {
        DetailFormSplitToggleRow(
            title: "Date",
            subtitle: hasDate ? dateSubtitle : nil,
            systemImage: "calendar",
            isOn: $hasDate,
            tapTarget: hasDate ? onToggleDatePicker : nil
        )
        .accessibilityIdentifier("quickcapture.due")

        if hasDate && datePickerExpanded {
            DatePicker(
                "Date",
                selection: $due,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .accessibilityIdentifier("quickcapture.date.picker")
            .labelsHidden()
            .tint(.blue)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
        }

        DetailFormSplitToggleRow(
            title: "Time",
            subtitle: hasTime ? timeSubtitle : nil,
            systemImage: "clock",
            isOn: $hasTime,
            tapTarget: hasTime ? onToggleTimePicker : nil
        )
        .accessibilityIdentifier("quickcapture.time")

        if hasTime && timePickerExpanded {
            DatePicker(
                "Time",
                selection: $due,
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.wheel)
            .accessibilityIdentifier("quickcapture.time.picker")
            .labelsHidden()
            .tint(.blue)
            .frame(maxWidth: .infinity, alignment: .center)
            .clipped()
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))

            Button {
                onShowTimeZonePicker()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .center)
                    Text("Time Zone")
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(timeZoneLabel)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                        .font(.footnote)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("quickcapture.timezone")
        }
    }
}

struct QuickCaptureReminderMenu: View {
    let onRemind: (Date) -> Void
    let onChooseDate: (Bool) -> Void

    var body: some View {
        Section {
            Menu {
                Button("In 15 Minutes", systemImage: "clock") {
                    onRemind(Date.now.addingTimeInterval(15 * 60))
                }
                .accessibilityIdentifier("quickcapture.remind.quarter")
                Button("In an Hour", systemImage: "clock") {
                    onRemind(Date.now.addingTimeInterval(60 * 60))
                }
                .accessibilityIdentifier("quickcapture.remind.hour")
                Button("Tomorrow at \(ScheduleFormatting.timeSubtitle(for: ReminderPreferences.defaultTime()))",
                       systemImage: "sunrise") {
                    if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) {
                        onRemind(ReminderPreferences.defaultTime(on: tomorrow))
                    }
                }
                .accessibilityIdentifier("quickcapture.remind.tomorrow")
                Button("Choose Date and Time…", systemImage: "calendar.badge.clock") {
                    onChooseDate(true)
                }
                .accessibilityIdentifier("quickcapture.remind.choose")
                Divider()
                Button("Due Date Without Reminder…", systemImage: "calendar") {
                    onChooseDate(false)
                }
                .accessibilityIdentifier("quickcapture.date.only")
            } label: {
                DetailFormPickerRowLabel(title: "Remind Me", value: "", systemImage: "bell")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("quickcapture.remind")
        }
    }
}
