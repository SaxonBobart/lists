import AppIntents
import Foundation

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Create a task in Lists. Set an optional due date without turning on an alert.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Task", requestValueDialog: "What do you need to do?") var task: String
    @Parameter(title: "List") var list: DestinationList?
    @Parameter(title: "Due") var due: Date?
    @Parameter(title: "Notes") var notes: String?
    @Dependency private var library: ShortcutLibrary

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$task) to \(\.$list)") {
            \.$due
            \.$notes
        }
    }

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<URL> & ProvidesDialog {
        let result = try await library.save(.init(kind: .task(due: due), title: task, body: notes ?? "", listID: list?.id))
        return .result(value: result.link, dialog: "Added the task to \(result.destination).")
    }
}

struct AddReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Reminder"
    static let description = IntentDescription("Create a task and ask Lists to notify you at a specific time.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Reminder", requestValueDialog: "What should I remind you about?") var reminder: String
    @Parameter(title: "Time", requestValueDialog: "When should I remind you?") var time: Date
    @Parameter(title: "List") var list: DestinationList?
    @Parameter(title: "Notes") var notes: String?
    @Dependency private var library: ShortcutLibrary

    static var parameterSummary: some ParameterSummary {
        Summary("Remind me about \(\.$reminder) at \(\.$time)") {
            \.$list
            \.$notes
        }
    }

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<URL> & ProvidesDialog {
        let result = try await library.save(.init(kind: .reminder(at: time), title: reminder, body: notes ?? "", listID: list?.id))
        let dialog: IntentDialog
        switch result.delivery {
        case .scheduled:
            dialog = "Added a reminder for \(time.formatted(date: .abbreviated, time: .shortened)) to \(result.destination)."
        case .quiet:
            dialog = "Added a reminder to \(result.destination). Your notifications are set to arrive quietly."
        case .summarized:
            dialog = "Added a reminder to \(result.destination). Your notification summary may delay it."
        case .unconfirmed, .none:
            dialog = "Saved the task in \(result.destination). Lists couldn’t confirm the alert. Check the reminder in Lists."
        }
        return .result(value: result.link, dialog: dialog)
    }
}

struct SaveNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Note"
    static let description = IntentDescription("Save text or Markdown as a note in Lists. The first line supplies the title if you leave it blank.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Text", requestValueDialog: "What would you like to write?") var text: String
    @Parameter(title: "Title") var name: String?
    @Parameter(title: "List") var list: DestinationList?
    @Dependency private var library: ShortcutLibrary

    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$text) as a note in \(\.$list)") { \.$name }
    }

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<URL> & ProvidesDialog {
        let result = try await library.save(.init(kind: .note, title: name ?? "", body: text, listID: list?.id))
        return .result(value: result.link, dialog: "Saved the note in \(result.destination).")
    }
}

struct AddEventIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Event"
    static let description = IntentDescription("Add an event to Lists. Timed events default to one hour. An all-day event includes the last day you choose.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Event", requestValueDialog: "What’s the event?") var event: String
    @Parameter(title: "Start", requestValueDialog: "When does it start?") var start: Date
    @Parameter(title: "End") var end: Date?
    @Parameter(title: "All Day", default: false) var allDay: Bool
    @Parameter(title: "List") var list: DestinationList?
    @Parameter(title: "Notes") var notes: String?
    @Dependency private var library: ShortcutLibrary

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$event) starting \(\.$start)") {
            \.$end
            \.$allDay
            \.$list
            \.$notes
        }
    }

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<URL> & ProvidesDialog {
        let result = try await library.save(.init(kind: .event(start: start, end: end, allDay: allDay), title: event, body: notes ?? "", listID: list?.id))
        return .result(value: result.link, dialog: "Added the event to \(result.destination).")
    }
}

#if !targetEnvironment(macCatalyst)
struct ListsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddReminderIntent(), phrases: [
            "Add a reminder in \(.applicationName)",
            "Remind me in \(.applicationName)"
        ], shortTitle: "Add Reminder", systemImageName: "bell")
        AppShortcut(intent: AddTaskIntent(), phrases: [
            "Add a task in \(.applicationName)",
            "Add a task to \(.applicationName)"
        ], shortTitle: "Add Task", systemImageName: "checkmark.circle")
        AppShortcut(intent: SaveNoteIntent(), phrases: [
            "Take a note in \(.applicationName)",
            "Save a note to \(.applicationName)"
        ], shortTitle: "Save Note", systemImageName: "square.and.pencil")
        AppShortcut(intent: AddEventIntent(), phrases: [
            "Add an event in \(.applicationName)",
            "Schedule an event in \(.applicationName)"
        ], shortTitle: "Add Event", systemImageName: "calendar.badge.plus")
        AppShortcut(intent: ReadTodayIntent(), phrases: [
            "Read my day in \(.applicationName)",
            "What’s left today in \(.applicationName)"
        ], shortTitle: "Read Today", systemImageName: "speaker.wave.2")
        AppShortcut(intent: CompleteTaskIntent(), phrases: [
            "Complete a task in \(.applicationName)",
            "Mark a task complete in \(.applicationName)"
        ], shortTitle: "Complete Task", systemImageName: "checkmark.circle.fill")
        AppShortcut(intent: ShowTodayIntent(), phrases: [
            "Show today in \(.applicationName)",
            "Open today in \(.applicationName)"
        ], shortTitle: "Today", systemImageName: "calendar.day.timeline.left")
        AppShortcut(intent: ShowCalendarIntent(), phrases: [
            "Show my calendar in \(.applicationName)",
            "Open the calendar in \(.applicationName)"
        ], shortTitle: "Calendar", systemImageName: "calendar")
    }
}
#endif
