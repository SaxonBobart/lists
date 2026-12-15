import Foundation

struct QuickCaptureDraft: Equatable {
    var selectedType: Item.ItemType = .task
    var title: String = ""
    var tags: [String] = []
    var notes: String = ""

    var hasDate: Bool = false
    var due: Date = ReminderPreferences.defaultTime()
    var hasTime: Bool = false
    var hasReminder: Bool = false
    var hasAlarm: Bool = false
    var dueTimeZone: String?

    var repeatPreset: RepeatPreset = .never
    var customRRule: String?
    var endRepeatOn: Bool = false
    var endRepeatDate: Date = ScheduleFormatting.defaultEndRepeat()
    var earlyPreset: EarlyReminderPreset = .none
    var customEarly: EarlyReminder?

    var flagged: Bool = false
    var priority: Item.Priority = .none
    var section: String?
    var listId: String = ItemList.inboxId
    var endDate: Date = ReminderPreferences.defaultTime().addingTimeInterval(3600)
    var completable: Bool = false
    var allDay: Bool = false

    static func newItem(
        type: Item.ItemType,
        listID: String,
        section: String?,
        schedule: CalendarCaptureSchedule?,
        now: Date = .now
    ) -> Self {
        let start = schedule?.start ?? (type == .event
            ? EventDefaults.defaultStart(now: now)
            : ReminderPreferences.defaultTime(on: now))
        let allDay = schedule?.isAllDay ?? false
        return Self(
            selectedType: type,
            hasDate: schedule != nil,
            due: start,
            hasTime: schedule?.isAllDay == false,
            dueTimeZone: schedule == nil ? nil : TimeZone.current.identifier,
            section: section,
            listId: listID,
            endDate: schedule?.end ?? EventDefaults.defaultEnd(for: start, allDay: allDay),
            allDay: allDay
        )
    }

    static func pasted(_ item: Item) -> Self {
        let start = item.due ?? ReminderPreferences.defaultTime()
        return Self(
            selectedType: item.type, title: item.title, tags: item.tags, notes: item.body,
            hasDate: item.due != nil, due: start, hasTime: item.due != nil && !item.dueAllDay,
            hasReminder: item.reminder?.enabled == true,
            hasAlarm: item.triggers?.alarm?.enabled == true, dueTimeZone: item.dueTimeZone,
            repeatPreset: item.recurrence == nil ? .never : .custom, customRRule: item.recurrence?.rrule,
            earlyPreset: item.reminder?.early == nil ? .none : .custom, customEarly: item.reminder?.early,
            flagged: item.flagged, priority: item.priority, section: item.section, listId: item.listId,
            endDate: item.end ?? EventDefaults.defaultEnd(for: start, allDay: item.dueAllDay),
            completable: item.completable, allDay: item.dueAllDay
        )
    }

    var hasScheduledDate: Bool { selectedType == .event || hasDate }

    var saveTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty, selectedType == .note else { return trimmed }
        // A body-only note keeps its first line in the Markdown source too.
        let first = notes.drop(while: \.isWhitespace).prefix(while: { !$0.isNewline })
        return String(first.prefix(72)).trimmingCharacters(in: .whitespaces)
    }

    /// A native title field has one paragraph. Keep all the others, including
    /// indentation, blank lines, and the draft body that was already there.
    @discardableResult
    mutating func insertMultilineTitle(_ replacement: String, in range: NSRange) -> Int? {
        guard replacement.contains(where: \.isNewline),
              let selection = Range(range, in: title),
              NSRange(selection, in: title) == range,
              selection.lowerBound == title.endIndex || title.indices.contains(selection.lowerBound),
              selection.upperBound == title.endIndex || title.indices.contains(selection.upperBound) else { return nil }
        let combined = title.replacingCharacters(in: selection, with: replacement)
        guard let newline = combined.firstIndex(where: \.isNewline) else { return nil }
        title = String(combined[..<newline])
        let incoming = String(combined[combined.index(after: newline)...])
        let separator = incoming.isEmpty || notes.isEmpty || incoming.last?.isNewline == true ? "" : "\n"
        notes = incoming + separator + notes
        return incoming.utf16.count
    }

    mutating func selectType(_ type: Item.ItemType, now: Date = .now) {
        guard selectedType != type else { return }
        if type == .event && !hasDate {
            due = EventDefaults.defaultStart(now: now)
            allDay = false
            endDate = EventDefaults.defaultEnd(for: due, allDay: false)
        } else if selectedType == .event && !hasDate {
            // Merely visiting Event shouldn't schedule a note or task.
            due = ReminderPreferences.defaultTime(on: now)
            endDate = EventDefaults.defaultEnd(for: due, allDay: false)
        }
        selectedType = type
    }

    /// Move the span as a unit. A civil day need not contain 24 hours.
    mutating func moveStart(to date: Date, calendar: Calendar = .current) {
        if allDay {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: due),
                                                to: calendar.startOfDay(for: endDate)).day ?? 1
            endDate = calendar.date(byAdding: .day, value: max(1, days), to: date)
                ?? EventDefaults.defaultEnd(for: date, allDay: true)
        } else {
            let duration = endDate.timeIntervalSince(due)
            endDate = date.addingTimeInterval(duration > 0 ? duration : 3600)
        }
        due = date
        if selectedType == .event { keepEventSchedule() }
    }

    var reminderSubtitle: String? {
        guard hasReminder, let fire = NotificationScheduler.effectiveFireDate(for: makeItem()) else { return nil }
        return ScheduleFormatting.relativeDateSubtitle(for: fire) + ", " + ScheduleFormatting.timeSubtitle(for: fire)
    }

    mutating func setEventAllDay(_ enabled: Bool, calendar: Calendar = .current) {
        guard enabled != allDay else { return }
        allDay = enabled
        if enabled {
            hasAlarm = false
            if calendar.isDate(due, inSameDayAs: endDate) {
                endDate = EventDefaults.defaultEnd(for: due, allDay: true, calendar: calendar)
            }
        } else if endDate == EventDefaults.defaultEnd(for: due, allDay: true, calendar: calendar) {
            endDate = EventDefaults.defaultEnd(for: due, allDay: false, calendar: calendar)
        }
        keepEventSchedule()
    }

    mutating func keepEventSchedule() {
        hasDate = true
        hasTime = !allDay
    }

    mutating func setDateEnabled(_ enabled: Bool) {
        hasDate = enabled
        if !enabled {
            hasTime = false
            setReminderEnabled(false)
        }
    }

    mutating func setTimeEnabled(_ enabled: Bool) {
        hasTime = enabled
        if enabled {
            hasDate = true
            allDay = false
        } else {
            hasAlarm = false
        }
    }

    mutating func setReminderEnabled(_ enabled: Bool, now: Date = .now) {
        hasReminder = enabled
        if !enabled {
            hasAlarm = false
            earlyPreset = .none
            customEarly = nil
        } else if selectedType == .event {
            keepEventSchedule()
        } else if !hasDate {
            remind(at: EventDefaults.defaultStart(now: now))
        }
    }

    mutating func setAlarmEnabled(_ enabled: Bool, now: Date = .now) {
        if enabled {
            setReminderEnabled(true, now: now)
            setTimeEnabled(true)
        }
        hasAlarm = enabled
    }

    mutating func remind(at date: Date) {
        setTimeEnabled(true)
        moveStart(to: date)
        hasReminder = true
    }

    /// True when the user has changed anything that should trigger the discard
    /// confirmation in `QuickCaptureSheet`.
    func isDirty(
        defaultListId: String,
        defaultSection: String?,
        defaultNewItemType: Item.ItemType
    ) -> Bool {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSection = normalizedSectionValue(section)
        let normalizedDefaultSection = normalizedSectionValue(defaultSection)
        let commonDirty = !trimmedTitle.isEmpty
            || !tags.isEmpty
            || !notes.isEmpty
            || selectedType != defaultNewItemType
            || flagged
            || priority != .none
            || normalizedSection != normalizedDefaultSection
            || listId != defaultListId

        return commonDirty
            || hasDate
            || hasTime
            || hasReminder
            || hasAlarm
            || repeatPreset != .never
            || endRepeatOn
            || earlyPreset != .none
            || customRRule != nil
            || customEarly != nil
            || completable
    }

    func hasChanges(from initial: Self) -> Bool {
        normalizedForDismissal != initial.normalizedForDismissal
    }

    private var normalizedForDismissal: Self {
        var value = self
        value.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.section = normalizedSectionValue(section)
        if selectedType != .event {
            value.endDate = .distantPast
            value.allDay = false
            if !hasDate { value.due = .distantPast; value.dueTimeZone = nil }
        }
        if !endRepeatOn { value.endRepeatDate = .distantPast }
        return value
    }

    func makeItem() -> Item {
        let trimmedTitle = saveTitle
        let resolved = resolvedSchedule()

        var item = Item(
            type: selectedType,
            title: trimmedTitle,
            listId: listId,
            section: section?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            tags: tags,
            due: resolved.due,
            dueAllDay: resolved.dueAllDay,
            dueTimeZone: resolved.timeZone,
            priority: priority,
            flagged: flagged,
            reminder: resolved.reminder,
            recurrence: resolved.recurrence,
            triggers: resolved.triggers
        )

        item.body = notes
        if selectedType == .event {
            item.end = endDate
            item.completable = completable
            EventDefaults.normalize(&item)
        }
        return item
    }

    private func normalizedSectionValue(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private func resolvedSchedule()
        -> (due: Date?, dueAllDay: Bool, reminder: Reminder?, triggers: Triggers?,
            recurrence: Recurrence?, timeZone: String?) {
        switch selectedType {
        case .task, .note:
            let early = resolvedEarlyReminder()
            let scheduledDue = hasDate ? due : nil
            return (
                due: scheduledDue,
                dueAllDay: hasDate && !hasTime,
                reminder: scheduledDue != nil && hasReminder ? Reminder(enabled: true, early: early) : nil,
                triggers: scheduledDue != nil && hasAlarm ? Triggers(alarm: TriggerToggle(enabled: true)) : nil,
                recurrence: scheduledDue != nil ? composedRRule().map { Recurrence(rrule: $0) } : nil,
                timeZone: scheduledDue != nil ? dueTimeZone : nil
            )

        case .event:
            let early = resolvedEarlyReminder()
            return (
                due: due,
                dueAllDay: allDay,
                reminder: hasReminder ? Reminder(enabled: true, early: early) : nil,
                triggers: hasAlarm ? Triggers(alarm: TriggerToggle(enabled: true)) : nil,
                recurrence: composedRRule().map { Recurrence(rrule: $0) },
                timeZone: nil
            )


        }
    }

    private func resolvedEarlyReminder() -> EarlyReminder? {
        earlyPreset == .custom ? customEarly : earlyPreset.value
    }

    private func composedRRule() -> String? {
        let base = repeatPreset == .custom ? customRRule : repeatPreset.rrule
        guard let base else { return nil }
        return endRepeatOn ? "\(base);UNTIL=\(ScheduleFormatting.formatUntil(endRepeatDate))" : base
    }

}
