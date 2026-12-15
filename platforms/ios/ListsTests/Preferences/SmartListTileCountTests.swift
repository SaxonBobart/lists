import Foundation
import Testing
@testable import Lists

struct SmartListTileCountTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var now: Date {
        DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: 2026,
            month: 6,
            day: 23,
            hour: 12
        ).date!
    }

    private var list: ItemList {
        ItemList(
            id: "work",
            name: "Work",
            icon: "folder",
            color: .blue,
            createdAt: now,
            modifiedAt: now,
            position: 0
        )
    }

    @Test func todayTileCountRespectsHiddenOverduePreference() {
        let today = Item(type: .task, title: "Today", listId: list.id, due: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!
        let overdue = Item(
            type: .task,
            title: "Overdue",
            listId: list.id,
            due: calendar.date(byAdding: .hour, value: 9, to: yesterday)
        )

        #expect(SmartListTileCount.count(
            for: .today,
            lists: [list],
            items: [today, overdue],
            showOverdue: true,
            now: now,
            calendar: calendar
        ) == 2)
        #expect(SmartListTileCount.count(
            for: .today,
            lists: [list],
            items: [today, overdue],
            showOverdue: false,
            now: now,
            calendar: calendar
        ) == 1)
    }

    @Test func scheduledTileCountUsesScheduledSectionVisibility() {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!
        let future = Item(
            type: .task,
            title: "Future",
            listId: list.id,
            due: calendar.date(byAdding: .hour, value: 9, to: tomorrow)
        )
        let overdue = Item(
            type: .task,
            title: "Overdue",
            listId: list.id,
            due: calendar.date(byAdding: .hour, value: 9, to: yesterday)
        )
        let completed = Item(
            type: .task,
            title: "Done",
            listId: list.id,
            done: true,
            due: calendar.date(byAdding: .hour, value: 10, to: tomorrow)
        )
        let pastEvent = Item(
            type: .event,
            title: "Past event",
            listId: list.id,
            due: calendar.date(byAdding: .hour, value: 8, to: yesterday),
            end: calendar.date(byAdding: .hour, value: 9, to: yesterday)
        )

        #expect(SmartListTileCount.count(
            for: .scheduled,
            lists: [list],
            items: [future, overdue, completed, pastEvent],
            showCompleted: false,
            showOverdue: false,
            showPastEvents: false,
            now: now,
            calendar: calendar
        ) == 1)
        #expect(SmartListTileCount.count(
            for: .scheduled,
            lists: [list],
            items: [future, overdue, completed, pastEvent],
            showCompleted: true,
            showOverdue: true,
            showPastEvents: true,
            now: now,
            calendar: calendar
        ) == 4)
        #expect(SmartListTileCount.count(
            for: .scheduled,
            lists: [list],
            items: [future, overdue, completed, pastEvent],
            showCompleted: true,
            showOverdue: true,
            showPastEvents: true,
            now: now,
            calendar: calendar
        ) == 4)
    }

    @Test func allTileCountUsesRenderedHierarchyRows() {
        let parent = Item(type: .task, title: "Parent", listId: list.id)
        let child = Item(type: .task, title: "Child", listId: list.id, parentId: parent.id)
        let doneChild = Item(type: .task, title: "Done child", listId: list.id, parentId: parent.id, done: true)

        #expect(SmartListTileCount.count(
            for: .all,
            lists: [list],
            items: [parent, child, doneChild],
            showCompleted: false,
            now: now,
            calendar: calendar
        ) == 2)
        #expect(SmartListTileCount.count(
            for: .all,
            lists: [list],
            items: [parent, child, doneChild],
            showCompleted: true,
            now: now,
            calendar: calendar
        ) == 3)
    }

    @Test func completedTileCountsGenuineRecurringCompletionsNotMisses() {
        let completedAt = calendar.date(byAdding: .day, value: -2, to: now)!
        let recurring = Item(
            type: .task,
            title: "Recurring",
            listId: list.id,
            due: calendar.date(byAdding: .day, value: 1, to: now),
            recurrence: Recurrence(rrule: "FREQ=DAILY"),
            recurrenceOccurrences: [
                RecurrenceOccurrence(
                    scheduledAt: completedAt,
                    status: .completed,
                    completedAt: completedAt.addingTimeInterval(600)
                ),
                RecurrenceOccurrence(
                    scheduledAt: calendar.date(byAdding: .day, value: -1, to: now)!,
                    status: .missed
                ),
                RecurrenceOccurrence(
                    scheduledAt: calendar.date(byAdding: .day, value: 1, to: now)!,
                    status: .open
                )
            ]
        )
        let ordinary = Item(
            type: .task,
            title: "Ordinary",
            listId: list.id,
            done: true,
            completedAt: now
        )

        #expect(SmartList.completed.matches(recurring, now: now, calendar: calendar))
        #expect(SmartListTileCount.count(
            for: .completed,
            lists: [list],
            items: [recurring, ordinary],
            now: now,
            calendar: calendar
        ) == 2)
    }

    @Test func notesIncludeChildrenAcrossListsAndFollowTheOriginalWhenConverted() {
        let task = Item(type: .task, title: "Message", body: "A long description", listId: list.id)
        var child = Item(type: .note, title: "Draft", listId: list.id, parentId: task.id)
        var page = Item(type: .note, title: "Reading", listId: ItemList.inboxId)
        var removed = Item(type: .note, title: "Gone", listId: list.id)
        let event = Item(type: .event, title: "Meet", listId: list.id, due: now, end: now.addingTimeInterval(900))
        page.modifiedAt = now
        child.modifiedAt = now.addingTimeInterval(1)
        removed.deletedAt = now
        let source = [task, page, child, removed, event]
        let visible = source.filter { SmartList.notes.matches($0) }.sortedBy(.modified, direction: .descending)
        #expect(visible.map(\.id) == [child.id, page.id])
        #expect(SmartListTileCount.count(for: .notes, lists: [list, .makeInbox()], items: source) == 2)
        child.type = .task
        #expect(!SmartList.notes.matches(child, includeCompleted: true))
    }
}
