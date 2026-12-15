import AppIntents
import Foundation

extension ListsRoute: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lists Destination"
    static let caseDisplayRepresentations: [ListsRoute: DisplayRepresentation] = [
        .today: "Today", .calendar: "Calendar", .newTask: "New Task",
        .newNote: "New Note", .newEvent: "New Event"
    ]
}

/// Resolved in the foreground app. The widget extension needs no file access,
/// group container, or second writer to present a new draft.
@MainActor final class ListsRouteHandler {
    let open: (ListsRoute) -> Void
    init(open: @escaping (ListsRoute) -> Void) { self.open = open }
}

struct OpenListsIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Lists"
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Destination") var target: ListsRoute
    @Dependency private var handler: ListsRouteHandler

    init() {}
    init(target: ListsRoute) { self.target = target }
    init(target: ListsRoute, handler: ListsRouteHandler) {
        self.target = target
        self.handler = handler
    }

    @MainActor func perform() async throws -> some IntentResult {
        handler.open(target)
        return .result()
    }
}
