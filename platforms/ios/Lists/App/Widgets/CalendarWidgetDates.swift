import Foundation

/// A public calendar page. No list names, counts or private text are part
/// of a timeline entry, including on shared displays.
struct CalendarWidgetDates: Equatable, Sendable {
    struct Day: Equatable, Sendable {
        let number: Int
        let isToday: Bool
        let isWeekend: Bool
    }

    let date: Date
    let month: String
    let year: String
    let weekday: String
    let dateLabel: String
    let day: Int
    let weekdays: [String]
    let weeks: [[Day?]]

    init(date: Date, calendar: Calendar = .autoupdatingCurrent) {
        self.date = date
        let format = Date.FormatStyle(locale: calendar.locale ?? .autoupdatingCurrent,
                                      calendar: calendar, timeZone: calendar.timeZone)
        month = date.formatted(format.month(.wide))
        year = date.formatted(format.year())
        weekday = date.formatted(format.weekday(.wide))
        dateLabel = date.formatted(format.weekday(.wide).day().month(.wide).year())
        day = calendar.component(.day, from: date)

        let names = calendar.veryShortStandaloneWeekdaySymbols
        weekdays = names.indices.map { names[($0 + calendar.firstWeekday - 1) % names.count] }
        guard let start = calendar.dateInterval(of: .month, for: date)?.start,
              let range = calendar.range(of: .day, in: .month, for: date) else {
            weeks = []
            return
        }
        let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let count = (offset + range.count + 6) / 7
        var grid = Array(repeating: Array<Day?>(repeating: nil, count: 7), count: count)
        for index in 0..<range.count {
            guard let current = calendar.date(byAdding: .day, value: index, to: start),
                  calendar.isDate(current, equalTo: date, toGranularity: .month) else { continue }
            let position = offset + index
            grid[position / 7][position % 7] = Day(
                number: calendar.component(.day, from: current),
                isToday: calendar.isDate(date, inSameDayAs: current),
                isWeekend: calendar.isDateInWeekend(current))
        }
        weeks = grid
    }

    /// An entry now and a week of civil midnights keep the highlight moving
    /// across changes in month, year and daylight saving even if a reload slips.
    static func timeline(from now: Date, calendar: Calendar = .autoupdatingCurrent) -> [Date] {
        var dates = [now]
        for _ in 0..<7 {
            guard let previous = dates.last, let next = calendar.dateInterval(of: .day, for: previous)?.end,
                  next > previous else { break }
            dates.append(next)
        }
        return dates
    }
}
