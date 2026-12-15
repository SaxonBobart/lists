import SwiftUI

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
                Button("Tomorrow, \(ScheduleFormatting.timeSubtitle(for: ReminderPreferences.defaultTime()))",
                       systemImage: "sunrise") {
                    if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) {
                        onRemind(ReminderPreferences.defaultTime(on: tomorrow))
                    }
                }
                .accessibilityIdentifier("quickcapture.remind.tomorrow")
                Button("Pick a Date & Time…", systemImage: "calendar.badge.clock") {
                    onChooseDate(true)
                }
                .accessibilityIdentifier("quickcapture.remind.choose")
                Divider()
                Button("Due Date Only…", systemImage: "calendar") {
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
