import Foundation

struct QuickCaptureDraft: Equatable {
    var selectedType: Item.ItemType = .task
    var title: String = ""
    var tags: [String] = []
    var notes: String = ""
    var viewProperties: [DatabaseInlineEntry.Property] = []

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

    var snooze: Reminder.Snooze?
    private(set) var existingEventTimeZone: String?
    var originalRecurrence: Recurrence?
    var timedSpan: DateInterval?

    static func newItem(
        type: Item.ItemType,
        listID: String,
        section: String?,
        schedule: CalendarCaptureSchedule?,
        smartList: SmartList? = nil,
        now: Date = .now
    ) -> Self {
        let selectedType: Item.ItemType = smartList == .notes ? .note : type
        let start = schedule?.start ?? (selectedType == .event
            ? EventDefaults.defaultStart(now: now)
            : ReminderPreferences.defaultTime(on: now))
        let allDay = schedule?.isAllDay ?? false
        var draft = Self(
            selectedType: selectedType,
            hasDate: schedule != nil,
            due: start,
            hasTime: schedule?.isAllDay == false,
            dueTimeZone: schedule == nil ? nil : TimeZone.current.identifier,
            section: section,
            listId: listID,
            endDate: schedule?.end ?? EventDefaults.defaultEnd(for: start, allDay: allDay),
            allDay: allDay
        )

        // Apply a query's defaults only to a new draft, exactly once. Pasting,
        // changing the destination or removing an alert must not reapply them.
        switch smartList {
        case .today, .scheduled:
            if schedule == nil {
                if selectedType == .event {
                    // The next whole hour can be tomorrow.
                    if smartList == .today && !Calendar.current.isDate(start, inSameDayAs: now) {
                        draft.moveStart(to: Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now)
                    }
                    draft.keepEventSchedule()
                } else {
                    draft.setDateEnabled(true)
                }
            }
        case .reminders, .alarms:
            if schedule == nil {
                draft.remind(at: now.addingTimeInterval(3600))
            } else if smartList == .alarms && allDay && selectedType != .event {
                draft.remind(at: ReminderPreferences.defaultTime(on: start))
            } else {
                draft.setReminderEnabled(true, now: now)
            }
            if smartList == .alarms { draft.setAlarmEnabled(true, now: now) }
        case .flagged:
            draft.flagged = true
        case .notes, .completed, .tags, .all, nil:
            break
        }
        return draft
    }

    static func editingSchedule(of item: Item) -> Self {
        var draft = pasted(item)
        // A freshly pasted event uses local time. Editing an existing one
        // must preserve the original zone, including across a cancelled snooze.
        draft.existingEventTimeZone = item.type == .event ? item.dueTimeZone : nil
        draft.snooze = item.reminder?.snooze
        return draft
    }

    static func pasted(_ item: Item, placement: Self? = nil) -> Self {
        let start = item.due ?? ReminderPreferences.defaultTime()
        let parts = item.recurrence.map { RRuleParts.splitUntil(from: $0.rrule) }
        let until = parts?.until.flatMap { ScheduleFormatting.parseUntil($0) }
        let preset = parts.map { parts in
            RepeatPreset.taskOptions.first { $0.rrule == parts.base } ?? .custom
        } ?? .never
        let early = item.reminder?.early.map { early in
            EarlyReminderPreset.allCases.first { $0.value == early } ?? .custom
        } ?? .none
        // A date selected in the property calendar is a placement, just
        // like pasting into a time slot. Keep any existing categories and
        // leave unrecognised property values entirely untouched.
        var properties: [DatabaseInlineEntry.Property] = []
        if let placement, placement.listId == item.listId, !item.hasCustomPropertyStorageConflict {
            properties = placement.viewProperties.compactMap { suggestion in
                let field = suggestion.field
                guard field.kind != .date, let existing = DatabaseSchema.property(field, in: item) else {
                    return suggestion
                }
                guard DatabaseSchema.decode(existing.value, field: field) != nil else { return nil }
                return .init(field: field, raw: existing.value)
            }
        }
        return Self(
            selectedType: item.type, title: item.title, tags: item.tags, notes: item.body, viewProperties: properties,
            hasDate: item.due != nil, due: start, hasTime: item.due != nil && !item.dueAllDay,
            hasReminder: item.reminder?.enabled == true,
            hasAlarm: item.triggers?.alarm?.enabled == true, dueTimeZone: item.dueTimeZone,
            repeatPreset: preset, customRRule: preset == .custom ? parts?.base : nil,
            endRepeatOn: until != nil, endRepeatDate: until ?? ScheduleFormatting.defaultEndRepeat(),
            earlyPreset: early, customEarly: early == .custom ? item.reminder?.early : nil,
            flagged: item.flagged, priority: item.priority, section: item.section, listId: item.listId,
            endDate: item.end ?? EventDefaults.defaultEnd(for: start, allDay: item.dueAllDay),
            completable: item.completable, allDay: item.dueAllDay, originalRecurrence: item.recurrence
        )
    }

    var hasScheduledDate: Bool { selectedType == .event || hasDate }

    var saveTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty, selectedType == .note else { return trimmed }
        // A body-only note keeps its first line in the Markdown source too.
        let first = notes.drop(while: \.isWhitespace).prefix(while: { !$0.isNewline })
        let line = String(first).trimmingCharacters(in: .whitespaces)
        guard line.utf8.count < 2048, line.contains("](") else { return String(line.prefix(72)) }
        if let media = MarkdownMediaReference.block(in: line) {
            return String((media.label.nilIfEmpty ?? "Attachment").prefix(72))
        }
        if let link = MarkdownInlineLink.links(in: line).first, link.markdownRange.length == line.utf16.count {
            return String(link.label.prefix(72))
        }
        return String(line.prefix(72))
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
        if type == .event && hasDate && !hasTime && !allDay {
            setEventAllDay(true)
        } else if type == .event && !hasDate {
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
        guard hasReminder else { return nil }
        let item = makeItem()
        guard let fire = NotificationScheduler.effectiveFireDate(for: item) else { return nil }
        if item.snoozedUntil != nil,
           let text = ScheduleSummary.snoozeDescription(until: fire) { return text }
        return ScheduleFormatting.relativeDateSubtitle(for: fire) + ", " + ScheduleFormatting.timeSubtitle(for: fire)
    }

    mutating func setEventAllDay(_ enabled: Bool, calendar: Calendar = .current) {
        guard enabled != allDay else { return }
        allDay = enabled
        if enabled {
            hasAlarm = false
            timedSpan = DateInterval(start: due, end: max(due, endDate))
            due = calendar.startOfDay(for: due)
            let lastInstant = max(due, endDate.addingTimeInterval(-1))
            endDate = EventDefaults.exclusiveEnd(through: lastInstant, calendar: calendar)
        } else {
            let lastDay = EventDefaults.lastDay(start: due, end: endDate, calendar: calendar)
            let oldTime = timedSpan?.start ?? ReminderPreferences.defaultTime(on: due, calendar: calendar)
            let parts = calendar.dateComponents([.hour, .minute, .second], from: oldTime)
            due = calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0,
                                second: parts.second ?? 0, of: due) ?? due
            let duration = max(60, timedSpan?.duration ?? 3600)
            let proposed = due.addingTimeInterval(duration)
            if calendar.isDate(lastDay, inSameDayAs: proposed.addingTimeInterval(-1)) {
                endDate = proposed
            } else {
                let time = calendar.dateComponents([.hour, .minute, .second], from: proposed)
                let end = calendar.date(bySettingHour: time.hour ?? 10, minute: time.minute ?? 0,
                                        second: time.second ?? 0, of: lastDay)
                endDate = end.flatMap { $0 > due ? $0 : nil } ?? due.addingTimeInterval(3600)
            }
            timedSpan = nil
        }
        keepEventSchedule()
    }

    mutating func setEventEnd(_ end: Date, calendar: Calendar = .current) {
        endDate = allDay
            ? EventDefaults.exclusiveEnd(through: max(due, end), calendar: calendar)
            : max(end, due.addingTimeInterval(60))
        keepEventSchedule()
    }

    mutating func keepEventSchedule() {
        hasDate = true
        hasTime = !allDay
    }

    /// A suggestion for the time wheel only. Cancelling leaves the original draft intact.
    func quickScheduleProposal(now: Date = .now) -> Self {
        guard selectedType == .task, !hasDate else { return self }
        var proposal = self
        proposal.setTimeEnabled(true)
        proposal.moveStart(to: EventDefaults.defaultStart(now: now))
        return proposal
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
            snooze = nil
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
            if selectedType == .event && allDay { setEventAllDay(false) }
            setReminderEnabled(true, now: now)
            setTimeEnabled(true)
        }
        hasAlarm = enabled
    }

    /// Capture and a saved task stage exactly the same values. Nothing in
    /// the stored item changes until the user confirms the date sheet.
    mutating func prepareDatePicker(withReminder: Bool, now: Date = .now) {
        setReminderEnabled(withReminder, now: now)
        setDateEnabled(true)
        setTimeEnabled(withReminder)
    }

    /// Presets are for an unambiguous first alert. In particular, a task
    /// completed or scheduled elsewhere while the menu was open must retain
    /// that change. Unusual or disabled settings stay in the full editor.
    static func offersFirstReminder(for item: Item, now: Date = .now) -> Bool {
        item.type == .task && item.deletedAt == nil && !item.isComplete(at: now)
            && item.due == nil && item.end == nil && item.dueTimeZone == nil
            && item.reminder == nil && item.triggers?.alarm == nil && item.recurrence == nil
    }

    static func addingFirstReminder(to live: Item, at date: Date, now: Date = .now) -> Item? {
        guard date > now, offersFirstReminder(for: live, now: now) else { return nil }
        let initial = editingSchedule(of: live)
        var draft = initial
        draft.remind(at: date)
        return draft.applyingSchedule(to: live, from: initial)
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
        value.timedSpan = nil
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

    /// A link is relative to its owning list. Keep meaning when moving the
    /// draft, including media in nested lists and links to individual headings.
    mutating func move(to listID: String, items: [Item], lists: [ItemList], fileNames: [UUID: String]) {
        guard listID != listId else { return }
        let old = makeItem()
        listId = listID
        section = nil
        guard notes.contains("](") else { return }
        var moved = old
        moved.listId = listID
        notes = DocumentMarkdownIndex.rewritingPortableDestinations(
            in: moved, oldSource: old, oldItems: items, oldLists: lists, oldDocumentFileNames: fileNames,
            newItems: items, newLists: lists, newDocumentFileNames: fileNames)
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

        for value in viewProperties {
            _ = DatabaseSchema.set(value.raw, field: value.field, in: &item)
        }
        item.body = notes
        if selectedType == .event {
            item.end = endDate
            item.completable = completable
            EventDefaults.normalize(&item)
        }
        if let snooze, snooze.date(for: item) != nil { item.reminder?.snooze = snooze }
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
                recurrence: scheduledDue != nil ? composedRecurrence() : nil,
                timeZone: scheduledDue != nil ? dueTimeZone : nil
            )

        case .event:
            let early = resolvedEarlyReminder()
            return (
                due: due,
                dueAllDay: allDay,
                reminder: hasReminder ? Reminder(enabled: true, early: early) : nil,
                triggers: hasAlarm ? Triggers(alarm: TriggerToggle(enabled: true)) : nil,
                recurrence: composedRecurrence(),
                timeZone: existingEventTimeZone
            )


        }
    }

    private func resolvedEarlyReminder() -> EarlyReminder? {
        earlyPreset == .custom ? customEarly : earlyPreset.value
    }

    private func composedRecurrence() -> Recurrence? {
        guard let base = repeatPreset == .custom ? customRRule : repeatPreset.rrule else { return nil }
        if let originalRecurrence {
            let parts = RRuleParts.splitUntil(from: originalRecurrence.rrule)
            let until = parts.until.flatMap { ScheduleFormatting.parseUntil($0) }
            if base == parts.base, endRepeatOn == (until != nil), !endRepeatOn || endRepeatDate == until {
                return originalRecurrence
            }
        }
        let rule = endRepeatOn ? "\(base);UNTIL=\(ScheduleFormatting.formatUntil(endRepeatDate))" : base
        return Recurrence(rrule: rule)
    }

    /// A schedule sheet borrows only the scheduling portion of a capture
    /// draft. It never replaces the live document or its unrelated triggers.
    func applyingSchedule(to live: Item, from initial: Self) -> Item? {
        guard live.type == selectedType, live.deletedAt == nil else { return nil }
        let previous = initial.makeItem()
        let proposed = makeItem()
        var result = live
        if proposed.due != previous.due || proposed.dueAllDay != previous.dueAllDay || proposed.end != previous.end {
            result.due = proposed.due
            result.dueAllDay = proposed.dueAllDay
            result.end = proposed.end
        }
        if selectedType == .event && initial.completable != completable {
            result.completable = completable
            if !completable {
                result.done = false
                result.completedAt = nil
            }
        }
        if proposed.dueTimeZone != previous.dueTimeZone { result.dueTimeZone = proposed.dueTimeZone }
        if proposed.reminder != previous.reminder { result.reminder = proposed.reminder }
        if proposed.recurrence != previous.recurrence { result.recurrence = proposed.recurrence }
        if proposed.triggers?.alarm != previous.triggers?.alarm {
            var triggers = live.triggers ?? Triggers()
            triggers.alarm = proposed.triggers?.alarm
            result.triggers = triggers == Triggers() ? nil : triggers
        }
        return result
    }
}
