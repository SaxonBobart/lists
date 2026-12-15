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
}
