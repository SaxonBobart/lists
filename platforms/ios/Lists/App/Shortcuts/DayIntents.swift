import AppIntents
import Foundation

struct ReadTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Read Today"
    static let description = IntentDescription("Hear up to three tasks or events left today and the number of overdue items.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .background }
    @Dependency private var library: ShortcutLibrary

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let day = try await library.readToday()
        return .result(value: day, dialog: "\(day)")
    }
}

struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let description = IntentDescription("Check off an open task by its full name. Lists asks you to confirm the task and date.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Task", requestValueDialog: "Which task did you finish?") var task: String
    @Parameter(title: "List") var list: DestinationList?
    @Dependency private var library: ShortcutLibrary

    static var parameterSummary: some ParameterSummary {
        Summary("Complete \(\.$task)") { \.$list }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let selection = try await TaskConfirmation.complete(named: task, listID: list?.id, in: library) { matches in
            let options = matches.map { IntentChoiceOption(title: "\($0.context)") }
            let selected = try await requestChoice(between: options, dialog: "Which task?")
            return options.firstIndex(of: selected)
        } confirm: { match in
            try await requestConfirmation(
                actionName: .custom(acceptLabel: "Complete", acceptAlternatives: ["Mark Complete"],
                                    denyLabel: "Cancel", denyAlternatives: ["No"]),
                dialog: "Mark “\(match.title)” complete? \(match.context)"
            )
        }
        if selection.repeats {
            return .result(dialog: "Completed one occurrence of “\(selection.title)”.")
        }
        return .result(dialog: "Completed “\(selection.title)”.")
    }
}

/// Keep the proposed revision across both interactive steps. Title matching
/// cannot silently switch to another document or occurrence during a prompt.
enum TaskConfirmation {
    static func complete(
        named name: String, listID: String?, in library: ShortcutLibrary,
        isolation: isolated (any Actor)? = #isolation,
        choose: ([ShortcutLibrary.TaskChoice]) async throws -> Int?,
        confirm: (ShortcutLibrary.TaskChoice) async throws -> Void
    ) async throws -> ShortcutLibrary.TaskChoice {
        let matches = try await library.findTasks(named: name, listID: listID)
        let chosen: ShortcutLibrary.TaskChoice
        if let only = matches.first, matches.count == 1 {
            chosen = only
        } else {
            guard let index = try await choose(matches), matches.indices.contains(index) else { throw CancellationError() }
            chosen = matches[index]
        }
        try Task.checkCancellation()
        try await confirm(chosen)
        try Task.checkCancellation()
        try await library.complete(chosen)
        return chosen
    }
}
