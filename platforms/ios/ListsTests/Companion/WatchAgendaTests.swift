import Foundation
import Testing
@testable import Lists

struct WatchAgendaTests {
    @Test func sameDayRulesOvernightEventsAndOverdueRespectThePhoneCalendar() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Australia/Brisbane"))
        let now = try #require(calendar.date(from: .init(year: 2026, month: 8, day: 3, hour: 8)))
        let midnight = calendar.startOfDay(for: now)
        let yesterday = midnight.addingTimeInterval(-3_600)
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: midnight))
        let inbox = ItemList.makeInbox()
        var hidden = ItemList.makeInbox()
        hidden.id = "gone"
        hidden.deletedAt = now
        let first = Item(type: .task, title: "Lunch", body: "private notes", listId: inbox.id,
                         tags: ["private-tag"], due: now, flagged: true, reminder: .init(enabled: true))
        let carry = Item(type: .event, title: "In transit", listId: inbox.id, due: yesterday, end: now)
        let overdue = Item(type: .task, title: "Charge", listId: inbox.id, due: yesterday,
                           recurrence: .init(rrule: "FREQ=DAILY"))
        let later = Item(type: .event, title: "Pick up", listId: inbox.id, due: tomorrow,
                         end: tomorrow.addingTimeInterval(3_600), completable: true)
        let undated = Item(type: .task, title: "Backpack", listId: inbox.id)
        let ignored = [
            Item(type: .event, title: "Ended", listId: inbox.id, due: yesterday, end: midnight),
            Item(type: .task, title: "Done", listId: inbox.id, done: true, due: now),
            Item(type: .task, title: "Deleted", listId: inbox.id, due: now, deletedAt: now),
            Item(type: .task, title: "Hidden", listId: hidden.id, due: now),
            Item(type: .note, title: "My journal", listId: inbox.id)
        ]
        let agenda = try await WatchAgendaBuilder.make(items: [first, carry, overdue, later, undated] + ignored,
            lists: [inbox, hidden], defaultListID: inbox.id, now: now, calendar: calendar)
        #expect(agenda.groups.map(\.id) == [.today, .overdue, .next, .tasks])
        #expect(agenda.groups.map { $0.rows.map(\.id) } == [[carry.id, first.id], [overdue.id], [later.id], [undated.id]])
        #expect(agenda.row(carry.id)?.revision == nil)
        #expect(agenda.row(first.id)?.alert == true)
        #expect(agenda.row(first.id)?.flagged == true)
        #expect(agenda.row(overdue.id)?.repeats == true)
        #expect(agenda.row(later.id)?.revision != nil)
        let raw = try WatchMessage.agenda(agenda).encoded()
        for secret in ["private notes", "private-tag", "My journal", "Hidden"] {
            #expect(raw.range(of: Data(secret.utf8)) == nil)
        }
        #expect(try WatchMessage.decode(raw) == .agenda(agenda))
    }

    @Test func fullAgendaHasABoundedWireSizeAndCountsAllOmittedItems() async throws {
        var list = ItemList.makeInbox()
        let long = String(repeating: "旅🎒", count: 130)
        list.name = long
        let now = Date.now
        var items: [Item] = []
        for day: Int? in [0, -1, 1, nil] {
            let due = day.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }
            for n in 1...21 {
                items.append(Item(type: .task, title: "\(n) " + long, listId: list.id, due: due))
            }
        }
        let agenda = try await WatchAgendaBuilder.make(items: items, lists: [list], defaultListID: list.id, now: now)
        #expect(agenda.groups.map(\.omitted) == [5, 11, 13, 13])
        #expect(agenda.groups.allSatisfy { $0.rows.allSatisfy { $0.title.hasSuffix("…") && $0.title.utf8.count <= 240 } })
        let bytes = try WatchMessage.agenda(agenda).encoded()
        #expect(bytes.count <= WatchMessage.maxBytes)
        #expect(try WatchMessage.decode(bytes) == .agenda(agenda))
    }

    @Test func rejectsConfusedOversizeAndUnknownPackets() throws {
        let id = UUID()
        let now = Date.now
        let invalid: [WatchCommand.Action] = [
            .task("   "), .note("oops\0"), .note(String(repeating: "a", count: WatchCommand.textLimit + 1)),
            .reminder("Late", at: .distantFuture), .event("Event", start: now, end: now),
            .complete(UUID(), revision: "x"), .complete(id, revision: Data(count: 32).base64EncodedString())
        ]
        for action in invalid {
            let command = WatchCommand(id: id, action: action)
            #expect(!command.isValid)
            #expect(throws: WatchMessage.Failure.self) { try WatchMessage.command(command).encoded() }
        }
        let future = try PropertyListSerialization.data(fromPropertyList: [
            "version": 2, "message": ["refresh": [String: String]()]
        ] as [String: Any], format: .binary, options: 0)
        #expect(throws: WatchMessage.Failure.self) { try WatchMessage.decode(future) }
        #expect(throws: WatchMessage.Failure.self) { try WatchMessage.decode(Data(count: WatchMessage.maxBytes + 1)) }
        #expect(throws: (any Error).self) { try WatchMessage.decode(Data()) }
        #expect(try WatchMessage.decode(WatchMessage.refresh.encoded()) == .refresh)
    }
}
