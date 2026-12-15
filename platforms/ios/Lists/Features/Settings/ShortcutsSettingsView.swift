import AppIntents
import SwiftUI

struct ShortcutsSettingsView: View {
    var body: some View {
        Form {
            Section {
                #if !targetEnvironment(macCatalyst)
                SiriTipView(intent: AddReminderIntent())
                    .accessibilityIdentifier("settings.shortcuts.reminder")
                #endif
                ShortcutsLink()
                    .accessibilityIdentifier("settings.shortcuts.open")
            } header: {
                Text("Siri & Shortcuts")
            } footer: {
                Text("Choose a list in Shortcuts or use your default. Add Reminder needs notification access. Add Task sets a due date without an alert.")
            }
            Section {
                CalendarWidgetFace(dates: CalendarWidgetDates(date: .now), layout: .month)
                    .frame(width: 140, height: 140)
                    .padding(14)
                    .background { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color(.secondarySystemGroupedBackground)) }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            } header: {
                Text("Calendar Widget")
            } footer: {
                Text("Choose Lists in the widget gallery. The wider widget also opens Today and new drafts. Your item titles and notes stay private, even on a shared display.")
            }
            #if targetEnvironment(macCatalyst)
            Section("Keyboard Shortcuts") {
                LabeledContent("New Task", value: "⌘N")
                LabeledContent("New Note", value: "⇧⌘N")
                LabeledContent("New Event", value: "⌥⌘N")
                LabeledContent("Today", value: "⌘1")
                LabeledContent("Calendar", value: "⌘2")
                LabeledContent("Notes", value: "⌘3")
                LabeledContent("Reminders", value: "⌘4")
                LabeledContent("Find", value: "⌘F")
                LabeledContent("Add", value: "⌘↩")
                LabeledContent("Add and Open", value: "⇧⌘↩")
            }
            #elseif os(iOS)
            Section {
                Label("New Task", systemImage: "checkmark.circle")
                Label("New Note", systemImage: "square.and.pencil")
                Label("New Event", systemImage: "calendar.badge.plus")
            } header: {
                Text("Control Center")
            } footer: {
                Text("In Control Center, choose Add a Control and search for Lists. Each control opens a draft for you to review.")
            }
            #endif
        }
        .navigationTitle("Siri & Widgets")
        .navigationBarTitleDisplayMode(.inline)
    }
}
