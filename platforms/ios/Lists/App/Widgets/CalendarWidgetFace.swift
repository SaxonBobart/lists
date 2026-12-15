import SwiftUI
import WidgetKit

/// Reused by the extension and the Settings preview. A widget which loses its
/// container background, or has less room for text, emphasizes the date.
struct CalendarWidgetFace: View {
    enum Layout {
        case month, date, shortcuts, rectangular, circular
    }
    let dates: CalendarWidgetDates
    let layout: Layout
    var fullColor = true

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch layout {
        case .month: page
        case .date: largeDate
        case .shortcuts:
            HStack(spacing: 12) {
                Link(destination: ListsRoute.calendar.url) { page }
                    .accessibilityLabel("Calendar, \(dates.dateLabel)")
                    .accessibilityIdentifier("widget.calendar")
                Divider()
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        shortcut("Today", symbol: "sun.max.fill", color: .orange, route: .today)
                        shortcut("Task", symbol: "checkmark.circle", color: .blue, route: .newTask)
                    }
                    HStack(spacing: 4) {
                        shortcut("Note", symbol: "square.and.pencil", color: .orange, route: .newNote)
                        shortcut("Event", symbol: "calendar.badge.plus", color: .red, route: .newEvent)
                    }
                }
            }
            .buttonStyle(.plain)
        case .rectangular:
            HStack(spacing: 9) {
                Text(dates.day, format: .number).font(.system(size: 36, weight: .medium))
                    .widgetAccentable()
                VStack(alignment: .leading) {
                    Text(dates.weekday).font(.headline)
                    Text(dates.month).font(.subheadline)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Today, \(dates.dateLabel)")
        case .circular:
            Text(dates.day, format: .number)
                .font(.system(size: 29, weight: .medium))
                .minimumScaleFactor(0.7)
                .widgetAccentable()
                .accessibilityLabel("Today, \(dates.dateLabel)")
        }
    }

    @ViewBuilder private var page: some View {
        if textSize.isAccessibilitySize || dates.weeks.isEmpty {
            largeDate
        } else {
            month
        }
    }

    private var month: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(dates.month)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(fullColor ? calendarInk : Color.primary)
                    .widgetAccentable()
                Spacer(minLength: 0)
                Text(dates.year)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 3)
            HStack(spacing: 0) {
                ForEach(dates.weekdays.indices, id: \.self) { index in
                    Text(dates.weekdays[index])
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 0) {
                ForEach(dates.weeks.indices, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(dates.weeks[row].indices, id: \.self) { column in
                            day(dates.weeks[row][column])
                        }
                    }
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calendar, \(dates.dateLabel)")
    }

    private func day(_ day: CalendarWidgetDates.Day?) -> some View {
        let selected = day?.isToday == true
        let ordinary: Color = day?.isWeekend == true ? .secondary : .primary
        return ZStack {
            if selected {
                if fullColor { Circle().fill(calendarInk).padding(-0.6) }
                else { Circle().stroke(lineWidth: 1.15).padding(-0.6) }
            }
            if let day {
                Text(day.number, format: .number)
                    .font(.system(size: selected ? 10.5 : 11, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? (fullColor ? Color.white : Color.primary) : ordinary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var calendarInk: Color {
        scheme == .dark ? .red : Color(red: 0.83, green: 0.09, blue: 0.16)
    }

    private var largeDate: some View {
        VStack(spacing: 0) {
            Text(dates.weekday).font(.system(size: 21, weight: .semibold))
                .foregroundStyle(fullColor ? calendarInk : Color.primary)
                .widgetAccentable()
            Text(dates.day, format: .number)
                .font(.system(size: 62, weight: .medium))
                .frame(maxHeight: .infinity)
            Text(dates.month).font(.system(size: 18, weight: .medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calendar, \(dates.dateLabel)")
    }

    private func shortcut(_ title: LocalizedStringKey, symbol: String, color: Color, route: ListsRoute) -> some View {
        Link(destination: route.url) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(fullColor ? color : Color.primary)
                    .widgetAccentable()
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(route.widgetLabel))
        .accessibilityIdentifier("widget.open.\(route.rawValue.replacingOccurrences(of: "/", with: "."))")
    }
}

extension ListsRoute {
    var widgetLabel: LocalizedStringKey {
        switch self {
        case .today: "Today"
        case .calendar: "Calendar"
        case .newTask: "New Task"
        case .newNote: "New Note"
        case .newEvent: "New Event"
        }
    }
}
