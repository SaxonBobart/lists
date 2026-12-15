import SwiftUI

struct ListsCommands: Commands {
    let openings: LibraryOpenings

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Task", systemImage: "checkmark.circle") { openings.request(.capture(.task)) }
                .keyboardShortcut("n")
                .accessibilityIdentifier("command.new.task")
            Button("New Note", systemImage: "square.and.pencil") { openings.request(.capture(.note)) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .accessibilityIdentifier("command.new.note")
            Button("New Event", systemImage: "calendar.badge.plus") { openings.request(.capture(.event)) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .accessibilityIdentifier("command.new.event")
        }
        CommandMenu("Go") {
            Button("Today", systemImage: "calendar.day.timeline.left") { openings.request(.page(.today)) }
                .keyboardShortcut("1")
                .accessibilityIdentifier("command.today")
            Button("Calendar", systemImage: "calendar") { openings.request(.page(.calendar)) }
                .keyboardShortcut("2")
                .accessibilityIdentifier("command.calendar")
        }
    }
}
