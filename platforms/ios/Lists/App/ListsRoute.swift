import Foundation

/// Launch destinations shared by the app and system surfaces. Only these
/// fixed URLs can start a blank draft. No user content or action is encoded.
enum ListsRoute: String, CaseIterable, Sendable {
    case today
    case calendar
    case newTask = "new/task"
    case newNote = "new/note"
    case newEvent = "new/event"

    var url: URL { URL(string: "lists://" + rawValue)! }

    init?(url: URL) {
        guard let route = Self.allCases.first(where: { $0.url.absoluteString == url.absoluteString }) else { return nil }
        self = route
    }
}
