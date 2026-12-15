import SwiftUI

struct ScheduleRepeatSection: View {
    let idPrefix: String
    let repeatPresets: [RepeatPreset]
    @Binding var repeatPreset: RepeatPreset
    let repeatDisplay: String
    @Binding var endRepeatOn: Bool
    @Binding var endRepeatDate: Date
    let endRepeatSubtitle: String
    let hasReminder: Bool
    @Binding var earlyPreset: EarlyReminderPreset
    let earlyDisplay: String
    let onShowRepeatCustom: () -> Void
    let onShowEarlyCustom: () -> Void

    var body: some View {
        Section {
            Menu {
                ForEach(repeatPresets, id: \.self) { preset in
                    Button {
                        if preset == .custom { onShowRepeatCustom() }
                        else { repeatPreset = preset }
                    } label: {
                        if preset == repeatPreset {
                            Label(preset.displayName, systemImage: "checkmark")
                        } else {
                            Text(preset.displayName)
                        }
                    }
                    .accessibilityIdentifier("\(idPrefix).repeat.\(preset.rawValue.lowercased())")
                }
            } label: {
                DetailFormPickerRowLabel(
                    title: "Repeat",
                    value: repeatDisplay,
                    systemImage: repeatPreset == .never ? "repeat.badge.xmark" : "repeat"
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(idPrefix).repeat")

            if repeatPreset != .never {
                Toggle(isOn: $endRepeatOn) {
                    DetailFormRowLabel(
                        title: "End Repeat",
                        subtitle: endRepeatOn ? endRepeatSubtitle : nil,
                        systemImage: "calendar.badge.minus"
                    )
                }
                .tint(.green)
                .accessibilityIdentifier("\(idPrefix).repeat.end")

                if endRepeatOn {
                    DatePicker(
                        "",
                        selection: $endRepeatDate,
                        in: min(endRepeatDate, Date.now)...,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(.blue)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                    .accessibilityIdentifier("\(idPrefix).repeat.end.date")
                }
            }

            if hasReminder {
                Menu {
                    ForEach(EarlyReminderPreset.allCases, id: \.self) { preset in
                        Button {
                            if preset == .custom { onShowEarlyCustom() }
                            else { earlyPreset = preset }
                        } label: {
                            if preset == earlyPreset {
                                Label(preset.displayName, systemImage: "checkmark")
                            } else {
                                Text(preset.displayName)
                            }
                        }
                        .accessibilityIdentifier("\(idPrefix).early.\(preset.rawValue.lowercased())")
                    }
                } label: {
                    HStack {
                        DetailFormRowLabel(
                            title: "Early Reminder",
                            subtitle: earlyDisplay,
                            systemImage: "clock.arrow.circlepath"
                        )
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(idPrefix).early.reminder")
            }
        }
    }
}
