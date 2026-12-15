import Foundation
import Testing
@testable import Lists

struct QuickCaptureDraftTests {
    @Test func legacyUrgentTriggerDecodesAsAlarm() throws {
        let json = #"{"urgent":{"enabled":true}}"#.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(Triggers.self, from: json)
        let encoded = try JSONEncoder().encode(decoded)
        let encodedString = String(data: encoded, encoding: .utf8) ?? ""

        #expect(decoded.alarm?.enabled == true)
        #expect(encodedString.contains("\"alarm\""))
        #expect(!encodedString.contains("\"urgent\""))
    }

    @Test func prefilledCalendarDraftOnlyProtectsActualChanges() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let initial = QuickCaptureDraft(selectedType: .event, hasDate: true, due: start,
                                        hasTime: true, endDate: start.addingTimeInterval(3600))
        #expect(!initial.hasChanges(from: initial))
        var edited = initial
        edited.due = start.addingTimeInterval(60)
        #expect(edited.hasChanges(from: initial))
        edited.due = start
        #expect(!edited.hasChanges(from: initial))
        edited.allDay = true
        #expect(edited.hasChanges(from: initial))
        edited = initial
        edited.title = "Plan"
        #expect(edited.hasChanges(from: initial))
        edited.title = "  "
        #expect(!edited.hasChanges(from: initial))
        edited.tags = ["work"]
        #expect(edited.hasChanges(from: initial))
    }

    @Test func dormantPickerDatesDoNotCreateDirtyCaptureDrafts() {
        let initial = QuickCaptureDraft()
        var edited = initial
        edited.due = initial.due.addingTimeInterval(60)
        edited.endDate = initial.endDate.addingTimeInterval(60)
        edited.endRepeatDate = initial.endRepeatDate.addingTimeInterval(60)
        #expect(!edited.hasChanges(from: initial))
        edited.hasDate = true
        #expect(edited.hasChanges(from: initial))
        edited.hasDate = false
        #expect(!edited.hasChanges(from: initial))
        edited.flagged = true
        #expect(edited.hasChanges(from: initial))
        edited.flagged = false
        edited.priority = .high
        #expect(edited.hasChanges(from: initial))
    }

    @Test func cleanTaskDraftDoesNotAskBeforeDiscarding() {
        let draft = QuickCaptureDraft()

        #expect(!draft.isDirty(
            defaultListId: ItemList.inboxId,
            defaultSection: nil,
            defaultNewItemType: .task
        ))
    }

    @Test func whitespaceOnlyTitleDoesNotDirtyQuickCapture() {
        let draft = QuickCaptureDraft(title: "   \n ")

        #expect(!draft.isDirty(
            defaultListId: ItemList.inboxId,
            defaultSection: nil,
            defaultNewItemType: .task
        ))
    }

    @Test func semanticallySameSectionDoesNotDirtyQuickCapture() {
        let draft = QuickCaptureDraft(section: "  admin  ")

        #expect(!draft.isDirty(
            defaultListId: ItemList.inboxId,
            defaultSection: "admin",
            defaultNewItemType: .task
        ))
    }

    @Test func scheduleFieldsDirtyTaskQuickCapture() {
        let draft = QuickCaptureDraft(hasDate: true, hasReminder: true, earlyPreset: .oneHour)

        #expect(draft.isDirty(
            defaultListId: ItemList.inboxId,
            defaultSection: nil,
            defaultNewItemType: .task
        ))
    }

    @Test func taskDraftKeepsTitleHashtagsAndDateOnlySchedule() {
        let due = ISO8601.date(from: "2026-06-23T09:00:00.000Z")!
        let until = ISO8601.date(from: "2026-12-23T00:00:00.000Z")!

        let item = QuickCaptureDraft(
            selectedType: .task,
            title: "Pay rates #finance",
            tags: ["work"],
            notes: "Use the payroll portal.",
            hasDate: true,
            due: due,
            hasTime: false,
            hasReminder: true,
            dueTimeZone: "Australia/Brisbane",
            repeatPreset: .daily,
            endRepeatOn: true,
            endRepeatDate: until,
            earlyPreset: .oneHour,
            priority: .high,
            section: "  admin  ",
            listId: "work"
        ).makeItem()

        #expect(item.title == "Pay rates #finance")
        #expect(item.tags == ["work"])
        #expect(item.body == "Use the payroll portal.")
        #expect(item.due == due)
        #expect(item.dueAllDay)
        #expect(item.dueTimeZone == "Australia/Brisbane")
        #expect(item.reminder?.early?.value == 1)
        #expect(item.reminder?.early?.unit == .hour)
        #expect(item.recurrence?.rrule == "FREQ=DAILY;UNTIL=20261223T000000Z")
        #expect(item.priority == .high)
        #expect(item.section == "admin")
    }

    @Test func eventDraftAlwaysCarriesEndAndIgnoresTimeZone() {
        let start = ISO8601.date(from: "2026-06-23T12:00:00.000Z")!
        let end = ISO8601.date(from: "2026-06-23T13:00:00.000Z")!

        let item = QuickCaptureDraft(
            selectedType: .event,
            title: "Lunch",
            notes: "Corner table.",
            due: start,
            hasAlarm: true,
            dueTimeZone: "America/Los_Angeles",
            endDate: end,
            completable: true,
            allDay: true
        ).makeItem()

        #expect(item.due == start)
        #expect(item.end == end)
        #expect(item.dueAllDay)
        #expect(item.completable)
        #expect(item.dueTimeZone == nil)
        #expect(item.triggers?.alarm?.enabled == true)
        #expect(item.body == "Corner table.")
    }

    @Test func eventDraftRepairsEndBeforeStart() throws {
        let start = ISO8601.date(from: "2026-06-23T12:00:00.000Z")!
        let staleEnd = ISO8601.date(from: "2026-06-23T11:00:00.000Z")!

        let item = QuickCaptureDraft(
            selectedType: .event,
            title: "Lunch",
            due: start,
            endDate: staleEnd
        ).makeItem()

        #expect(item.due == start)
        #expect(abs(try #require(item.end).timeIntervalSince(start) - 3_600) <= 1)
    }

    @Test func undatedTaskDraftDropsDateBoundFields() {
        let due = ISO8601.date(from: "2026-06-23T09:00:00.000Z")!

        let item = QuickCaptureDraft(
            selectedType: .task,
            title: "Loose thought",
            hasDate: false,
            due: due,
            hasTime: true,
            hasReminder: true,
            hasAlarm: true,
            dueTimeZone: "Australia/Brisbane",
            repeatPreset: .daily,
            earlyPreset: .oneHour
        ).makeItem()

        #expect(item.due == nil)
        #expect(!item.dueAllDay)
        #expect(item.reminder == nil)
        #expect(item.triggers == nil)
        #expect(item.recurrence == nil)
        #expect(item.dueTimeZone == nil)
    }

    @Test func multilinePasteRespectsGraphemeSelectionAndExistingBody() {
        var draft = QuickCaptureDraft(selectedType: .note, title: "🚙 old", notes: "Existing text")
        let range = (draft.title as NSString).range(of: "old")
        let incoming = "Inspection\r\n\r\n  - [ ] Check **oil**\r\n  - [ ] Tyres 🛞"
        let caret = draft.insertMultilineTitle(incoming, in: range)
        let expected = "\r\n  - [ ] Check **oil**\r\n  - [ ] Tyres 🛞"
        #expect(draft.title == "🚙 Inspection")
        #expect(draft.notes == expected + "\nExisting text")
        #expect(caret == expected.utf16.count)
        #expect(draft.makeItem().body == draft.notes)
        let saved = draft
        #expect(draft.insertMultilineTitle("A\nB", in: NSRange(location: 1, length: 0)) == nil)
        #expect(draft == saved)
    }

    @Test func noteCanStartInBodyWithoutLosingAnySource() {
        var draft = QuickCaptureDraft(selectedType: .note)
        draft.notes = "   \n\t"
        #expect(draft.saveTitle.isEmpty)
        draft.notes = "\n  Inspection details\n\n- [ ] Ask for the logbook"
        #expect(draft.makeItem().title == "Inspection details")
        #expect(draft.makeItem().body == draft.notes)
        draft.selectType(.task)
        #expect(draft.saveTitle.isEmpty)
        draft.title = "Phone"
        #expect(draft.makeItem().body == draft.notes)
    }

    @Test func dueDateAloneNeverSubscribesToNotifications() {
        var draft = QuickCaptureDraft()
        draft.setDateEnabled(true)
        #expect(draft.makeItem().dueAllDay)
        #expect(draft.makeItem().reminder == nil)
        draft.setTimeEnabled(true)
        #expect(!draft.makeItem().dueAllDay)
        #expect(draft.makeItem().reminder == nil)
        draft.setAlarmEnabled(true)
        #expect(draft.makeItem().reminder?.enabled == true)
        #expect(draft.makeItem().triggers?.alarm?.enabled == true)
        draft.earlyPreset = .oneHour
        draft.setDateEnabled(false)
        #expect(!draft.hasTime && !draft.hasAlarm && !draft.hasReminder)
        #expect(draft.earlyPreset == .none)
        #expect(draft.makeItem().reminder == nil)
    }

    @Test func quickReminderMatchesTheSingleNotificationAndCanBeMadeSilent() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var draft = QuickCaptureDraft(title: "Pick up keys")
        let target = now.addingTimeInterval(900)
        draft.remind(at: target)
        #expect(NotificationScheduler.singleReminderFireDate(for: draft.makeItem(), now: now) == target)
        #expect(draft.reminderSubtitle?.contains(ScheduleFormatting.timeSubtitle(for: target)) == true)
        draft.setReminderEnabled(false)
        #expect(draft.makeItem().due == target)
        #expect(draft.reminderSubtitle == nil)
        #expect(NotificationScheduler.singleReminderFireDate(for: draft.makeItem(), now: now) == nil)
    }

    @Test func changingTypeOnlyCarriesAnExplicitSchedule() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var draft = QuickCaptureDraft.newItem(type: .note, listID: "cars", section: "shortlist", schedule: nil, now: now)
        draft.notes = "# Options\n\n1. Hatchback"
        let initial = draft
        draft.selectType(.event, now: now)
        #expect(draft.makeItem().due == EventDefaults.defaultStart(now: now))
        draft.selectType(.note, now: now)
        #expect(!draft.hasChanges(from: initial))
        #expect(draft.makeItem().due == nil)
        draft.selectType(.event, now: now)
        let start = now.addingTimeInterval(4 * 3600)
        draft.moveStart(to: start)
        draft.selectType(.task, now: now)
        #expect(draft.makeItem().due == start)
        #expect(!draft.makeItem().dueAllDay)
        #expect(draft.makeItem().section == "shortlist")
        #expect(draft.makeItem().listId == "cars")
        #expect(draft.makeItem().body == initial.notes)
        #expect(draft.makeItem().reminder == nil)
    }

    @Test func movingAnEventKeepsItsDurationAndAllDaySpansUseCalendarDays() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var draft = QuickCaptureDraft.newItem(
            type: .event, listID: "day", section: nil,
            schedule: .init(start: start, end: start.addingTimeInterval(5400), isAllDay: false)
        )
        let later = start.addingTimeInterval(3 * 86400)
        draft.moveStart(to: later)
        #expect(draft.makeItem().end == later.addingTimeInterval(5400))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Australia/Sydney"))
        let before = try #require(calendar.date(from: .init(year: 2026, month: 10, day: 3)))
        let after = try #require(calendar.date(from: .init(year: 2026, month: 10, day: 5)))
        draft.allDay = true
        draft.endDate = try #require(calendar.date(byAdding: .day, value: 2, to: later))
        draft.moveStart(to: before, calendar: calendar)
        #expect(draft.makeItem().end == after)
    }
}
