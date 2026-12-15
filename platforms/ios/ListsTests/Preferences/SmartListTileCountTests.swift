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

    @Test func noteDatesFollowCivilDaysAndNeverCountHeadings() throws {
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let anchor = try #require(clock.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 15)))
        let notes = try [0, -1, -2, -7, -8, -30, -31].map { offset in
            let stamp = try #require(clock.date(byAdding: .day, value: offset, to: anchor))
            return Item(type: .note, title: "\(offset)", listId: list.id, createdAt: stamp, modifiedAt: anchor)
        }
        func sections(_ sort: ListViewPreferences.SortMode, _ direction: ListViewPreferences.SortDirection) -> [SmartListGroup] {
            NotesOverview.groups(notes: notes, lists: [list], query: " ", sort: sort,
                                 direction: direction, now: anchor, calendar: clock)
        }
        let groups = sections(.created, .descending)
        #expect(groups.count == 5)
        #expect(groups.map { $0.rows.count } == [2, 2, 3, 3, 2])
        #expect(groups[1].rows.last == .item(id: notes[1].id, indent: 0))
        #expect(NotesOverview.total(groups) == notes.count)
        #expect(sections(.modified, .descending).count == 1)
        #expect(sections(.alphabetical, .ascending).first?.rows.count == notes.count)
        #expect(sections(.created, .ascending).first?.rows.last == .item(id: notes.last!.id, indent: 0))
    }

    @Test func noteSearchPrefersTitlesAndFindsTagsAndReadableProperties() {
        let exact = Item(type: .note, title: "Café", listId: list.id)
        var details = Item(type: .note, title: "Choices", listId: list.id)
        details.customProperties = [ItemCustomProperty(name: "Meeting place", value: "Cafe")]
        let tagged = Item(type: .note, title: "Brunch", listId: list.id, tags: ["cafe"])
        let body = Item(type: .note, title: "Ideas", body: "Try the café", listId: list.id)
        let records = [details, tagged, body, exact]
        let results = NotesOverview.groups(notes: records, lists: [list], query: "cafe",
                                           sort: .alphabetical, direction: .ascending)
        #expect(NotesOverview.total(results) == 4)
        #expect(results.first?.rows.first == .item(id: exact.id, indent: 0))
        #expect(NotesOverview.groups(notes: records, lists: [list], query: "breakfast",
                                    sort: .created, direction: .descending).isEmpty)
    }

    @Test func matchesShowReadableContextEvenPastTheFirstParagraph() {
        var note = Item(type: .note, title: "Compare", listId: list.id, tags: ["café"])
        note.customProperties = [.init(name: "Colour", value: "Teal")]
        note.body = String(repeating: "🚙", count: 990) + "Garage\n| Name | Year |\n|---|---|\n| **Corolla** | 2019 |"
        func result(_ query: String) -> String? {
            NotesOverview.matchedExcerpt(in: note, plainText: note.plainTextBody, query: query, list: list)
        }
        #expect(result("corolla") == "Corolla · 2019")
        #expect(result(" cafe ") == "#café")
        #expect(result("teal") == "Colour · Teal")
        #expect(result("garage") == "…" + String(repeating: "🚙", count: 18) + "Garage")
        #expect(result("compare") == nil)
        #expect(result("") == nil)
    }

    @Test func noteExcerptsReadTableCellsAndSkipADuplicateTitle() {
        let header = "| Model | Year | Location |"
        #expect(NotesOverview.excerpt(title: "Compare cars", plainText: header) == "Model · Year · Location")
        #expect(NotesOverview.excerpt(title: "Lunch", plainText: "Lunch\nCheck the menu\nCall Mia") == "Check the menu · Call Mia")
        #expect(NotesOverview.excerpt(title: "A", plainText: "abc | xyz").contains("|"))
        #expect(NotesOverview.excerpt(title: "Page", plainText: String(repeating: "A", count: 3000)).count == 160)
    }
}
