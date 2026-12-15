import SwiftUI

/// Month List reserves space for the selected day, even when a six-week
/// grid meets a keyboard, a short window or a sideways phone.
struct CalendarMonthSpace: Equatable {
    let columnWidth: CGFloat?
    let weekHeight: CGFloat
    let scrollHeight: CGFloat?
    let bottomInset: CGFloat

    /// A stacked month gives each visible entry a distinct colour bar.
    /// A crowded day keeps the total reachable without shrinking the bars.
    static func barCount(entries: Int, rowHeight: CGFloat, caption: CGFloat) -> Int {
        let capacity = min(8, max(1, Int(floor((rowHeight - 40) / 8))))
        guard entries > capacity else { return entries }
        return min(capacity, max(1, Int(floor((rowHeight - 43 - caption) / 8))))
    }

    static func titleCount(entries: Int, available: CGFloat, caption: CGFloat) -> Int {
        let badge = caption + 4
        let extra = entries > 2 ? caption + 3 : 0
        if entries >= 2 && available >= 2 * (badge + 3) + extra { return 2 }
        return min(1, entries)
    }

    init(size: CGSize, weeks: Int, header: CGFloat, layout: CalendarNavigationState.MonthLayout,
         minimum: CGFloat, largeText: Bool, hasWindowBar: Bool, captionHeight: CGFloat, allowsSmallRows: Bool = false) {
        let width = max(0, size.width)
        let height = max(0, size.height)
        let visibleWeeks = CGFloat(max(1, weeks))
        let isList = layout == .list
        // Leave the floating controls in the trailing column. The leading
        // column must fit week numbers and all seven day targets.
        let calendarMinimum = max(352, 7 * minimum + 24)
        let agendaMinimum: CGFloat = largeText ? 382 : 320
        let split = isList && width >= calendarMinimum + agendaMinimum + 1
        let lead = min(max(calendarMinimum, floor(width * 0.57)), width - agendaMinimum - 1)
        columnWidth = split ? lead : nil

        let clearance: CGFloat = hasWindowBar ? 12 : 106
        let reserved: CGFloat = isList && !split ? min(height * 0.48, clearance + (largeText ? 174 : 116)) : 0
        let limit = max(0, height - reserved)
        bottomInset = isList ? 0 : clearance
        let available = max(0, limit - header - bottomInset)
        if split {
            // Keep the row pitch constant as four-, five- and six-week
            // pages slide past one another.
            let pitch = floor(available / 6)
            let small = allowsSmallRows && !largeText && pitch >= 37
            weekHeight = max(small ? 37 : minimum, min(pitch, floor(lead / 6), 108))
        } else if isList {
            weekHeight = minimum
        } else {
            let details = minimum + captionHeight * 2 + 11
            let base: CGFloat = switch layout {
            case .details: details
            case .stacked: max(minimum, 66 + captionHeight)
            default: minimum
            }
            weekHeight = max(base, available / visibleWeeks)
        }
        scrollHeight = height > 0 && header > 0 && weekHeight * visibleWeeks > available + 0.5 ? limit : nil
    }
}

struct CalendarMonthView: View {
    private struct Week: Identifiable {
        let id: Date
        let days: [Date]
    }

    /// Plain memoization avoids allocating three date grids on every drag frame.
    /// It is deliberately not observable: only changing view inputs redraws UI.
    @MainActor private final class MonthDateCache {
        var calendar: Calendar?
        var values: [Date: [Week]] = [:]
        func weeks(in month: Date, calendar: Calendar) -> [Week] {
            if self.calendar != calendar { values.removeAll(); self.calendar = calendar }
            let key = calendar.dateInterval(of: .month, for: month)?.start ?? month
            if let cached = values[key] { return cached }
            let dates = CalendarDateMath.days(in: CalendarDateMath.monthGridInterval(containing: month, calendar: calendar), calendar: calendar)
            let result = stride(from: 0, to: dates.count, by: 7).map { start in
                let days = Array(dates[start..<min(start + 7, dates.count)])
                return Week(id: days[0], days: days)
            }
            if values.count >= 9 { values.removeAll() }
            values[key] = result
            return result
        }
    }

    let anchor: Date
    @Binding var selectedDate: Date
    let density: CalendarMonthDensity
    let showWeekends: Bool
    let showWeekNumbers: Bool
    let calendar: Calendar
    let tint: Color
    let index: CalendarEntryIndex
    let colorForEntry: (CalendarEntry) -> Color
    let canToggle: (CalendarEntry) -> Bool
    let onToggle: (CalendarEntry) -> Void
    let onOpen: (CalendarEntry) -> Void
    var onDuplicate: (CalendarEntry) -> Void = { _ in }
    var actionsForEntry: ((CalendarEntry) -> ItemActions?)? = nil
    var onMoveToDay: (UUID, Date, Date) -> Bool = { _, _, _ in false }

    var layout: CalendarNavigationState.MonthLayout = .list
    var onOpenDay: (Date) -> Void = { _ in }
    var onPageMonth: (Int) -> Void = { _ in }
    var onDominantMonth: (Date) -> Void = { _ in }
    var navigationHeader: AnyView = AnyView(EmptyView())
    @State private var availableSize = CGSize.zero
    @State private var headerHeight: CGFloat = 0
    @State private var dragOffset: CGFloat = 0
    @State private var settling = false
    @State private var dominantPage = 0
    @State private var monthDateCache = MonthDateCache()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption2) private var captionHeight: CGFloat = 15

    private var space: CalendarMonthSpace {
        CalendarMonthSpace(size: availableSize, weeks: weeks.count, header: headerHeight, layout: layout,
                           minimum: ListsDensity.monthRowHeight, largeText: typeSize.isAccessibilitySize,
                           hasWindowBar: ListsDensity.usesCalendarHeader, captionHeight: captionHeight,
                           allowsSmallRows: ListsDensity.usesMacControls)
    }

    var body: some View {
        Group {
            if let width = space.columnWidth {
                HStack(spacing: 0) {
                    monthPane
                        .frame(width: width)
                        .frame(maxHeight: .infinity, alignment: .top)
                    Divider()
                    dayPane
                }
            } else if layout == .list {
                VStack(spacing: 0) {
                    monthPane
                    Divider()
                    dayPane
                }
            } else {
                monthPane
                    .accessibilityIdentifier("calendar.month.\(layout.rawValue)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(.systemBackground))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { availableSize = $0 }
        .onChange(of: space.scrollHeight != nil) {
            // Resizing a window can remove the pager in mid-drag.
            guard !settling, dragOffset != 0 else { return }
            dragOffset = 0
            dominantPage = 0
            onDominantMonth(anchor)
        }
        .onChange(of: selectedDate) { agendaScrolled = false }
    }

    @ViewBuilder private var dayPane: some View {
        if index.entries(on: selectedDate).isEmpty {
            VStack(spacing: 0) {
                if space.columnWidth != nil { agendaHeading }
                Text("No Items").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, ListsDensity.usesCalendarHeader ? 0 : 64)
                    .accessibilityIdentifier("calendar.month.empty")
            }
        } else {
            selectedDayAgenda
                .id(calendar.startOfDay(for: selectedDate))
        }
    }

    /// In short windows let every week scroll into reach. A vertical drag
    /// only has one job here. Provide month arrows on touch platforms while
    /// the Mac and spatial window bars already have previous/next controls.
    @ViewBuilder private var monthPane: some View {
        if let height = space.scrollHeight {
            VStack(spacing: 0) {
                monthHeader(arrows: !ListsDensity.usesCalendarHeader)
                ScrollViewReader { proxy in
                    ScrollView {
                        monthGrid(anchor)
                            .padding(.bottom, space.bottomInset)
                    }
                    .onChange(of: selectedWeekID, initial: true) { oldWeek, newWeek in
                        guard let newWeek else { return }
                        let paging = oldWeek == newWeek || !weeks.contains { $0.id == oldWeek }
                        proxy.scrollTo(newWeek, anchor: paging ? .center : nil)
                    }
                }
                .accessibilityIdentifier("calendar.month.scroll")
            }
            .frame(height: height, alignment: .top)
            .clipped()
            .accessibilityAction(named: "Next month") { onPageMonth(1) }
            .accessibilityAction(named: "Previous month") { onPageMonth(-1) }
            .accessibilityIdentifier("calendar.month.grid")
        } else {
            monthPager
        }
    }

    private var selectedWeekID: Date? {
        weeks.first { week in
            week.days.contains { calendar.isDate($0, inSameDayAs: selectedDate) }
        }?.id
    }

    private func monthHeader(arrows: Bool) -> some View {
        VStack(spacing: 0) {
            if arrows {
                HStack(spacing: 0) {
                    navigationHeader
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                    Button {
                        onPageMonth(-1)
                    } label: {
                        Image(systemName: "chevron.backward")
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Previous month")
                    .accessibilityIdentifier("calendar.month.previous")
                    Button {
                        onPageMonth(1)
                    } label: {
                        Image(systemName: "chevron.forward")
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Next month")
                    .accessibilityIdentifier("calendar.month.next")
                }
                .padding(.trailing, 8)
                .labelStyle(.iconOnly)
                .tint(tint)
            } else {
                navigationHeader
            }
            weekdayHeader
            Divider()
        }
        .background(Color(.systemBackground))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
    }

    private func overviewDay(_ day: Date, month: Date, rowHeight: CGFloat) -> some View {
        let entries = index.entries(on: day)
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        return Button {
            if inMonth && !settling && abs(dragOffset) < 3 { onOpenDay(day) }
        } label: {
        VStack(alignment: .leading, spacing: 3) {
            if inMonth {
                CalendarMonthDayLabel(day: day, entries: entries, density: density,
                    isToday: calendar.isDateInToday(day), isSelected: calendar.isDate(day, inSameDayAs: selectedDate),
                    isInMonth: inMonth, isWeekend: calendar.isDateInWeekend(day), tint: tint,
                    colorForEntry: colorForEntry, showsIndicator: layout != .stacked)
                    .frame(height: layout == .stacked ? 33 : ListsDensity.monthRowHeight - 2)
                if layout == .stacked {
                    let visible = CalendarMonthSpace.barCount(entries: entries.count,
                                                              rowHeight: rowHeight, caption: captionHeight)
                    VStack(spacing: 3) {
                        ForEach(Array(entries.prefix(visible))) { entry in
                            Capsule()
                                .fill(colorForEntry(entry))
                                .frame(height: 5)
                        }
                        if entries.count > visible {
                            Text("+\(entries.count - visible)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(height: captionHeight)
                        }
                    }
                    .padding(.horizontal, 3)
                    .accessibilityHidden(true)
                }
                if layout == .details {
                    let labelHeight = captionHeight + 4
                    let labelCount = CalendarMonthSpace.titleCount(entries: entries.count,
                        available: rowHeight - ListsDensity.monthRowHeight, caption: captionHeight)
                    ForEach(Array(entries.prefix(labelCount))) { entry in
                        Text(entry.title)
                            .font(.caption2)
                            .lineLimit(1)
                            .foregroundStyle(colorForEntry(entry))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 3)
                            .frame(height: labelHeight)
                            .background(colorForEntry(entry).opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                    }
                    if entries.count > labelCount {
                        let remaining = entries.count - labelCount
                        ViewThatFits(in: .horizontal) {
                            Text("+\(remaining) more").fixedSize()
                            Text("+\(remaining)").lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(height: captionHeight)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .top)
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHidden(!inMonth || !calendar.isDate(month, equalTo: anchor, toGranularity: .month))
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilityValue(for: entries.count))
        .accessibilityAddTraits(calendar.isDate(day, inSameDayAs: selectedDate) ? .isSelected : [])
        .dropDestination(for: String.self, isEnabled: inMonth) { payloads, _ in
            if let payload = payloads.first, let drag = Self.parseDragPayload(payload) {
                selectedDate = day
                _ = onMoveToDay(drag.itemId, drag.start, day)
            }
        }
        .accessibilityIdentifier("calendar.month.day.\(CalendarDateMath.dayIdentifier(day, calendar: calendar))")
    }

    private var weekdayHeader: some View {
        HStack(spacing: 4) {
            if showWeekNumbers {
                Text("#")
                    .frame(width: 24)
            }
            ForEach(weekdayDates, id: \.self) { date in
                Text(date.formatted(.dateTime.weekday(.narrow)))
                    .frame(maxWidth: .infinity)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 0)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }

    private var pageHeight: CGFloat { gridHeight(anchor) }
    private var previousHeight: CGFloat { gridHeight(CalendarDateMath.monthPage(anchor, offset: -1, calendar: calendar)) }
    private var viewportHeight: CGFloat {
        let direction = dragOffset < 0 ? 1 : -1
        let target = gridHeight(CalendarDateMath.monthPage(anchor, offset: direction, calendar: calendar))
        let distance = direction == 1 ? pageHeight : previousHeight
        return pageHeight + (target - pageHeight) * min(1, abs(dragOffset) / distance)
    }
    private func gridHeight(_ month: Date) -> CGFloat {
        CGFloat(weeks(in: month).count) * space.weekHeight
    }

    private var pageMonths: [Date] {
        (-1...1).compactMap {
            calendar.dateInterval(of: .month,
                for: CalendarDateMath.monthPage(anchor, offset: $0, calendar: calendar))?.start
        }
    }

    private var monthPages: some View {
        ZStack(alignment: .top) {
            ForEach(pageMonths, id: \.self) { month in
                let offset = month < (calendar.dateInterval(of: .month, for: anchor)?.start ?? anchor) ? -1
                    : (calendar.isDate(month, equalTo: anchor, toGranularity: .month) ? 0 : 1)
                // Hidden drop destinations can remain in the system's focus
                // order even when their parent is clipped. Neighbouring grids
                // exist only while the finger or settling animation needs them.
                if offset == 0 || dragOffset != 0 || settling {
                    monthGrid(month)
                        .frame(width: layout == .list ? nil : max(1, availableSize.width))
                        .offset(y: (offset == -1 ? -previousHeight : CGFloat(offset) * pageHeight) + dragOffset)
                        .allowsHitTesting(offset == 0 && !settling && abs(dragOffset) < 3)
                        .accessibilityElement(children: offset == 0 ? .contain : .ignore)
                        .accessibilityHidden(offset != 0)
                        .transition(.identity)
                }
            }
        }
    }

    private var monthPager: some View {
        monthPages
        // Clip adjacent pages before laying out the header. A spatial
        // window's background is transparent and can't mask the other month.
        .frame(height: viewportHeight, alignment: .top)
        .clipped()
        .padding(.top, headerHeight)
        .overlay(alignment: .top) {
            monthHeader(arrows: false)
        }
        .contentShape(.rect)
        .highPriorityGesture(DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !settling, abs(value.translation.height) > abs(value.translation.width) else { return }
                dragOffset = max(-pageHeight, min(previousHeight, value.translation.height))
                let distance = dragOffset < 0 ? pageHeight : previousHeight
                let direction = abs(dragOffset) > distance / 2 ? (dragOffset < 0 ? 1 : -1) : 0
                if dominantPage != direction {
                    dominantPage = direction
                    onDominantMonth(CalendarDateMath.monthPage(anchor, offset: direction, calendar: calendar))
                }
            }
            .onEnded { value in
                guard !settling else { return }
                let direction = CalendarDateMath.monthPageDirection(translation: value.translation,
                    predicted: value.predictedEndTranslation)
                settling = true
                if dominantPage != direction {
                    dominantPage = direction
                    onDominantMonth(CalendarDateMath.monthPage(anchor, offset: direction, calendar: calendar))
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                    dragOffset = direction == -1 ? previousHeight : -CGFloat(direction) * pageHeight
                } completion: {
                    var transaction = Transaction(); transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        if direction != 0 { onPageMonth(direction) }
                        dragOffset = 0
                        settling = false
                        dominantPage = 0
                    }
                }
            })
        .accessibilityAction(named: "Next month") { onPageMonth(1) }
        .accessibilityAction(named: "Previous month") { onPageMonth(-1) }
        .accessibilityIdentifier("calendar.month.grid")
    }

    private func monthGrid(_ month: Date) -> some View {
        let rowHeight = space.weekHeight
        return VStack(spacing: 0) {
            ForEach(weeks(in: month)) { week in
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 0) {
                    if showWeekNumbers {
                        Text("\(calendar.component(.weekOfYear, from: week.id))")
                            .font(.caption2).foregroundStyle(.tertiary)
                            .lineLimit(1).minimumScaleFactor(0.5).frame(width: 24)
                            .accessibilityHidden(!calendar.isDate(month, equalTo: anchor, toGranularity: .month))
                    }
                    ForEach(visibleDates(in: week.days), id: \.self) { day in
                        if calendar.isDate(day, equalTo: month, toGranularity: .month) {
                            if layout == .list { dayButton(day, month: month, shortRow: rowHeight < ListsDensity.monthRowHeight) }
                            else {
                                overviewDay(day, month: month, rowHeight: rowHeight - 1)
                                    .frame(width: max(1, (availableSize.width - (showWeekNumbers ? 24 : 0)) / CGFloat(showWeekends ? 7 : 5)))
                                    .clipped()
                            }
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: rowHeight - 1)
                                .accessibilityHidden(true)
                        }
                    }
                    }.frame(height: rowHeight - 1)
                }.frame(height: rowHeight)
                .id(week.id)
            }
        }
    }

    private func dayButton(_ day: Date, month: Date, shortRow: Bool) -> some View {
        let entries = index.entries(on: day)
        let selected = calendar.isDate(day, inSameDayAs: selectedDate)
        let today = calendar.isDateInToday(day)
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)

        return CalendarMonthDayLabel(
                day: day,
                entries: entries,
                density: density,
                isToday: today,
                isSelected: selected,
                isInMonth: inMonth,
                isWeekend: calendar.isDateInWeekend(day),
                tint: tint,
                colorForEntry: colorForEntry,
                shortRow: shortRow
            )
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        #if os(visionOS)
        .hoverEffect(.highlight)
        #endif
        .gesture(LongPressGesture(minimumDuration: 0.25, maximumDistance: 10)
            .exclusively(before: TapGesture())
            .onEnded { result in
                guard !settling, abs(dragOffset) < 3 else { return }
                switch result {
                case .first:
                    #if !os(visionOS)
                    UISelectionFeedbackGenerator().selectionChanged()
                    #endif
                    onOpenDay(day)
                case .second: selectedDate = day
                }
            })
        // The date and the numeric badge describe the same button. The
        // previous and next months are present only for interactive paging.
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(!calendar.isDate(month, equalTo: anchor, toGranularity: .month))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selectedDate = day }
        .accessibilityAction(named: "Open day") { onOpenDay(day) }
        .dropDestination(for: String.self) { payloads, _ in
            guard let payload = payloads.first,
                  let drag = Self.parseDragPayload(payload) else {
                return false
            }
            selectedDate = day
            return onMoveToDay(drag.itemId, drag.start, day)
        }
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilityValue(for: entries.count))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(
            "calendar.month.day.\(CalendarDateMath.dayIdentifier(day, calendar: calendar))"
        )
    }

    @State private var agendaScrolled = false

    @ViewBuilder private var selectedDayAgenda: some View {
        #if os(visionOS)
        VStack(spacing: 0) {
            agendaHeading
            agendaEntries
        }
        #else
        agendaEntries
            .safeAreaInset(edge: .top, spacing: 0) { agendaHeading }
            .scrollEdgeEffectStyle(.soft, for: .top)
        #endif
    }

    private var agendaEntries: some View {
        ScrollView {
            CalendarAgendaDaySection(
                day: selectedDate,
                entries: index.entries(on: selectedDate),
                calendar: calendar,
                colorForEntry: colorForEntry,
                canToggle: canToggle,
                onToggle: onToggle,
                onOpen: onOpen,
                onDuplicate: onDuplicate,
                actionsForEntry: actionsForEntry,
                dragPayload: { entry in
                    entry.isEditableOccurrence ? Self.dragPayload(for: entry) : nil
                },
                showsHeader: false
            )
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, ListsDensity.usesCalendarHeader ? 12 : 100)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 1
        } action: { _, scrolled in agendaScrolled = scrolled }
        .accessibilityIdentifier("calendar.month.agenda")
    }

    @ViewBuilder private var agendaHeading: some View {
        if space.columnWidth != nil {
            Button {
                onOpenDay(selectedDate)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedDate.formatted(.dateTime.weekday(.wide)))
                            .font(.title2.bold())
                        Text(selectedDate.formatted(.dateTime.month(.wide).day()))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: ListsDensity.actionSize)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(selectedDate.formatted(date: .complete, time: .omitted))")
            .accessibilityIdentifier("calendar.month.openDay")
            .background(Color(.systemBackground))
            .overlay(alignment: .bottom) { Divider() }
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(selectedDate.formatted(.dateTime.weekday(.wide))).font(.headline)
                Text(selectedDate.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(.systemBackground))
            .overlay(alignment: .bottom) { if agendaScrolled { Divider() } }
            .accessibilityIdentifier("calendar.month.agenda.header")
        }
    }

    private static func dragPayload(for entry: CalendarEntry) -> String {
        "calendar-entry|\(entry.itemId.uuidString)|\(entry.start.timeIntervalSince1970)"
    }

    private func accessibilityValue(for count: Int) -> String {
        switch count {
        case 0: return "No items"
        case 1: return "1 item"
        default: return "\(count) items"
        }
    }

    private static func parseDragPayload(_ payload: String) -> (itemId: UUID, start: Date)? {
        let parts = payload.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == "calendar-entry",
              let itemId = UUID(uuidString: String(parts[1])),
              let seconds = TimeInterval(parts[2]) else {
            return nil
        }
        return (itemId, Date(timeIntervalSince1970: seconds))
    }

    private var weeks: [Week] { weeks(in: anchor) }

    private func weeks(in month: Date) -> [Week] {
        monthDateCache.weeks(in: month, calendar: calendar)
    }

    private var weekdayDates: [Date] {
        guard let first = weeks.first?.days.first else { return [] }
        return CalendarDateMath.visibleWeekdays(
            from: first,
            showWeekends: showWeekends,
            calendar: calendar
        )
    }

    private func visibleDates(in week: [Date]) -> [Date] {
        showWeekends ? week : week.filter { !calendar.isDateInWeekend($0) }
    }
}

private struct CalendarMonthDayLabel: View {
    let day: Date
    let entries: [CalendarEntry]
    let density: CalendarMonthDensity
    let isToday: Bool
    let isSelected: Bool
    let isInMonth: Bool
    let isWeekend: Bool
    let tint: Color
    let colorForEntry: (CalendarEntry) -> Color

    var showsIndicator = true
    var shortRow = false

    @ScaledMetric(relativeTo: .body) private var dayFontSize = 19.0

    var body: some View {
        if shortRow {
            VStack(spacing: 1) {
                dateNumber
                entryIndicator
                    .frame(height: 10)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        } else {
            VStack(spacing: 4) {
                dateNumber
                if showsIndicator {
                    entryIndicator
                        .frame(height: indicatorHeight)
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 3)
            .frame(maxWidth: .infinity, minHeight: showsIndicator ? cellHeight : 33, alignment: .top)
            .contentShape(.rect)
        }
    }

    private var dateNumber: some View {
        Text(day.formatted(.dateTime.day()))
            .font(.system(size: shortRow ? 16 : min(28, dayFontSize), weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(dayForeground)
            .frame(width: shortRow ? 25 : 30, height: shortRow ? 25 : 30)
            .background(dayBackground)
    }

    private var dayForeground: Color {
        if isSelected { return isToday ? .white : ListsTokens.onPrimary }
        if isToday { return tint }
        return isWeekend ? .secondary : .primary
    }

    @ViewBuilder
    private var dayBackground: some View {
        if isSelected {
            Circle().fill(isToday ? tint : Color.primary)
        }
    }

    @ViewBuilder
    private var entryIndicator: some View {
        switch density {
        case .compact:
            HStack(spacing: 2) {
                ForEach(Array(entries.prefix(3))) { entry in
                    Circle()
                        .fill(colorForEntry(entry))
                        .frame(width: 4, height: 4)
                }
            }
        case .details:
            if let first = entries.first {
                HStack(spacing: 3) {
                    Capsule()
                        .fill(colorForEntry(first))
                        .frame(width: 14, height: 4)
                    Text("\(entries.count)")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var indicatorHeight: CGFloat {
        density == .compact ? 4 : 10
    }

    private var cellHeight: CGFloat {
        ListsDensity.monthRowHeight - 1
    }
}
