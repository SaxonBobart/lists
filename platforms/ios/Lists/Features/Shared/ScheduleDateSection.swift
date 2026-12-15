import SwiftUI

struct ScheduleDateSection: View {
    let store: ItemStore
    let idPrefix: String
    let selectedType: Item.ItemType
    @Binding var due: Date
    @Binding var endDate: Date
    @Binding var allDay: Bool
    let expanded: Bool
    let reminderSubtitle: String?
    let pastReminder: Bool
    let cancelSnooze: (() -> Void)?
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
                EventDateRows(
                    idPrefix: idPrefix,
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
            .accessibilityIdentifier("\(idPrefix).reminder")

            if let cancelSnooze {
                Button("Cancel Snooze", systemImage: "bell.slash", action: cancelSnooze)
                    .accessibilityIdentifier("\(idPrefix).reminder.cancelsnooze")
            }
            if expanded || hasAlarm {
                Toggle(isOn: $hasAlarm) {
                    DetailFormRowLabel(title: "Alarm", systemImage: "alarm.waves.left.and.right")
                }
                .tint(.green)
                .accessibilityIdentifier("\(idPrefix).alarm")
            }
        } footer: {
            if hasAlarm || hasReminder {
                ScheduleDeliveryFooter(store: store, isAlarm: hasAlarm, pastReminder: pastReminder, idPrefix: idPrefix)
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
            tapTarget: hasDate ? onToggleDatePicker : nil,
            identifier: "\(idPrefix).due"
        )

        if hasDate && datePickerExpanded {
            DatePicker(
                "Date",
                selection: $due,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .accessibilityIdentifier("\(idPrefix).date.picker")
            .labelsHidden()
            .tint(.blue)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
        }

        DetailFormSplitToggleRow(
            title: "Time",
            subtitle: hasTime ? timeSubtitle : nil,
            systemImage: "clock",
            isOn: $hasTime,
            tapTarget: hasTime ? onToggleTimePicker : nil,
            identifier: "\(idPrefix).time"
        )

        if hasTime && timePickerExpanded {
            DatePicker(
                "Time",
                selection: $due,
                displayedComponents: .hourAndMinute
            )
            #if targetEnvironment(macCatalyst) || os(visionOS)
            .datePickerStyle(.compact)
            #else
            .datePickerStyle(.wheel)
            #endif
            .accessibilityIdentifier("\(idPrefix).time.picker")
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
            .accessibilityIdentifier("\(idPrefix).timezone")
        }
    }
}

/// A Form section renders one footer. Keep the alarm explanation and
/// the actual delivery status together so neither can hide the other.
struct ScheduleDeliveryFooter: View {
    let store: ItemStore
    let isAlarm: Bool
    let pastReminder: Bool
    let idPrefix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isAlarm {
                Text("Adds this item to Alarms. It uses a regular notification.")
                    .accessibilityIdentifier("\(idPrefix).alarm.explanation")
            }
            if pastReminder {
                Text("This reminder time has passed. Choose a later time to get a notification.")
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("\(idPrefix).reminder.past")
            } else {
                ReminderDeliveryNotice(store: store)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
