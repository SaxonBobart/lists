import SwiftUI

/// Reserve the bottom controls when possible. In a short window or at
/// large Dynamic Type sizes keep the text readable and let the year scroll.
struct CalendarYearLayout {
    let sideMargin: CGFloat
    let columnGap: CGFloat
    let rowGap: CGFloat
    let headingGap: CGFloat
    let monthGap: CGFloat
    let weekPitch: CGFloat
    let daySize: CGFloat
    let weekNumberWidth: CGFloat
    let monthLine: CGFloat
    let yearLine: CGFloat
    let columns: Int
    let rows: Int

    static let controlsClearance: CGFloat = ListsDensity.usesCalendarHeader ? 24 : 88

    init(size: CGSize, monthLine: CGFloat, yearLine: CGFloat, weekNumbers: Bool,
         largeText: Bool = false, showWeekends: Bool = true) {
        self.monthLine = monthLine
        self.yearLine = yearLine
        let narrow = size.width < 375
        let spacious = size.width >= 600 && size.height >= 780
        if ListsDensity.usesCalendarHeader && size.width >= 680 && !largeText {
            columns = 4
        } else {
            columns = largeText && size.width < 600 ? 2 : 3
        }
        rows = 12 / columns
        sideMargin = narrow ? 8 : 20
        columnGap = narrow ? 8 : spacious ? 26 : 18
        rowGap = spacious ? 20 : size.height > 680 ? 14 : 10
        headingGap = spacious ? 20 : 12
        monthGap = spacious ? 8 : 4
        let rowCount = CGFloat(rows)
        let reserved = yearLine + headingGap + rowGap * (rowCount - 1) + (monthLine + monthGap) * rowCount
        let free = size.height - reserved - Self.controlsClearance
        let minimumPitch: CGFloat = largeText ? 21 : 14
        weekPitch = max(minimumPitch, min(26, floor(free * 2 / (6 * rowCount)) / 2))
        weekNumberWidth = weekNumbers ? (spacious || largeText ? 22 : narrow ? 12 : 14) : 0
        let monthWidth = (size.width - 2 * sideMargin - columnGap * CGFloat(columns - 1)) / CGFloat(columns)
        let cellWidth = (monthWidth - weekNumberWidth) / (showWeekends ? 7 : 5)
        // Leave enough space to distinguish adjacent double-digit dates.
        daySize = min(largeText ? 18 : 15, max(8, floor(min(weekPitch * 0.70, cellWidth * 0.65) * 2) / 2))
    }

    var monthHeight: CGFloat { monthLine + monthGap + 6 * weekPitch }
    var yearHeight: CGFloat { yearLine + headingGap + monthHeight * CGFloat(rows) + rowGap * CGFloat(rows - 1) }
}

extension View {
    @ViewBuilder
    func calendarMonthTransition(_ month: Date, in space: Namespace.ID?) -> some View {
        if let space {
            // Match the centre and let the transition scale the whole
            // month. Interpolating the grid's layout width causes the
            // weekday labels and dates to squeeze together mid-flight.
            geometryGroup().matchedGeometryEffect(id: month, in: space, properties: .position)
        } else {
            self
        }
    }
}

struct CalendarYearView: View {
    private struct Week: Identifiable {
        let id: Date
        let days: [Date]
    }

    let anchor: Date
    let calendar: Calendar
    let showWeekends: Bool
    let showWeekNumbers: Bool
    let tint: Color
    let onSelectMonth: (Date) -> Void
    let transitionSpace: Namespace.ID?

    @ScaledMetric(relativeTo: .headline) private var monthLine: CGFloat = 22
    @ScaledMetric(relativeTo: .largeTitle) private var yearLine: CGFloat = 42

    @State private var years: [Date] = []
    @State private var scrolledYear: Date?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(anchor: Date, calendar: Calendar,
         showWeekends: Bool, showWeekNumbers: Bool, tint: Color,
         transitionSpace: Namespace.ID? = nil, onSelectMonth: @escaping (Date) -> Void) {
        self.anchor = anchor
        self.calendar = calendar
        self.showWeekends = showWeekends
        self.showWeekNumbers = showWeekNumbers
        self.tint = tint
        self.onSelectMonth = onSelectMonth
        self.transitionSpace = transitionSpace
        let year = CalendarDateMath.yearInterval(containing: anchor, calendar: calendar).start
        self.years = (-1...1).compactMap { calendar.date(byAdding: .year, value: $0, to: year) }
        self.scrolledYear = year
    }

    var body: some View {
        GeometryReader { size in
            let layout = CalendarYearLayout(size: size.size, monthLine: monthLine,
                                            yearLine: yearLine, weekNumbers: showWeekNumbers,
                                            largeText: typeSize.isAccessibilitySize, showWeekends: showWeekends)
            let gap = max(CalendarYearLayout.controlsClearance, size.size.height - layout.yearHeight) + size.safeAreaInsets.bottom + 8
            ScrollView {
                LazyVStack(spacing: gap) {
                    ForEach(years, id: \.self) { year in
                        yearGrid(year, layout: layout).id(year)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, layout.sideMargin)
                .padding(.top, 16)
                .padding(.bottom, ListsDensity.usesCalendarHeader ? 24 : 100)
            }
            .scrollPosition(id: $scrolledYear, anchor: .top)
            .accessibilityIdentifier("calendar.year.scroll")
        }
        .onAppear { reveal(anchor) }
        .onChange(of: anchor) { _, date in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) { reveal(date) }
        }
        .onChange(of: scrolledYear) { _, year in
            if let year { extend(around: year) }
        }
    }

    private func yearGrid(_ year: Date, layout: CalendarYearLayout) -> some View {
        VStack(spacing: layout.headingGap) {
            Text(year, format: .dateTime.year())
                .font(.largeTitle.bold())
                .foregroundStyle(calendar.isDate(year, equalTo: .now, toGranularity: .year) ? tint : .primary)
                .frame(maxWidth: .infinity)
                .frame(height: layout.yearLine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("calendar.year.heading.\(calendar.component(.year, from: year))")
            let yearMonths = Self.months(in: year, calendar: calendar)
            VStack(spacing: layout.rowGap) {
                ForEach(Array(stride(from: 0, to: yearMonths.count, by: layout.columns)), id: \.self) { start in
                    HStack(alignment: .top, spacing: layout.columnGap) {
                        ForEach(0..<layout.columns, id: \.self) { column in
                            if start + column < yearMonths.count {
                                let month = yearMonths[start + column]
                                miniMonth(month, layout: layout)
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                                    .calendarMonthTransition(month, in: transitionSpace)
                            } else {
                                Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func reveal(_ date: Date) {
        let year = CalendarDateMath.yearInterval(containing: date, calendar: calendar).start
        extend(around: year)
        scrolledYear = year
    }

    private func extend(around year: Date) {
        let neighbors = (-1...1).compactMap { calendar.date(byAdding: .year, value: $0, to: year) }
        let expanded = Array(Set(years + neighbors)).sorted()
        if expanded != years { years = expanded }
    }

    private func miniMonth(_ month: Date, layout: CalendarYearLayout) -> some View {
        Button {
            onSelectMonth(month)
        } label: {
            VStack(alignment: .leading, spacing: layout.monthGap) {
                Text(month, format: .dateTime.month(.abbreviated))
                    .font(.headline)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(calendar.isDate(month, equalTo: .now, toGranularity: .month) ? tint : .primary)
                    .frame(height: layout.monthLine)
                    .accessibilityLabel(month.formatted(.dateTime.month(.wide).year()))
                VStack(spacing: 0) {
                    ForEach(gridDays(for: month)) { week in
                        HStack(spacing: 0) {
                            if showWeekNumbers {
                                Text("\(calendar.component(.weekOfYear, from: week.id))")
                                    .font(.system(size: max(7, layout.daySize - 2)))
                                    .foregroundStyle(.secondary)
                                    .frame(width: layout.weekNumberWidth, alignment: .leading)
                            }
                            ForEach(week.days, id: \.self) { day in
                                if showWeekends || !calendar.isDateInWeekend(day) {
                                    miniDay(day, month: month, layout: layout)
                                }
                            }
                        }
                        .frame(height: layout.weekPitch)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityHidden(true)
            }
            .frame(height: layout.monthHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(month.formatted(.dateTime.month(.wide).year()))
        .accessibilityHint("Show month")
        .accessibilityIdentifier(
            "calendar.year.month.\(calendar.component(.year, from: month)).\(calendar.component(.month, from: month))"
        )
    }

    private func miniDay(_ day: Date, month: Date, layout: CalendarYearLayout) -> some View {
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let today = inMonth && calendar.isDateInToday(day)
        return Text(day, format: .dateTime.day())
            .font(.system(size: layout.daySize, weight: today ? .semibold : .regular))
            .foregroundStyle(today ? Color.white : inMonth ? Color.primary : Color.clear)
            .frame(maxWidth: .infinity)
            .frame(height: layout.weekPitch - 1)
            .background {
                if today { Circle().fill(tint) }
            }
    }

    /// Returning to a month keeps its selected day. When arriving from
    /// elsewhere, show today for the current month and day one otherwise.
    nonisolated static func day(in month: Date, selected: Date, calendar: Calendar, now: Date = .now) -> Date {
        for candidate in [selected, now] where calendar.isDate(candidate, equalTo: month, toGranularity: .month) {
            return calendar.startOfDay(for: candidate)
        }
        return CalendarDateMath.monthInterval(containing: month, calendar: calendar).start
    }

    /// Some system calendars have a thirteenth month. Use real boundaries
    /// and never index into a fixed-size list of dates.
    nonisolated static func months(in date: Date, calendar: Calendar) -> [Date] {
        let year = CalendarDateMath.yearInterval(containing: date, calendar: calendar)
        var result: [Date] = []
        var month = year.start
        while month < year.end {
            result.append(month)
            guard let next = calendar.date(byAdding: .month, value: 1, to: month), next > month else { break }
            month = next
        }
        return result
    }

    private func gridDays(for month: Date) -> [Week] {
        let range = CalendarDateMath.monthGridInterval(containing: month, calendar: calendar)
        let dates = CalendarDateMath.days(in: range, calendar: calendar)
        return stride(from: 0, to: dates.count, by: 7).map { start in
            Week(id: dates[start], days: Array(dates[start..<min(start + 7, dates.count)]))
        }
    }
}
