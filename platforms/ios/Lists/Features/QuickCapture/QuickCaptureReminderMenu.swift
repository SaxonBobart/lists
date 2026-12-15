import SwiftUI

struct QuickCaptureReminderMenu: View {
    var summary: ScheduleSummary? = nil
    let onRemind: (Date) -> Void
    let onChooseDate: (Bool) -> Void

    var body: some View {
        if let summary {
            Menu { choices } label: { scheduleLabel(summary) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("quickcapture.remind")
        } else {
            Menu { choices } label: {
                DetailFormPickerRowLabel(title: "Remind Me", value: "", systemImage: "bell")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("quickcapture.remind")
        }
    }

    private var choices: some View {
        ReminderMenuChoices(idPrefix: "quickcapture", onRemind: onRemind, onChooseDate: onChooseDate)
    }

    private func scheduleLabel(_ summary: ScheduleSummary) -> some View {
        let title = summary.isAlarm ? "Alarm" : summary.reminder == nil ? "Due" : "Remind Me"
        return HStack(spacing: 12) {
            Image(systemName: summary.symbol)
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).fixedSize()
                    Spacer()
                    Text(summary.date).foregroundStyle(.secondary).fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(summary.date).font(.subheadline).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }
}

struct ReminderMenuChoices: View {
    let idPrefix: String
    let onRemind: (Date) -> Void
    let onChooseDate: (Bool) -> Void

    var body: some View {
        Button("In 15 Minutes", systemImage: "clock") {
            onRemind(Date.now.addingTimeInterval(15 * 60))
        }
        .accessibilityIdentifier("\(idPrefix).remind.quarter")
        Button("In an Hour", systemImage: "clock") {
            onRemind(Date.now.addingTimeInterval(60 * 60))
        }
        .accessibilityIdentifier("\(idPrefix).remind.hour")
        Button("Tomorrow, \(ScheduleFormatting.timeSubtitle(for: ReminderPreferences.defaultTime()))",
               systemImage: "sunrise") {
            if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now) {
                onRemind(ReminderPreferences.defaultTime(on: tomorrow))
            }
        }
        .accessibilityIdentifier("\(idPrefix).remind.tomorrow")
        Button("Pick a Date & Time…", systemImage: "calendar.badge.clock") {
            onChooseDate(true)
        }
        .accessibilityIdentifier("\(idPrefix).remind.choose")
        Divider()
        Button("Due Date Only…", systemImage: "calendar") {
            onChooseDate(false)
        }
        .accessibilityIdentifier("\(idPrefix).date.only")
    }
}
