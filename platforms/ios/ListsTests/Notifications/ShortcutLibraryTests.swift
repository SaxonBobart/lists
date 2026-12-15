import AppIntents
import Foundation
import Testing
@testable import Lists

@Suite(.serialized) @MainActor
struct ShortcutLibraryTests {
    private actor Scheduler: NotificationScheduling {
        var requests: [UUID: Item] = [:]
        let acceptsAlerts: Bool

        init(acceptsAlerts: Bool) { self.acceptsAlerts = acceptsAlerts }

        func schedule(_ item: Item) {
            if acceptsAlerts && item.reminder?.enabled == true { requests[item.id] = item }
            else { requests.removeValue(forKey: item.id) }
        }

        func cancel(_ id: UUID) { requests.removeValue(forKey: id) }
        func hasCurrentRequest(for item: Item) async -> Bool { requests[item.id] == item }
    }

    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Shortcuts-\(UUID())")
        let suite = "Shortcuts-\(UUID())"
        let defaults: UserDefaults
        let library: ListsLibrary
        let actions: ShortcutLibrary
        let scheduler: Scheduler
        let work = ItemList(id: "work", name: "Work", icon: "bag", color: .blue, createdAt: .now, modifiedAt: .now, position: 1)
        let trips = ItemList(id: "travel", name: "Travel", icon: "bag", color: .red, createdAt: .now, modifiedAt: .now, position: 2)

        init(delivery: NotificationDeliveryStatus = .enabled, acceptsAlerts: Bool = true) async throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            let files = FileStore(root: root)
            try await files.ensureRoot()
            try await files.writeList(.makeInbox())
            try await files.writeList(work)
            try await files.writeList(trips)
            var child = ItemList(id: "travel-work", name: "Work", icon: "calendar", color: .amber,
                                 createdAt: .now, modifiedAt: .now, position: 0)
            child.parentId = trips.id
            try await files.writeList(child)
            scheduler = Scheduler(acceptsAlerts: acceptsAlerts)
            library = ListsLibrary(store: ItemStore(store: files, scheduler: scheduler))
            actions = ShortcutLibrary(library: library, preferences: { [defaults] in AutoListPreferences(defaults: defaults) },
                                      deliveryStatus: { delivery })
        }

        func finish() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    // Direct invocation bypasses the system's dependency resolution step.
    // Supply the isolated library explicitly before reading any wrapper.
    @Test func allFourIntentHandlersSaveThroughOneColdLibraryAndSurviveRelaunch() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let store = fixture.library.store
        #expect(!store.isLoaded)
        let note = SaveNoteIntent(library: fixture.actions)
        note.text = "Meeting notes 🪴\n\n## Next\n- [ ] Check the invoice\n"
        let noteResult = try await note.perform()
        let storedNote = try #require(store.items.first)
        #expect(storedNote.title == "Meeting notes 🪴" && storedNote.type == .note)
        #expect(storedNote.listId == ItemList.inboxId && storedNote.body == note.text)
        #expect(storedNote.due == nil && storedNote.reminder == nil)

        AutoListPreferences(defaults: fixture.defaults).defaultCaptureListId = fixture.work.id
        let task = AddTaskIntent(library: fixture.actions)
        task.task = "Book an inspection\n  Call first."
        task.notes = "Notes from the call"
        task.due = Date.now.addingTimeInterval(8_000)
        let taskResult = try await task.perform()
        let storedTask = try #require(store.items.first { $0.title == "Book an inspection" })
        #expect(storedTask.listId == fixture.work.id && storedTask.due == task.due)
        #expect(storedTask.reminder == nil && storedTask.body == "  Call first.\nNotes from the call")

        let selection = DestinationListQuery(library: fixture.actions)
        let workLists = try await selection.entities(matching: "work")
        #expect(workLists.map(\.id) == ["work", "travel-work"])
        let nested = try #require(workLists.last)
        #expect(nested.path == "Travel")
        let alert = AddReminderIntent(library: fixture.actions)
        alert.reminder = "Check in"
        alert.time = Date.now.addingTimeInterval(3_600)
        alert.list = nested
        let alertResult = try await alert.perform()
        let storedReminder = try #require(store.items.first { $0.title == alert.reminder })
        #expect(storedReminder.listId == nested.id && storedReminder.reminder?.enabled == true)
        #expect(storedReminder.due == alert.time)
        let pending = await fixture.scheduler.requests
        #expect(pending.count == 1 && pending[storedReminder.id] == storedReminder)

        let event = AddEventIntent(library: fixture.actions)
        event.event = "Conference"
        event.start = Date.now.addingTimeInterval(3_600)
        event.end = event.start.addingTimeInterval(48 * 3_600)
        event.notes = "## Hotel\nTravel notes"
        let eventResult = try await event.perform()
        let storedEvent = try #require(store.items.first { $0.title == event.event })
        #expect(storedEvent.type == .event && storedEvent.due == event.start && storedEvent.end == event.end)
        #expect(storedEvent.reminder == nil && storedEvent.body == event.notes)
        #expect(store.items.count == 4)
        #expect(noteResult.value == DocumentMarkdownIndex.internalLinkURL(for: storedNote.id))
        #expect(taskResult.value == DocumentMarkdownIndex.internalLinkURL(for: storedTask.id))
        #expect(alertResult.value == DocumentMarkdownIndex.internalLinkURL(for: storedReminder.id))
        #expect(eventResult.value == DocumentMarkdownIndex.internalLinkURL(for: storedEvent.id))
        #expect(fixture.library.openings.pending == nil)

        let restored = ItemStore(store: FileStore(root: fixture.root), scheduler: fixture.scheduler)
        try await restored.bootstrap()
        #expect(Set(restored.items.map(\.id)) == Set(store.items.map(\.id)))
        for original in store.items {
            let item = try #require(restored.item(original.id))
            let before = try FrontmatterCodec.encode(original)
            let after = try FrontmatterCodec.encode(item)
            #expect(before == after)
        }
    }

    @Test func foregroundShortcutsNavigateWithoutMakingExampleItems() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let openings = fixture.library.openings
        _ = try await ShowTodayIntent(library: fixture.actions).perform()
        #expect(openings.pending?.destination == .page(.today))
        _ = try await ShowCalendarIntent(library: fixture.actions).perform()
        #expect(openings.pending?.destination == .page(.calendar))
        #expect(fixture.library.store.items.isEmpty)
        #expect(fixture.library.store.isLoaded)
    }

    @Test func allDayShortcutTreatsTheLastDayAsInclusive() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let calendar = Calendar.current
        let event = AddEventIntent(library: fixture.actions)
        event.event = "Weekend"
        event.allDay = true
        event.start = Date.now.addingTimeInterval(4_300)
        let last = try #require(calendar.date(byAdding: .day, value: 2, to: event.start))
        event.end = last
        let result = try await event.perform()
        let stored = try #require(fixture.library.store.items.first)
        #expect(stored.dueAllDay)
        #expect(stored.due == calendar.startOfDay(for: event.start))
        #expect(stored.end == EventDefaults.exclusiveEnd(through: last))
        #expect(result.value == DocumentMarkdownIndex.internalLinkURL(for: stored.id))

        event.end = calendar.date(byAdding: .day, value: -1, to: event.start)
        await #expect(throws: ShortcutLibrary.Failure.endedBeforeStart) {
            _ = try await event.perform()
        }
        #expect(fixture.library.store.items.count == 1)
    }

    @Test func invalidOrUnavailableDestinationsNeverFallThroughToInbox() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let query = DestinationListQuery(library: fixture.actions)
        let actions = fixture.actions
        let original = try await query.entities(for: ["missing", "travel-work", "inbox"])
        #expect(original.map(\.id) == ["travel-work", ItemList.inboxId])
        let first = try #require(original.first)
        var list = try #require(fixture.library.store.lists.first { $0.id == first.id })
        list.name = "Travel arrangements"
        try await fixture.library.store.updateList(list)
        let renamed = try await query.entities(for: [first.id])
        #expect(renamed.first?.name == list.name)
        let written = try await actions.save(.init(kind: .note, title: "Plan", listID: first.id))
        #expect(written.destination == list.name)
        try await fixture.library.store.softDeleteList(list.id)
        let available = try await query.suggestedEntities()
        #expect(!available.contains { $0.id == first.id })
        await #expect(throws: ShortcutLibrary.Failure.noDestination) {
            _ = try await actions.save(.init(kind: .task(due: nil), title: "Lost task", listID: first.id))
        }
        let now = Date.now
        await #expect(throws: ShortcutLibrary.Failure.pastReminder) {
            _ = try await actions.save(.init(kind: .reminder(at: now), title: "Past"), now: now)
        }
        await #expect(throws: ShortcutLibrary.Failure.endedBeforeStart) {
            _ = try await actions.save(.init(kind: .event(start: now, end: now), title: "Empty span"))
        }
        await #expect(throws: ShortcutLibrary.Failure.invalidTitle) {
            _ = try await actions.save(.init(kind: .note, title: "", body: "\n\t "))
        }
        #expect(!fixture.library.store.items.contains { $0.listId == ItemList.inboxId })
    }

    @Test func alertResponsesMatchTheCurrentDeliverySettingsAndActualQueue() async throws {
        for status in [NotificationDeliveryStatus.denied, .notDetermined, .quiet, .summarized, .enabled] {
            let fixture = try await Fixture(delivery: status)
            defer { fixture.finish() }
            let capture = ShortcutLibrary.Capture(kind: .reminder(at: .now.addingTimeInterval(3_600)), title: "Call")
            if status == .denied || status == .notDetermined {
                await #expect(throws: ShortcutLibrary.Failure.notificationsOff) {
                    _ = try await fixture.actions.save(capture)
                }
                #expect(fixture.library.store.items.isEmpty)
            } else {
                let result = try await fixture.actions.save(capture)
                let expected: ShortcutLibrary.Saved.Delivery = status == .enabled ? .scheduled : (status == .quiet ? .quiet : .summarized)
                #expect(result.delivery == expected && fixture.library.store.items.count == 1)
            }
        }
        let limited = try await Fixture(acceptsAlerts: false)
        defer { limited.finish() }
        let late = try await limited.actions.save(.init(kind: .reminder(at: .now.addingTimeInterval(3_600)), title: "Try again"))
        #expect(late.delivery == .unconfirmed && limited.library.store.items.count == 1)
    }

    @Test func readTodayReportsOpenWorkAndKeepsPrivateDetailsOutOfSpeech() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let store = fixture.library.store
        let result = try await ReadTodayIntent(library: fixture.actions).perform()
        #expect(result.value == "Nothing left for today.")
        #expect(store.isLoaded && fixture.library.openings.pending == nil)
        let day = Calendar.current.startOfDay(for: .now)
        let now = day.addingTimeInterval(36_000)
        let next = EventDefaults.exclusiveEnd(through: day)
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: day))
        let list = fixture.work.id
        let items = [
            Item(type: .event, title: "Conference", body: "secret address", listId: list, due: yesterday, dueAllDay: true, end: next),
            Item(type: .event, title: "Finished trip", listId: list, due: yesterday, dueAllDay: true, end: day),
            Item(type: .event, title: "Past call", listId: list, due: day, end: now),
            Item(type: .event, title: "Opening talk", listId: list, due: now.addingTimeInterval(-300), end: now.addingTimeInterval(900)),
            Item(type: .task, title: "Bring supplies", body: "secret request", listId: list, due: now.addingTimeInterval(900)),
            Item(type: .task, title: "Fourth title", listId: list, due: now.addingTimeInterval(1800)),
            Item(type: .task, title: "Overdue title", listId: list, due: yesterday),
            Item(type: .task, title: "Earlier task", listId: list, done: true, due: day),
            Item(type: .note, title: "Private journal", listId: list, due: day),
            Item(type: .task, title: "Tomorrow", listId: list, due: next)
        ]
        for item in items { try await store.add(item) }
        let spoken = try await fixture.actions.readToday(now: now)
        #expect(spoken.contains("4 items left today."))
        #expect(spoken.contains("All day, Conference."))
        #expect(spoken.contains("In progress, Opening talk."))
        #expect(spoken.contains("Bring supplies."))
        #expect(spoken.hasSuffix("One item is overdue."))
        for hidden in ["secret", "Finished trip", "Past call", "Fourth title", "Overdue title",
                       "Earlier task", "Private journal", "Tomorrow", fixture.work.name] {
            #expect(!spoken.contains(hidden))
        }
        #expect(ReadTodayIntent.authenticationPolicy == .requiresAuthentication)
        #expect(CompleteTaskIntent.authenticationPolicy == .requiresAuthentication)
    }

    @Test func chooseByFullTitleAndNestedPathThenConfirmOneTaskOnly() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let actions = fixture.actions
        let a = try await actions.save(.init(kind: .task(due: nil), title: "Café run", listID: "work"))
        let b = try await actions.save(.init(kind: .task(due: nil), title: "Café run", body: "private\n", listID: "travel-work"))
        let c = try await actions.save(.init(kind: .note, title: "Café run", listID: "travel-work"))
        let d = try await actions.save(.init(kind: .task(due: nil), title: "Café run tomorrow", listID: "travel-work"))
        let scoped = try await actions.findTasks(named: "CAFE RUN", listID: "work")
        #expect(scoped.map(\.id) == [a.id])
        var steps: [String] = []
        let match = try await TaskConfirmation.complete(named: "  cafe   RUN \n", listID: nil, in: actions) { choices in
            steps.append("choose")
            #expect(choices.count == 2)
            return choices.firstIndex(where: { $0.context == "Travel › Work" })
        } confirm: { match in
            steps.append("confirm")
            #expect(match.id == b.id && !match.context.contains("private"))
            #expect(fixture.library.store.item(b.id)?.done == false)
        }
        #expect(match.id == b.id && steps == ["choose", "confirm"])
        #expect(fixture.library.store.item(b.id)?.done == true)
        for untouched in [a.id, c.id, d.id] {
            #expect(fixture.library.store.item(untouched)?.done == false)
        }
        await #expect(throws: ShortcutLibrary.SelectionError.noMatch) {
            _ = try await actions.findTasks(named: "Café run", listID: "travel-work")
        }
        await #expect(throws: ShortcutLibrary.Failure.noDestination) {
            _ = try await actions.findTasks(named: "Café run", listID: "missing")
        }
        let reopened = ItemStore(store: FileStore(root: fixture.root), scheduler: fixture.scheduler)
        try await reopened.bootstrap()
        #expect(reopened.item(b.id)?.done == true && reopened.item(b.id)?.body == "private\n")
    }

    @Test func refusalOrUnresolvableDuplicateLeavesEveryTaskAlone() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        let actions = fixture.actions
        let capture = ShortcutLibrary.Capture(kind: .task(due: nil), title: "Pay bill")
        _ = try await actions.save(capture)
        await #expect(throws: CancellationError.self) {
            _ = try await TaskConfirmation.complete(named: capture.title, listID: nil, in: actions) { _ in
                Issue.record("Unexpected choice for a single task")
                return nil
            } confirm: { _ in throw CancellationError() }
        }
        _ = try await actions.save(capture)
        await #expect(throws: ShortcutLibrary.SelectionError.ambiguous) {
            _ = try await actions.findTasks(named: capture.title, listID: nil)
        }
        #expect(fixture.library.store.items.allSatisfy { !$0.done })
    }

    @Test func anEditDuringConfirmationAndAReplayedRepeatCannotCompleteTheNewRevision() async throws {
        let fixture = try await Fixture()
        defer { fixture.finish() }
        try await fixture.library.prepare()
        let store = fixture.library.store
        let item = Item(type: .task, title: "Water the plants", listId: fixture.work.id,
                        due: .now, recurrence: .init(rrule: "FREQ=DAILY"))
        try await store.add(item)
        let before = try #require(store.item(item.id))
        #expect(before.recurrenceOccurrences.map(\.status) == [.open])
        await #expect(throws: ShortcutLibrary.SelectionError.changed) {
            _ = try await TaskConfirmation.complete(named: item.title, listID: nil, in: fixture.actions) { _ in
                nil
            } confirm: { choice in
                #expect(choice.context.contains("This occurrence only"))
                var current = try #require(store.item(item.id))
                current.body = "Include the herbs"
                try await store.update(current)
            }
        }
        let after = try #require(store.item(item.id))
        #expect(after.recurrenceOccurrences == before.recurrenceOccurrences)
        #expect(after.due == before.due && !after.done)
        let choices = try await fixture.actions.findTasks(named: item.title, listID: nil)
        let captured = try #require(choices.first)
        try await fixture.actions.complete(captured)
        await #expect(throws: ShortcutLibrary.SelectionError.changed) { try await fixture.actions.complete(captured) }
        let current = try #require(store.item(item.id))
        #expect(!current.done && current.body == "Include the herbs")
        #expect(current.recurrenceOccurrences.filter { $0.status == .completed }.count == 1)
        #expect((current.due ?? .distantPast) > (item.due ?? .distantFuture))
    }
}
