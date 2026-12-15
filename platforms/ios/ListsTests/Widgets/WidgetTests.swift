import Foundation
import Testing
@testable import Lists

struct WidgetTests {
    private var local: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        calendar.locale = Locale(identifier: "en_AU")
        calendar.firstWeekday = 2
        return calendar
    }

    @Test func monthAndWeekdayOrderFollowDeviceCalendar() throws {
        var calendar = local
        let leapDay = try #require(calendar.date(from: DateComponents(year: 2028, month: 2, day: 29)))
        let leap = CalendarWidgetDates(date: leapDay, calendar: calendar)
        #expect(leap.weeks.count == 5)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        #expect(leap.weekdays == Array(symbols.dropFirst()) + [symbols[0]])
        #expect(leap.weeks.last?[1]?.number == 29)
        #expect(leap.weeks.last?[1]?.isToday == true)
        #expect(leap.weeks.first?[0] == nil)
        #expect(leap.weeks.first?[5]?.isWeekend == true)
        calendar.firstWeekday = 1
        let six = try #require(calendar.date(from: DateComponents(year: 2026, month: 8, day: 1)))
        let august = CalendarWidgetDates(date: six, calendar: calendar)
        #expect(august.weeks.count == 6)
        #expect(august.weekdays == symbols)
        #expect(august.weeks.first?[6]?.isToday == true)
        #expect(august.weeks.last?[1]?.number == 31)
        #expect(august.weeks.flatMap { $0 }.compactMap { $0 }.filter(\.isToday).count == 1)
    }

    @Test func midnightUpdatesAreCivilDaysEvenAcrossDaylightSaving() throws {
        let calendar = local
        for (month, length) in [(4, 25), (10, 23)] {
            let start = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: 2, hour: 17)))
            let times = CalendarWidgetDates.timeline(from: start, calendar: calendar)
            #expect(times.count == 8 && times.first == start)
            #expect(times.dropFirst().allSatisfy { calendar.startOfDay(for: $0) == $0 })
            let intervals = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
            #expect(intervals.contains(Double(length * 3_600)))
            #expect(intervals.allSatisfy { $0 > 0 })
        }
        let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
        let first = CalendarWidgetDates.timeline(from: end, calendar: calendar)[1]
        let next = CalendarWidgetDates(date: first, calendar: calendar)
        #expect(next.year == "2027" && next.day == 1)
    }

    @Test @MainActor func authenticatedControlsOnlyOpenTheRequestedPageOrBlankDraft() async throws {
        let requests = LibraryOpenings()
        let handler = ListsRouteHandler { requests.open($0.url) }
        for (route, kind) in [(ListsRoute.newTask, Item.ItemType.task), (.newNote, .note), (.newEvent, .event)] {
            _ = try await OpenListsIntent(target: route, handler: handler).perform()
            let request = try #require(requests.pending)
            #expect(requests.take(request.id) == .capture(kind))
        }
        _ = try await OpenListsIntent(target: .calendar, handler: handler).perform()
        #expect(requests.pending?.destination == .page(.calendar))
        _ = try await OpenListsIntent(target: .today, handler: handler).perform()
        #expect(requests.pending?.destination == .page(.today))
    }
}
