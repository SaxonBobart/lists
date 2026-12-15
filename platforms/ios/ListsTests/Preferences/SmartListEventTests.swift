import Foundation
import Testing
@testable import Lists

/// Event semantics in the smart lists: a passed non-completable event has no
/// failure state. It becomes the past; it does not nag like an overdue task.
struct SmartListEventTests {

    @Test func remindersRequireEnabledPropertyAndRespectVisibility() {
        var item = Item(type: .task, title: "Reminder", listId: "inbox")
        #expect(!SmartList.reminders.matches(item))
        item.reminder = Reminder(enabled: false)
        #expect(!SmartList.reminders.matches(item))
        item.reminder = Reminder(enabled: true)
        #expect(SmartList.reminders.matches(item))
        item.done = true
        #expect(!SmartList.reminders.matches(item))
        #expect(SmartList.reminders.matches(item, includeCompleted: true))
        item.deletedAt = .now
        #expect(!SmartList.reminders.matches(item, includeCompleted: true))
    }

    private let cal = Calendar.current

    private func event(startingDaysAgo days: Int, end: Date? = nil,
                       completable: Bool = false) -> Item {
        Item(type: .event, title: "E", listId: "inbox",
             due: cal.date(byAdding: .day, value: -days, to: .now),
             end: end, completable: completable)
    }

    @Test func todaysEventAppearsInToday() {
        #expect(SmartList.today.matches(event(startingDaysAgo: 0)))
    }

    @Test func yesterdaysEventIsNotOverdueInToday() {
        #expect(!SmartList.today.matches(event(startingDaysAgo: 1)),
                "a passed event does nothing — it must not linger in Today like an overdue task")
    }

    @Test func ongoingMultiDayEventStaysInToday() {
        let ongoing = event(startingDaysAgo: 1, end: cal.date(byAdding: .day, value: 1, to: .now))
        #expect(SmartList.today.matches(ongoing),
                "a span that overlaps today is happening today")
    }

    @Test func eventEndingAtStartOfTodayIsPast() {
        let startOfToday = cal.startOfDay(for: .now)
        let endedAtMidnight = event(startingDaysAgo: 1, end: startOfToday)

        #expect(!SmartList.today.matches(endedAtMidnight))
        #expect(TodaySmartListSections.split([endedAtMidnight]).today.isEmpty)
    }

    @Test func ongoingMultiDayEventRendersInTodaySection() {
        let ongoing = event(startingDaysAgo: 1, end: cal.date(byAdding: .day, value: 1, to: .now))
        let sections = TodaySmartListSections.split([ongoing])

        #expect(sections.overdue.isEmpty)
        #expect(sections.today.map(\.id) == [ongoing.id])
    }

    @Test func completableEventGoesOverdueLikeATask() {
        #expect(SmartList.today.matches(event(startingDaysAgo: 1, completable: true)),
                "an unticked completable event keeps nagging — that's what the checkbox means")
    }

    @Test func completableEventRendersInOverdueSection() {
        let event = event(startingDaysAgo: 1, completable: true)
        let sections = TodaySmartListSections.split([event])

        #expect(sections.overdue.map(\.id) == [event.id])
        #expect(sections.today.isEmpty)
    }

    @Test func completedPastTaskIsNotTodayWhenShowingCompleted() {
        let completed = Item(type: .task, title: "Done", listId: "inbox",
                             done: true, due: cal.date(byAdding: .day, value: -1, to: .now))

        #expect(!SmartList.today.matches(completed, includeCompleted: true))
        #expect(TodaySmartListSections.split([completed]).overdue.isEmpty)
    }

    @Test func completedTaskDueTodayCanShowInTodayWhenCompletedAreShown() {
        let completed = Item(type: .task, title: "Done", listId: "inbox",
                             done: true, due: .now)
        let sections = TodaySmartListSections.split([completed])

        #expect(SmartList.today.matches(completed, includeCompleted: true))
        #expect(sections.today.map(\.id) == [completed.id])
        #expect(sections.overdue.isEmpty)
    }

    @Test func lingeringCompletedPastTaskCanRemainInOverdueBriefly() {
        let completed = Item(type: .task, title: "Done", listId: "inbox",
                             done: true, due: cal.date(byAdding: .day, value: -1, to: .now))
        let sections = TodaySmartListSections.split([completed], lingering: [completed.id])

        #expect(sections.overdue.map(\.id) == [completed.id])
        #expect(sections.today.isEmpty)
    }

    @Test func futureEventIsScheduled() {
        let future = Item(type: .event, title: "E", listId: "inbox",
                          due: cal.date(byAdding: .day, value: 3, to: .now))
        #expect(SmartList.scheduled.matches(future))
    }

    @Test func legacyCalendarIdentifierMigratesToScheduled() {
        #expect(SmartList.persistedValue("calendar") == .scheduled)
    }

    @Test func passedEventIsNeverInCompleted() {
        #expect(!SmartList.completed.matches(event(startingDaysAgo: 2)),
                "past is not the same thing as completed")
    }

    @MainActor
    @Test func storeQueryHidesRolledOffPastEventsByDefault() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartListEvents-\(UUID().uuidString)")
        let store = ItemStore(store: FileStore(root: root))
        try await store.bootstrap()
        let past = event(startingDaysAgo: 2)
        try await store.add(past)

        #expect(!store.items(for: .all).contains { $0.id == past.id })
        #expect(store.items(for: .all, showPastEvents: true).contains { $0.id == past.id })
    }

    @Test @MainActor func todayOnlyNamesSectionsWhenTheyDistinguishOverdueFromToday() {
        let today = event(startingDaysAgo: 0)
        let overdue = event(startingDaysAgo: 1, completable: true)
        let sections = TodaySmartListSections.split([today, overdue])
        let single = TodayView.groups(for: sections, showingOverdue: false)
        #expect(single.map(\.rows) == [[.item(id: today.id, indent: 0)]])
        let groups = TodayView.groups(for: sections, showingOverdue: true)
        #expect(groups.map(\.rows) == [
            [.sectionTitle(id: "today.overdue", text: "Overdue", isOverdue: true), .item(id: overdue.id, indent: 0)],
            [.sectionTitle(id: "today.today", text: "Today", isOverdue: false), .item(id: today.id, indent: 0)]
        ])
    }

    @Test @MainActor func todayShowsTimesWithoutRepeatingTheDay() throws {
        let today = cal.startOfDay(for: .now)
        let time = try #require(cal.date(bySettingHour: 11, minute: 15, second: 0, of: today))
        var task = Item(type: .task, title: "Inspect", listId: "cars", due: time)
        task.dueAllDay = true
        #expect(ItemFactChips.dateString(for: task, inToday: true, now: today) == nil)
        #expect(ItemFactChips.dateString(for: task, now: today) == "Today")
        #expect(ItemFactChips.alertTime(for: task, now: today) == nil)
        task.reminder = Reminder(enabled: true)
        let fire = try #require(NotificationScheduler.effectiveFireDate(for: task))
        #expect(ItemFactChips.alertTime(for: task, now: today) == fire.formatted(date: .omitted, time: .shortened))
        task.dueAllDay = false
        #expect(ItemFactChips.dateString(for: task, inToday: true, now: today) == time.formatted(date: .omitted, time: .shortened))
        #expect(ItemFactChips.alertTime(for: task, now: today) == nil)
        task.due = cal.date(byAdding: .day, value: -1, to: today)
        task.dueAllDay = true
        #expect(ItemFactChips.dateString(for: task, inToday: true, now: today) == "Yesterday")
    }

    @Test @MainActor func passedAlertDoesNotImplyDeliveryOrRepeatTheDueTime() throws {
        let due = try #require(cal.date(bySettingHour: 10, minute: 15, second: 0, of: .now))
        var item = Item(type: .task, title: "Book", listId: "inbox", due: due,
                        dueAllDay: false, reminder: .init(enabled: true))
        let upcoming = ItemFactChips.todayReminder(for: item, now: due.addingTimeInterval(-1))
        #expect(!upcoming.passed && upcoming.text == nil)
        let passed = ItemFactChips.todayReminder(for: item, now: due)
        #expect(passed.passed && passed.text == "Reminder passed")
        item.reminder?.early = .init(value: 15, unit: .minute)
        let earlier = due.addingTimeInterval(-900).formatted(date: .omitted, time: .shortened)
        #expect(ItemFactChips.todayReminder(for: item, now: due).text == "Reminder passed · \(earlier)")
        let later = due.addingTimeInterval(600)
        let laterTime = later.formatted(date: .omitted, time: .shortened)
        let snooze = Reminder.Snooze(item: item, until: later)
        item.reminder?.snooze = snooze
        #expect(ItemFactChips.todayReminder(for: item, now: due).text == "Snoozed until \(laterTime)")
        #expect(ItemFactChips.todayReminder(for: item, now: later).text == "Reminder passed · \(laterTime)")
        item.done = true
        #expect(!ItemFactChips.todayReminder(for: item, now: later).passed)
    }

    @Test @MainActor func eventRowsDescribeTheLastIncludedDayAndKeepOvernightTimes() throws {
        let today = cal.startOfDay(for: .now)
        let next = try #require(cal.date(byAdding: .day, value: 1, to: today))
        var item = Item(type: .event, title: "Inspection", listId: "cars", due: today, end: next)
        item.dueAllDay = true
        #expect(ItemFactChips.dateString(for: item, inToday: true, now: today) == "All day")
        #expect(ItemFactChips.endString(for: item, now: today) == nil)
        item.end = EventDefaults.exclusiveEnd(through: next)
        #expect(ItemFactChips.endString(for: item, now: today) == "Tomorrow")
        item.dueAllDay = false
        item.end = next
        #expect(ItemFactChips.endString(for: item, now: today) == "Tomorrow, \(next.formatted(date: .omitted, time: .shortened))")
    }
}
