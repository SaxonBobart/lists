import AppIntents
import SwiftUI
import WidgetKit

@main
struct ListsWidgets: WidgetBundle {
    var body: some Widget {
        ListsCalendarWidget()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        NewTaskControl()
        NewNoteControl()
        NewEventControl()
        #endif
    }
}

private struct CalendarEntry: TimelineEntry {
    let date: Date
}

private struct CalendarProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalendarEntry { CalendarEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (CalendarEntry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalendarEntry>) -> Void) {
        let dates = CalendarWidgetDates.timeline(from: .now)
        let entries = dates.map(CalendarEntry.init(date:))
        let policy: TimelineReloadPolicy = dates.count > 1 ? .after(dates[1]) : .atEnd
        completion(Timeline(entries: entries, policy: policy))
    }
}

private struct ListsCalendarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Lists.Calendar", provider: CalendarProvider()) { entry in
            WidgetPage(date: entry.date)
        }
        .configurationDisplayName("Calendar")
        .description("See the date and open your calendar. The wider widget also opens Today and creates blank drafts.")
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
        .disfavoredLocations([.carPlay], for: [.systemSmall])
        #else
        .supportedFamilies([.systemSmall, .systemMedium])
        #endif
    }
}

private struct WidgetPage: View {
    let date: Date

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.showsWidgetContainerBackground) private var backgroundVisible

    #if os(visionOS)
    @Environment(\.levelOfDetail) private var detail
    #endif

    private var layout: CalendarWidgetFace.Layout {
        #if os(visionOS)
        if detail == .simplified { return .date }
        return family == .systemMedium ? .shortcuts : .month
        #else
        switch family {
        case .accessoryRectangular: .rectangular
        case .accessoryCircular: .circular
        case .systemMedium: .shortcuts
        default: backgroundVisible ? .month : .date
        }
        #endif
    }

    private var route: ListsRoute {
        #if os(visionOS)
        .calendar
        #else
        switch family {
        case .accessoryRectangular, .accessoryCircular: .today
        default: .calendar
        }
        #endif
    }

    var body: some View {
        CalendarWidgetFace(dates: CalendarWidgetDates(date: date), layout: layout, fullColor: rendering == .fullColor)
            .containerBackground(for: .widget) { Color(.systemBackground) }
            .widgetURL(route.url)
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
private struct NewTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        draftControl(kind: "Lists.NewTask", route: .newTask, name: "New Task", image: "checkmark.circle")
    }
}

private struct NewNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        draftControl(kind: "Lists.NewNote", route: .newNote, name: "New Note", image: "square.and.pencil")
    }
}

private struct NewEventControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        draftControl(kind: "Lists.NewEvent", route: .newEvent, name: "New Event", image: "calendar.badge.plus")
    }
}

@MainActor private func draftControl(kind: String, route: ListsRoute, name: LocalizedStringResource,
                                     image: String) -> some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: kind) {
        ControlWidgetButton(action: OpenListsIntent(target: route)) {
            Label(name, systemImage: image)
                .accessibilityIdentifier("control." + route.rawValue.replacingOccurrences(of: "/", with: "."))
        }
    }
    .displayName(name)
    .description("Open a blank draft in your default list.")
}
#endif
