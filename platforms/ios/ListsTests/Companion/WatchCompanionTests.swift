import Foundation
import Testing
@testable import Lists

@MainActor @Suite(.serialized) struct WatchCompanionTests {
    private actor Scheduler: NotificationScheduling {
        var pending: [UUID: Item] = [:]
        let accept: Bool
        init(accept: Bool) { self.accept = accept }
        func schedule(_ item: Item) {
            if accept && item.reminder?.enabled == true { pending[item.id] = item }
            else { pending.removeValue(forKey: item.id) }
        }
        func cancel(_ id: UUID) { pending.removeValue(forKey: id) }
        func hasCurrentRequest(for item: Item) async -> Bool { pending[item.id] == item }
    }

    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Watch-\(UUID())")
        var libraryURL: URL { root.appendingPathComponent("Library") }
        var journalURL: URL { root.appendingPathComponent("Journal/Receipts.plist") }
        let scheduler: Scheduler
        let library: ListsLibrary

        init(accept: Bool = true) async throws {
            scheduler = Scheduler(accept: accept)
            let files = FileStore(root: root.appendingPathComponent("Library"))
            try await files.ensureRoot()
            try await files.writeList(.makeInbox())
            library = ListsLibrary(store: ItemStore(store: files, scheduler: scheduler))
        }

        func handler(_ delivery: NotificationDeliveryStatus = .enabled,
                     using cold: ListsLibrary? = nil, journal: URL? = nil) -> WatchCommandHandler {
            let source = cold ?? library
            let capture = ShortcutLibrary(library: source, deliveryStatus: { delivery })
            return WatchCommandHandler(library: source, captures: capture, journalURL: journal ?? journalURL)
        }

        func coldStart() -> ListsLibrary {
            ListsLibrary(store: ItemStore(store: FileStore(root: libraryURL), scheduler: scheduler))
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func twoTransportsAndAColdStartSaveOnlyOnceEvenAfterPermanentDeletion() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let phone = fixture.handler()
        let command = WatchCommand(action: .note("Leave the car\n\n- [ ] Take the ferry ⛴️"))
        let wire = try WatchMessage.command(command).encoded()
        guard case .command(let decoded) = try WatchMessage.decode(wire) else {
            Issue.record("Expected a command"); return
        }
        async let immediate = phone.handle(command)
        async let background = phone.handle(decoded)
        let receipts = await [immediate, background]
        #expect(receipts.map(\.result) == [.saved, .saved])
        #expect(try WatchMessage.decode(WatchMessage.receipt(receipts[0]).encoded()) == .receipt(receipts[0]))
        let store = fixture.library.store
        let item = try #require(store.item(command.id))
        #expect(item.title == "Leave the car" && item.body == command.action.captureText)
        #expect(store.items.count == 1 && item.type == .note)
        let data = try Data(contentsOf: fixture.journalURL)
        #expect(data.range(of: Data("Leave the car".utf8)) == nil)
        try await store.softDelete(item.id)
        try await store.delete(item.id)
        #expect(store.item(item.id) == nil)
        let restarted = fixture.coldStart()
        let again = fixture.handler(using: restarted)
        #expect(await again.handle(decoded).result == .saved)
        try await restarted.prepare()
        #expect(restarted.store.items.isEmpty)
        let collision = WatchCommand(id: command.id, action: .task("Unrelated"))
        #expect(await again.handle(collision).result == .checkPhone)
        #expect(restarted.store.items.isEmpty)
    }

    @Test func taskEventAndReminderUseThePhoneWriterAndScheduler() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        let phone = fixture.handler()
        let due = Date.now.addingTimeInterval(3_600)
        let end = due.addingTimeInterval(1_800)
        let task = WatchCommand(action: .task("Check the invoice"))
        let event = WatchCommand(action: .event("Lunch", start: due, end: end))
        let alert = WatchCommand(action: .reminder("Train", at: due))
        #expect(await phone.handle(task).result == .saved)
        #expect(await phone.handle(event).result == .saved)
        #expect(await phone.handle(alert).result == .scheduled)
        #expect(await phone.handle(alert).result == .scheduled)
        let store = fixture.library.store
        #expect(store.items.count == 3)
        #expect(store.item(task.id)?.due == nil && store.item(task.id)?.type == .task)
        #expect(store.item(event.id)?.type == .event && store.item(event.id)?.end == end)
        #expect(store.item(alert.id)?.reminder?.enabled == true)
        let scheduled = await fixture.scheduler.pending
        #expect(scheduled.count == 1 && scheduled[alert.id]?.due == due)
        let reopened = fixture.coldStart()
        try await reopened.prepare()
        #expect(Set(reopened.store.items.map(\.id)) == [task.id, event.id, alert.id])
    }

    @Test func alertOutcomesNeverSilentlyFallBackToASilentTask() async throws {
        let time = Date.now.addingTimeInterval(600)
        for (status, accept, expected): (NotificationDeliveryStatus, Bool, WatchReceipt.Result) in [
            (.denied, false, .notificationsOff), (.notDetermined, false, .notificationsOff),
            (.quiet, true, .quiet), (.summarized, true, .summarized), (.enabled, false, .unconfirmed)
        ] {
            let fixture = try await Fixture(accept: accept)
            defer { fixture.remove() }
            let command = WatchCommand(action: .reminder("Check", at: time))
            let phone = fixture.handler(status)
            #expect(await phone.handle(command).result == expected)
            #expect(fixture.library.store.items.count == (expected.succeeded ? 1 : 0))
            let expired = WatchCommand(action: .reminder("Already over", at: .now.addingTimeInterval(-20)))
            #expect(await phone.handle(expired).result == .expired)
            #expect(fixture.library.store.item(expired.id) == nil)
        }
    }

    @Test func aDelayedCompletionCannotTickTheNextRepeatOrToggleBack() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        try await fixture.library.prepare()
        let store = fixture.library.store
        let item = Item(type: .task, title: "Water basil", body: "Leave in shade.\n", listId: ItemList.inboxId,
                        due: .now, recurrence: .init(rrule: "FREQ=DAILY"))
        try await store.add(item)
        let agenda = try await WatchAgendaBuilder.make(items: store.items, lists: store.lists, defaultListID: nil)
        let revision = try #require(agenda.row(item.id)?.revision)
        let action = WatchCommand.Action.complete(item.id, revision: revision)
        let first = WatchCommand(action: action)
        let delayed = WatchCommand(action: action)
        let phone = fixture.handler()
        async let a = phone.handle(first)
        async let b = phone.handle(delayed)
        let results = await [a, b]
        #expect(results.filter { $0.result == .completed }.count == 1)
        #expect(results.filter { $0.result == .changed }.count == 1)
        let winner = try #require(results.first { $0.result == .completed })
        let duplicate = winner.id == first.id ? first : delayed
        let newLibrary = fixture.coldStart()
        let restarted = fixture.handler(using: newLibrary)
        #expect(await restarted.handle(duplicate).result == .completed)
        #expect(await restarted.handle(.init(action: action)).result == .changed)
        let live = try #require(newLibrary.store.item(item.id))
        #expect(!live.done && live.body == item.body)
        #expect(live.recurrenceOccurrences.filter { $0.status == .completed }.count == 1)
        #expect((live.due ?? .distantPast) > (item.due ?? .distantFuture))
    }

    @Test func changedTextNonCompletableEventsAndDeletedTasksRejectOldActions() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        try await fixture.library.prepare()
        let store = fixture.library.store
        let phone = fixture.handler()
        for type: Item.ItemType in [.event, .task, .note] {
            let item = Item(type: type, title: "Pick up", listId: ItemList.inboxId, due: .now)
            try await store.add(item)
            var current = try #require(store.item(item.id))
            let digest = try FrontmatterCodec.revision(FrontmatterCodec.encode(current))
            let action = WatchCommand.Action.complete(item.id, revision: digest)
            if type == .task {
                current.body = "Important change"
                try await store.update(current)
            }
            #expect(await phone.handle(.init(action: action)).result == .changed)
            #expect(store.item(item.id)?.done == false)
            try await store.softDelete(item.id)
            #expect(await phone.handle(.init(action: action)).result == .changed)
        }
    }

    @Test func brokenReceiptStoreAndUntrustedDatesFailBeforeAnyMutation() async throws {
        let fixture = try await Fixture()
        defer { fixture.remove() }
        try Data("Damaged".utf8).write(to: fixture.root.appendingPathComponent("Journal"))
        let phone = fixture.handler()
        let now = Date.now
        #expect(await phone.handle(.init(action: .task("Wait"))).result == .retry)
        #expect(await phone.handle(.init(action: .task(""))).result == .invalid)
        for date in [now.addingTimeInterval(-31 * 86_400), now.addingTimeInterval(450)] {
            #expect(await phone.handle(.init(created: date, action: .task("Unexpected")), now: now).result == .checkPhone)
        }
        #expect(fixture.library.store.items.isEmpty)
        #expect(!fixture.library.store.isLoaded)
    }
}
