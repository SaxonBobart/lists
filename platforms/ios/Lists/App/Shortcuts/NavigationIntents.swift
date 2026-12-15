import AppIntents

struct ShowTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Today"
    static let description = IntentDescription("Open Today in Lists.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .foreground(.immediate) }
    @Dependency private var library: ShortcutLibrary

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult {
        try await library.show(.today)
        return .result()
    }
}

struct ShowCalendarIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Calendar"
    static let description = IntentDescription("See your scheduled items in the Lists calendar.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var supportedModes: IntentModes { .foreground(.immediate) }
    @Dependency private var library: ShortcutLibrary

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    @MainActor func perform() async throws -> some IntentResult {
        try await library.show(.calendar)
        return .result()
    }
}
