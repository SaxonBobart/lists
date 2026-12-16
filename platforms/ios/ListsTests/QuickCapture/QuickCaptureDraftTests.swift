import Foundation
import Testing
@testable import Lists

struct QuickCaptureDraftTests {
    @Test func quickTimeIsOnlyAProposalAndPreservesExistingSchedules() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var task = QuickCaptureDraft.newItem(type: .task, listID: "cars", section: nil, schedule: nil, now: now)
        task.title = "Inspection"
        task.tags = ["cars"]
        let proposal = task.quickScheduleProposal(now: now)
        #expect(task.makeItem().due == nil)
        #expect(proposal.hasDate && proposal.hasTime && !proposal.hasReminder)
        #expect(proposal.makeItem().due == EventDefaults.defaultStart(now: now))
        #expect(proposal.tags == task.tags && proposal.title == task.title)
        task.setDateEnabled(true)
        #expect(task.quickScheduleProposal(now: now) == task)
        task.remind(at: now.addingTimeInterval(7200))
        #expect(task.quickScheduleProposal(now: now) == task)
        for type in [Item.ItemType.note, .event] {
            let other = QuickCaptureDraft.newItem(type: type, listID: "cars", section: nil, schedule: nil, now: now)
            #expect(other.quickScheduleProposal(now: now) == other)
        }
    }

    @Test func destinationEditsValidateAndIgnoreLatePickerChanges() {
        let price = DatabaseField(name: "Price", kind: .number)
        var draft = QuickCaptureDraft.newItem(type: .note, listID: "cars", section: nil, schedule: nil)
        draft.editCaptureField(price, raw: "bad", destination: "cars")
        #expect(draft.invalidCaptureField == price)
        draft.editCaptureField(price, raw: "12000", destination: "cars")
        #expect(draft.invalidCaptureField == nil)
        #expect(DatabaseSchema.property(price, in: draft.makeItem())?.value == "12000")
        var parked: [String: [DatabaseInlineEntry.Property]] = [:]
        draft.changeCaptureDestination(to: "other", parked: &parked, items: [], lists: [], fileNames: [:])
        draft.editCaptureField(price, raw: "99", destination: "cars")
        #expect(draft.makeItem().customProperties.isEmpty)
        draft.changeCaptureDestination(to: "cars", parked: &parked, items: [], lists: [], fileNames: [:])
        #expect(draft.viewProperties.count == 1)
        #expect(draft.viewProperties.first?.raw == "12000")
    }

    @Test func freshCaptureBelongsToItsStartingQueryWithoutTouchingAnOrdinaryDraft() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for type in Item.ItemType.allCases {
            for smart in [SmartList.today, .scheduled, .notes, .reminders, .alarms, .flagged] {
                var draft = QuickCaptureDraft.newItem(type: type, listID: "garage", section: "Next", schedule: nil,
                                                      smartList: smart, now: now)
                let initial = draft
                #expect(!draft.hasChanges(from: initial))
                draft.title = "Pick up keys"
                let item = draft.makeItem()
                #expect(draft.hasChanges(from: initial))
                #expect(item.type == (smart == .notes ? .note : type))
                #expect(item.section == "Next" && item.listId == "garage")
                #expect(smart.matches(item, now: now))
                #expect(item.flagged == (smart == .flagged))
                #expect((item.triggers?.alarm?.enabled == true) == (smart == .alarms))
                if smart == .reminders || smart == .alarms {
                    #expect(item.due == now.addingTimeInterval(3600))
                    #expect(NotificationScheduler.singleReminderFireDate(for: item, now: now) == item.due)
                    draft.setReminderEnabled(false)
                    #expect(draft.makeItem().reminder == nil)
                    #expect(draft.makeItem().triggers == nil)
                } else {
                    #expect(item.reminder == nil)
                    #expect(NotificationScheduler.singleReminderFireDate(for: item, now: now) == nil)
                }
                if smart == .today || smart == .scheduled {
                    #expect(item.dueAllDay == (type != .event))
                }
            }
        }
        for smart in [SmartList.all, .completed, .tags] {
            let plain = QuickCaptureDraft.newItem(type: .task, listID: "garage", section: nil, schedule: nil,
                                                  smartList: smart, now: now).makeItem()
            #expect(plain.due == nil && !plain.flagged && !plain.done)
            #expect(plain.reminder == nil && plain.triggers == nil)
        }
    }

    @Test func lateTodayAndCalendarSlotsKeepTheirDayAndDuration() throws {
        let clock = Calendar.current
        let now = try #require(clock.date(bySettingHour: 23, minute: 57, second: 42, of: .now))
        let today = QuickCaptureDraft.newItem(type: .event, listID: "trip", section: nil,
                                              schedule: nil, smartList: .today, now: now).makeItem()
        #expect(SmartList.today.matches(today, now: now))
        #expect(today.end == today.due?.addingTimeInterval(3600))

        let start = now.addingTimeInterval(86400)
        let slot = CalendarCaptureSchedule(start: start, end: start.addingTimeInterval(5400), isAllDay: false)
        for smart in [SmartList.flagged, .today, .alarms, .reminders, .scheduled] {
            let item = QuickCaptureDraft.newItem(type: .event, listID: "trip", section: nil,
                                                 schedule: slot, smartList: smart, now: now).makeItem()
            #expect(item.due == slot.start)
            #expect(item.end == slot.end)
            #expect(!item.dueAllDay)
            #expect(item.flagged == (smart == .flagged))
            #expect((item.reminder?.enabled == true) == (smart == .alarms || smart == .reminders))
        }
        let day = clock.startOfDay(for: start)
        let placement = CalendarCaptureSchedule(start: day, end: nil, isAllDay: true)
        let reminder = QuickCaptureDraft.newItem(type: .task, listID: "trip", section: nil,
                                                schedule: placement, smartList: .reminders, now: now).makeItem()
        #expect(reminder.dueAllDay && reminder.due == day)
        #expect(NotificationScheduler.effectiveFireDate(for: reminder) == ReminderPreferences.defaultTime(on: day))
        let alarm = QuickCaptureDraft.newItem(type: .task, listID: "trip", section: nil,
                                               schedule: placement, smartList: .alarms, now: now).makeItem()
        #expect(!alarm.dueAllDay && alarm.due == ReminderPreferences.defaultTime(on: day))
        #expect(SmartList.alarms.matches(alarm, now: now))
    }

    @Test func propertyCalendarPutsTheChosenDayOnlyInItsNamedField() throws {
        let date = try #require(ISO8601.date(from: "2026-03-08T11:30:00.000Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let expiry = DatabaseField(name: "Registration", kind: .date)
        let status = DatabaseField(name: "Status", kind: .select, options: [.init(name: "Shortlist")])
        var saved = DatabaseView()
        saved.layout = "calendar"
        saved.calendarDate = expiry.key
        saved.filters = [.init(field: status.key, operation: "equals", value: "Shortlist")]
        saved.newItemType = "note"
        let schedule = CalendarCaptureSchedule(start: date, isAllDay: false)
        let draft = QuickCaptureDraft.forView(saved, list: .makeInbox(), fields: [expiry, status],
            defaultType: .task, section: nil, schedule: schedule, now: date, calendar: calendar)
        #expect(draft.selectedType == .note)
        #expect(!draft.hasDate && !draft.hasTime && !draft.hasReminder && !draft.hasAlarm)
        #expect(!draft.hasChanges(from: draft))
        var edited = draft
        let statusIndex = try #require(edited.viewProperties.firstIndex { $0.field.id == status.id })
        edited.viewProperties[statusIndex].raw = ""
        #expect(edited.hasChanges(from: draft))
        #expect(DatabaseSchema.property(status, in: edited.makeItem()) == nil)
        let item = draft.makeItem()
        #expect(item.due == nil && item.end == nil && item.reminder == nil && item.triggers == nil)
        #expect(DatabaseSchema.property(status, in: item)?.value == status.options[0].id.uuidString)
        #expect(DatabaseQuery.matches(item, view: saved, list: .makeInbox(), fields: [expiry, status]))
        let projected = DatabaseQuery.calendarProjection([item], dateField: expiry, calendar: calendar)
        #expect(projected.first?.due == calendar.startOfDay(for: date))
        #expect(projected.first?.id == item.id)
        edited.selectType(.task)
        edited.remind(at: date)
        #expect(edited.makeItem().due == date)
        #expect(DatabaseSchema.property(expiry, in: edited.makeItem())?.value == DatabaseSchema.property(expiry, in: item)?.value)
    }

    @Test func normalCalendarRetainsItsScheduleAndTableHonoursExplicitEntryType() throws {
        let date = try #require(ISO8601.date(from: "2026-05-20T09:00:00.000Z"))
        let schedule = CalendarCaptureSchedule(start: date, isAllDay: false)
        var view = DatabaseView()
        view.layout = "calendar"
        view.newItemType = "note"
        let scheduled = QuickCaptureDraft.forView(view, list: .makeInbox(), fields: [], defaultType: .event,
            section: nil, schedule: schedule)
        #expect(scheduled.viewProperties.isEmpty && scheduled.selectedType == .event)
        #expect(scheduled.makeItem().due == date)
        view.layout = "table"
        func row() -> Item {
            DatabaseInlineEntry.makeItem(title: "Typed", defaultType: .task, group: "", view: view,
                list: .makeInbox(), fields: [], items: [], now: date)
        }
        #expect(row().type == .note)
        view.newItemType = "event"
        #expect(row().type == .event && row().due == EventDefaults.defaultStart(now: date))
        view.newItemType = "future_kind"
        #expect(row().type == .task)
        view.filters = [.init(field: "type", operation: "equals", value: "note")]
        #expect(row().type == .note)
    }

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

    @Test func firstReminderPreservesRecentWritingAndNeverReplacesAnExistingSchedule() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fire = now.addingTimeInterval(900)
        var task = Item(type: .task, title: "Call", body: "## Questions\n- [ ] Photo", listId: ItemList.inboxId,
                        tags: ["car"], priority: .high, flagged: true)
        task.triggers = Triggers(location: LocationTrigger(enabled: true, fire: .arrive))
        let updated = try #require(QuickCaptureDraft.addingFirstReminder(to: task, at: fire, now: now))
        var expected = task
        expected.due = fire
        expected.reminder = .init(enabled: true)
        #expect(updated == expected)
        #expect(ScheduleSummary(updated, now: now)?.additionalReminder == nil)
        #expect(ScheduleSummary(updated, now: fire)?.additionalReminder == "Reminder passed")
        #expect(ScheduleSummary(updated, now: now)?.spokenReminder == "Reminder")
        #expect(ScheduleSummary(updated, now: fire)?.spokenReminder == "Reminder passed")
        #expect(QuickCaptureDraft.addingFirstReminder(to: task, at: now, now: now) == nil)
        #expect(QuickCaptureDraft.addingFirstReminder(to: updated, at: fire, now: now) == nil)
        for variant in ["scheduled", "disabled", "recurring", "deleted", "done", "event", "note", "zone"] {
            var other = task
            switch variant {
            case "scheduled": other.due = now
            case "disabled": other.reminder = .init(enabled: false)
            case "recurring": other.recurrence = .init(rrule: "FREQ=DAILY")
            case "deleted": other.deletedAt = now
            case "done": other.done = true
            case "event": other.type = .event
            case "note": other.type = .note
            default: other.dueTimeZone = "Pacific/Auckland"
            }
            #expect(QuickCaptureDraft.addingFirstReminder(to: other, at: fire, now: now) == nil)
        }
    }

    @Test func pickingTheFirstDateDoesNotCommitUntilConfirmedAndCanStaySilent() throws {
        let task = Item(type: .task, title: "Call", listId: ItemList.inboxId)
        let initial = QuickCaptureDraft.editingSchedule(of: task)
        for withReminder in [true, false] {
            var draft = initial
            draft.prepareDatePicker(withReminder: withReminder)
            #expect(!initial.hasDate && !initial.hasReminder)
            #expect(draft.hasDate && draft.hasTime == withReminder && draft.hasReminder == withReminder)
            let item = try #require(draft.applyingSchedule(to: task, from: initial))
            #expect(item.due != nil && item.dueAllDay != withReminder)
            #expect((item.reminder?.enabled == true) == withReminder)
        }
    }

    @Test func scheduleSheetOnlyMergesChangedFields() throws {
        var source = Item(type: .task, title: "Before", listId: ItemList.inboxId,
                          due: Date(timeIntervalSince1970: 1_800_000_000),
                          recurrence: .init(rrule: "FREQ=WEEKLY;UNTIL=20280101",
                                            excludedDates: ["2027-09-08T09:00:00.000Z"]))
        source.triggers = Triggers(location: LocationTrigger(enabled: true, fire: .arrive))
        let initial = QuickCaptureDraft.pasted(source)
        #expect(initial.repeatPreset == .weekly)
        #expect(initial.endRepeatOn)
        #expect(initial.makeItem().recurrence == source.recurrence)
        var edited = initial
        edited.setAlarmEnabled(true)
        var live = source
        live.title = "Newer title"
        live.body = "The note changed while the schedule sheet was open."
        live.flagged = true
        let withAlarm = try #require(edited.applyingSchedule(to: live, from: initial))
        #expect(withAlarm.triggers?.alarm?.enabled == true)
        #expect(withAlarm.triggers?.location == source.triggers?.location)
        #expect(withAlarm.title == live.title && withAlarm.body == live.body && withAlarm.flagged)
        #expect(withAlarm.recurrence == source.recurrence)
        let saved = QuickCaptureDraft.pasted(withAlarm)
        var silent = saved
        silent.setDateEnabled(false)
        let noDate = try #require(silent.applyingSchedule(to: withAlarm, from: saved))
        #expect(noDate.due == nil && noDate.recurrence == nil && noDate.reminder == nil)
        #expect(noDate.triggers == source.triggers)
        live.type = .event
        #expect(edited.applyingSchedule(to: live, from: initial) == nil)
    }

    @Test func choosingTheLastAllDayDateUsesAnExclusiveEndAndRestoresTheTimedRange() throws {
        let cal = Calendar.current
        let start = try #require(cal.date(from: .init(year: 2026, month: 10, day: 2, hour: 14)))
        let end = start.addingTimeInterval(5400)
        var draft = QuickCaptureDraft.newItem(type: .event, listID: "cars", section: nil,
                                             schedule: .init(start: start, end: end, isAllDay: false))
        draft.setEventAllDay(true)
        #expect(draft.due == cal.startOfDay(for: start))
        #expect(draft.endDate == cal.date(byAdding: .day, value: 1, to: draft.due))
        draft.setEventAllDay(false)
        #expect(draft.due == start)
        #expect(draft.endDate == end)
        draft.setEventAllDay(true)
        let last = try #require(cal.date(byAdding: .day, value: 2, to: draft.due))
        draft.setEventEnd(last)
        #expect(EventDefaults.lastDay(start: draft.due, end: draft.endDate) == last)
        #expect(draft.endDate == cal.date(byAdding: .day, value: 1, to: last))
    }

    @Test func compactScheduleSeparatesDueFromEarlyAlertAndNamesAllDaySpans() throws {
        let cal = Calendar.current
        let now = try #require(cal.date(from: .init(year: 2027, month: 1, day: 7, hour: 7)))
        let start = now.addingTimeInterval(3600)
        let task = Item(type: .task, title: "Call", listId: "inbox", due: start,
                        reminder: .init(enabled: true, early: .init(value: 15, unit: .minute)))
        let summary = try #require(ScheduleSummary(task, now: now))
        #expect(summary.date.hasPrefix("Today"))
        #expect(summary.reminder != nil && summary.reminder != summary.date)
        #expect(summary.additionalReminder != nil)
        #expect(!summary.isPastReminder)
        #expect(ScheduleSummary(task, now: start)?.isPastReminder == true)
        let day = cal.startOfDay(for: start)
        let end = try #require(cal.date(byAdding: .day, value: 2, to: day))
        let event = Item(type: .event, title: "Show", listId: "inbox", due: day, dueAllDay: true, end: end)
        #expect(ScheduleSummary(event, now: now)?.date == "Today – Tomorrow · All day")
    }

    @Test @MainActor func captureStagesOnlyReferencedAttachmentsAndRetriesWithoutDuplicates() async throws {
        let store = try await TestStore.seeded()
        let assets = CaptureAttachmentDraft()
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let contents = Data("A receipt".utf8)
        try contents.write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        var note = Item(type: .note, title: "Weekend trip", listId: ItemList.inboxId)
        let first = try await assets.stage(file: original, label: "Receipt [1]", item: note, lists: store.lists)
        let second = try await assets.stage(file: original, label: "Receipt [2]", item: note, lists: store.lists)
        let kept = try #require(MarkdownMediaReference.references(in: first).first)
        let removed = try #require(MarkdownMediaReference.references(in: second).first)
        #expect(kept.label == "Receipt [1]")
        #expect(!first.contains(assets.root.path))
        #expect((try? await store.attachmentURL(for: kept.path)) == nil)
        let storage = MarkdownStyler()
        storage.stagedAttachments = assets.previews
        let preview = try #require(storage.mediaForDisplay(kept).url)
        #expect(try Data(contentsOf: preview) == contents)

        note.body = first + "\n" + first + "\n`" + second + "`"
        try await assets.importReferenced(in: note, store: store)
        try await assets.importReferenced(in: note, store: store)
        try await store.add(note)
        let saved = try await store.attachmentURL(for: kept.path)
        #expect(try Data(contentsOf: saved) == contents)
        #expect(!saved.path.contains(assets.root.lastPathComponent))
        #expect((try? await store.attachmentURL(for: removed.path)) == nil)
        #expect(store.item(note.id)?.body == note.body)
    }

    @Test @MainActor func cancellingCaptureClearsTransientFilesAndInvalidImagesStayOut() async throws {
        let store = try await TestStore.seeded()
        let item = Item(type: .note, title: "Draft", listId: ItemList.inboxId)
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("test".utf8).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        var assets: CaptureAttachmentDraft? = CaptureAttachmentDraft()
        let root = try #require(assets?.root)
        let markdown = try await assets?.stage(file: original, item: item, lists: store.lists)
        let path = try #require(MarkdownMediaReference.references(in: markdown ?? "").first?.path)
        #expect(FileManager.default.fileExists(atPath: root.path))
        do {
            _ = try await assets?.stage(image: Data("not an image".utf8), item: item, lists: store.lists)
            Issue.record("An invalid image should be rejected.")
        } catch { #expect(error is AttachmentStorageError) }
        #expect(assets?.previews.count == 1)
        assets = nil
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(FileManager.default.fileExists(atPath: original.path))
        #expect((try? await store.attachmentURL(for: path)) == nil)
    }

    @Test func moveRebasesDocumentAndMediaWithoutChangingTextOrCode() throws {
        let work = ItemList(id: "work", name: "Work", icon: "briefcase", color: .blue,
                            createdAt: .now, modifiedAt: .now, position: 0)
        var trips = work
        trips.id = "trips"
        trips.name = "Trips"
        trips.parentId = work.id
        let target = Item(type: .note, title: "Inspection [1]", listId: work.id)
        let lists = [work, trips]
        let origin = Item(type: .note, title: "Trip", listId: work.id)
        let path = DocumentMarkdownIndex.portableDestination(from: origin, to: target, heading: "plans", lists: lists)
        let link = DocumentMarkdownLinkBuilder.markdownLink(label: target.title, destination: path)
        let body = link + "\n[Here](#own)\n![Photo](../Attachments/car.jpg)\n`" + link + "`"
        var note = QuickCaptureDraft(selectedType: .note, notes: body, section: "Cars", listId: work.id)
        note.move(to: trips.id, items: [target], lists: lists, fileNames: [:])
        #expect(note.section == nil)
        #expect(note.notes.contains("../../Attachments/car.jpg"))
        #expect(note.notes.contains("[Here](#own)"))
        #expect(note.notes.hasSuffix("`" + link + "`"))
        let active = try #require(MarkdownInlineLink.links(in: note.notes).first)
        #expect(active.destination == "../" + path)
        #expect(DocumentMarkdownIndex.resolveInternalDestination(
            active.destination, from: note.makeItem(), items: [target], lists: lists)?.itemId == target.id)
        note.selectType(.task)
        note.selectType(.note)
        note.move(to: work.id, items: [target], lists: lists, fileNames: [:])
        #expect(note.notes == body)
    }

    @Test func emailAndParenthesizedURLsMakeCompleteMarkdownLinks() throws {
        for value in ["hello+trip@example.com", "mailto:hello+trip@example.com"] {
            let url = try #require(DocumentMarkdownLinkBuilder.normalizedURL(from: value))
            #expect(url.absoluteString == "mailto:hello+trip@example.com")
        }
        #expect(DocumentMarkdownLinkBuilder.normalizedURL(from: "mailto:not-a-recipient") == nil)
        let url = try #require(DocumentMarkdownLinkBuilder.normalizedURL(from: "example.com/@me/trip_(notes)"))
        let result = DocumentMarkdownLinkBuilder.markdownLink(label: "Trip [1]", url: url)
        let link = try #require(MarkdownInlineLink.links(in: result).first)
        #expect(link.label == "Trip [1]")
        #expect(link.destination.removingPercentEncoding == "https://example.com/@me/trip_(notes)")
        #expect(link.markdownRange.length == result.utf16.count)
    }

    @Test func bodyOnlyAttachmentUsesLabelAndNextKeystrokeStartsOutsideBlock() {
        let media = "![Receipt](../Attachments/car.jpeg)"
        let draft = QuickCaptureDraft(selectedType: .note, notes: media)
        #expect(draft.saveTitle == "Receipt")
        let start = "Trip 🧳"
        for suffix in ["", "\nNext", "Next"] {
            let replacement = DocumentMarkdownLinkBuilder.blockReplacement(
                .init(range: NSRange(location: start.utf16.count, length: 0), selectedText: ""),
                in: start + suffix, markdown: media)
            let prefix = start + "\n" + media + "\n"
            #expect(replacement.body == prefix + (suffix.isEmpty ? "" : "Next"))
            #expect(replacement.caretRange == NSRange(location: prefix.utf16.count, length: 0))
        }
    }
}
