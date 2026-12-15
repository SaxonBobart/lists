import Foundation
import Testing
@preconcurrency import UserNotifications
@testable import Lists

/// Scheduling, replacement, reconciliation and delivery rules for dated documents.
struct ReminderSchedulerTests {
    private final class FakeNotificationCenter: UserNotificationRequestCenter, @unchecked Sendable {
        private enum AddFailure: Error { case injected }

        struct Snapshot: Sendable {
            var pendingTitles: [String: String]
            var pendingThreadIdentifiers: [String: String]
            var deliveredIdentifiers: Set<String>
            var removalCalls: [String: Int]
        }

        private var pending: [String: UNNotificationRequest]
        private var delivered: Set<String>
        private var removalCalls: [String: Int] = [:]
        private var removalTargets: Set<String> = []
        private var settlementQueriesRemaining: Int
        private var addFailuresRemaining = 0
        private var deliversNextAddedRequest = false
        private var deliversAddedOnPendingQuery = false
        private var deliversRemovedRequests = false
        private var lastAddedIdentifier: String?
        private let pendingLimit: Int?
        private let lock = NSLock()

        init(
            pending: [UNNotificationRequest] = [],
            delivered: Set<String> = [],
            settlementQueries: Int = 0,
            deliversNextAddedRequest: Bool = false,
            deliversAddedOnPendingQuery: Bool = false,
            deliversRemovedRequests: Bool = false,
            pendingLimit: Int? = nil
        ) {
            self.pending = Dictionary(
                pending.map { ($0.identifier, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            self.delivered = delivered
            self.settlementQueriesRemaining = settlementQueries
            self.deliversNextAddedRequest = deliversNextAddedRequest
            self.deliversAddedOnPendingQuery = deliversAddedOnPendingQuery
            self.deliversRemovedRequests = deliversRemovedRequests
            self.pendingLimit = pendingLimit
        }

        private func withLock<T>(_ operation: () throws -> T) rethrows -> T {
            lock.lock()
            defer { lock.unlock() }
            return try operation()
        }

        func pendingRequests() async -> [UNNotificationRequest] {
            withLock {
                if deliversAddedOnPendingQuery, let lastAddedIdentifier {
                    pending.removeValue(forKey: lastAddedIdentifier)
                    delivered.insert(lastAddedIdentifier)
                    deliversAddedOnPendingQuery = false
                }
                if !removalTargets.isEmpty {
                    if settlementQueriesRemaining > 0 {
                        settlementQueriesRemaining -= 1
                    }
                    if settlementQueriesRemaining == 0 {
                        for id in removalTargets {
                            pending.removeValue(forKey: id)
                        }
                        removalTargets.removeAll()
                    }
                }
                return Array(pending.values)
            }
        }

        func deliveredIdentifiers() async -> [String] {
            withLock {
                if deliversNextAddedRequest, let lastAddedIdentifier {
                    pending.removeValue(forKey: lastAddedIdentifier)
                    delivered.insert(lastAddedIdentifier)
                    deliversNextAddedRequest = false
                }
                return Array(delivered)
            }
        }

        func add(_ request: UNNotificationRequest) async throws {
            try withLock {
                if addFailuresRemaining > 0 {
                    addFailuresRemaining -= 1
                    throw AddFailure.injected
                }
                pending[request.identifier] = request
                lastAddedIdentifier = request.identifier
                if let pendingLimit, pending.count > pendingLimit {
                    let retained = Array(pending.values).sorted {
                        (lhs: UNNotificationRequest, rhs: UNNotificationRequest) -> Bool in
                        let lhsDate = (lhs.trigger as? UNCalendarNotificationTrigger)?
                            .nextTriggerDate() ?? .distantFuture
                        let rhsDate = (rhs.trigger as? UNCalendarNotificationTrigger)?
                            .nextTriggerDate() ?? .distantFuture
                        if lhsDate != rhsDate { return lhsDate < rhsDate }
                        return lhs.identifier < rhs.identifier
                    }.prefix(pendingLimit)
                    pending = Dictionary(
                        retained.map { ($0.identifier, $0) },
                        uniquingKeysWith: { _, latest in latest }
                    )
                }
            }
        }

        func removePendingRequests(withIdentifiers identifiers: [String]) async {
            withLock {
                for id in identifiers {
                    removalCalls[id, default: 0] += 1
                }
                if deliversRemovedRequests {
                    for id in identifiers where pending.removeValue(forKey: id) != nil {
                        delivered.insert(id)
                    }
                    deliversRemovedRequests = false
                    return
                }
                removalTargets.formUnion(identifiers.filter { pending[$0] != nil })
                if settlementQueriesRemaining == 0 {
                    for id in removalTargets {
                        pending.removeValue(forKey: id)
                    }
                    removalTargets.removeAll()
                }
            }
        }

        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) async {
            withLock { delivered.subtract(identifiers) }
        }

        func snapshot() async -> Snapshot {
            withLock {
                Snapshot(
                    pendingTitles: pending.mapValues(\.content.title),
                    pendingThreadIdentifiers: pending.mapValues(\.content.threadIdentifier),
                    deliveredIdentifiers: delivered,
                    removalCalls: removalCalls
                )
            }
        }

        func markDelivered(_ identifier: String) {
            _ = withLock { delivered.insert(identifier) }
        }

        func failNextAdds(_ count: Int) {
            withLock { addFailuresRemaining = count }
        }

        func settleRemovals() {
            withLock {
                for id in removalTargets {
                    pending.removeValue(forKey: id)
                }
                removalTargets.removeAll()
                settlementQueriesRemaining = 0
            }
        }
    }

    private let due = ISO8601.date(from: "2026-05-20T09:30:00.000Z")!  // a Wednesday


    /// Hour/minute the scheduler should extract from `due`, in the same calendar
    /// it uses — so the assertion is timezone-independent.
    private var expectedTime: DateComponents {
        Calendar.current.dateComponents([.hour, .minute], from: due)
    }

    private func request(
        id: UUID = UUID(),
        title: String = "Existing",
        fireDate: Date
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: fireDate
        )
        return UNNotificationRequest(
            identifier: id.uuidString,
            content: content,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: components,
                repeats: false
            )
        )
    }







    @Test func notificationButtonsRequireAnEligibleCurrentItemAndAnUnlock() async throws {
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        let category = ReminderReceipt.notificationCategory()
        #expect(category.identifier == ReminderReceipt.category)
        #expect(category.actions.first?.identifier == ReminderReceipt.action)
        #expect(category.actions.count == 3 && category.actions.allSatisfy { $0.options.contains(.authenticationRequired) })
        let snoozeOnly = ReminderReceipt.notificationCategory(completable: false)
        #expect(snoozeOnly.actions.map(\.identifier) == ReminderDelay.allCases.map(\.rawValue))
        #expect(snoozeOnly.actions.allSatisfy { $0.options.contains(.authenticationRequired) })
        let due = Date.now.addingTimeInterval(3_600)
        var action = Item(type: .task, title: "Test the lights", listId: ItemList.inboxId,
                          due: due, reminder: Reminder(enabled: true))
        action.body = "## **Before leaving**\n[Checklist](Checklist.md)\n" + String(repeating: "A", count: 1_000)
        await scheduler.schedule(action)
        let requests = await center.pendingRequests()
        let request = try #require(requests.first)
        let receipt = try #require(ReminderReceipt(action))
        #expect(request.content.categoryIdentifier == category.identifier)
        #expect(request.content.body.hasPrefix("Before leaving\nChecklist\n"))
        #expect(request.content.body.count <= 181)
        #expect(ReminderResponse(action: ReminderReceipt.action, request: request) == .complete(receipt))
        #expect(ReminderResponse(action: UNNotificationDefaultActionIdentifier, request: request) == .open(action.id))
        #expect(ReminderResponse(action: UNNotificationDismissActionIdentifier, request: request) == nil)
        #expect(ReminderResponse(action: "unrecognised", request: request) == nil)
        let legacy = self.request(id: action.id, fireDate: due)
        #expect(ReminderResponse(action: ReminderReceipt.action, request: legacy) == nil)
        #expect(ReminderResponse(action: UNNotificationDefaultActionIdentifier, request: legacy) == .open(action.id))

        action.type = .event
        action.end = due.addingTimeInterval(3_600)
        #expect(ReminderReceipt(action)?.canComplete == false)
        action.completable = true
        #expect(ReminderReceipt(action) != nil)
        action.done = true
        #expect(ReminderReceipt(action) == nil)
        action.done = false
        action.type = .note
        let noteReceipt = try #require(ReminderReceipt(action))
        #expect(!noteReceipt.canComplete)
        await scheduler.schedule(action)
        let notes = await center.pendingRequests()
        let note = try #require(notes.first)
        #expect(note.content.categoryIdentifier == snoozeOnly.identifier)
        for delay in ReminderDelay.allCases {
            #expect(ReminderResponse(action: delay.rawValue, request: note) == .snooze(noteReceipt, delay))
            #expect(ReminderResponse(action: delay.rawValue, request: request) == .snooze(receipt, delay))
            #expect(ReminderResponse(action: delay.rawValue, request: legacy) == nil)
        }
        #expect(ReminderResponse(action: ReminderReceipt.action, request: note) == nil)
        #expect(ReminderResponse(action: UNNotificationDefaultActionIdentifier, request: note) == .open(action.id))
        action.type = .task
        action.deletedAt = .now
        #expect(ReminderReceipt(action) == nil)
        action.deletedAt = nil
        action.reminder?.enabled = false
        #expect(ReminderReceipt(action) == nil)
    }

    @Test @MainActor func notificationCompletionSurvivesRelaunchAndCannotAdvanceTwice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Receipt-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        try await files.ensureRoot()
        try await files.writeList(.makeInbox())
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        let store = ItemStore(store: files, scheduler: scheduler)
        try await store.bootstrap()
        let due = Date.now.addingTimeInterval(3_600)
        let item = Item(type: .task, title: "Pack lunch", body: "A sandwich 🥪", listId: ItemList.inboxId,
                        due: due, reminder: Reminder(enabled: true), recurrence: Recurrence(rrule: "FREQ=DAILY"))
        try await store.add(item)
        let requests = await center.pendingRequests()
        let request = try #require(requests.first)
        let receipt = try #require(ReminderReceipt(request: request))
        let old = try #require(store.item(item.id))
        #expect(ReminderReceipt(old) == receipt)
        let newStore = ItemStore(store: FileStore(root: root), scheduler: scheduler)
        let library = ListsLibrary(store: newStore)
        #expect(!newStore.isLoaded)
        await library.handle(.complete(receipt))
        #expect(library.openings.notice == nil)
        #expect(newStore.isLoaded)
        let advanced = try #require(newStore.item(item.id))
        #expect(advanced.recurrenceOccurrences.filter { $0.status == .completed }.count == 1)
        let followingDate = try #require(advanced.due)
        #expect(followingDate > due && !advanced.done)
        #expect(advanced.body == item.body + "\n")
        let next = await center.pendingRequests()
        #expect(next.count == 1)
        let replacement = try #require(next.first)
        #expect(ReminderReceipt(request: replacement) == ReminderReceipt(advanced))
        #expect(replacement.identifier != request.identifier)
        await library.handle(.complete(receipt))
        #expect(library.openings.notice == .completionFailed(item.id))
        #expect(newStore.item(item.id) == advanced)
        #expect(newStore.pendingSaveFailureCount == 0)
        try await newStore.flushPendingWrites()
        let verify = ItemStore(store: FileStore(root: root), scheduler: scheduler)
        try await verify.bootstrap()
        #expect(verify.item(item.id)?.recurrenceOccurrences.filter { $0.status == .completed }.count == 1)
        #expect(verify.item(item.id).flatMap(ReminderReceipt.init) == ReminderReceipt(advanced))
    }

    @Test @MainActor func staleAndSimultaneousActionsNeverReopenOrOverwriteAnItem() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Simultaneous-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        try await files.ensureRoot()
        try await files.writeList(.makeInbox())
        let center = FakeNotificationCenter()
        let store = ItemStore(store: files, scheduler: NotificationScheduler(center: center))
        try await store.bootstrap()
        let item = Item(type: .task, title: "Pack", body: "Lunch", listId: ItemList.inboxId,
                        due: .now.addingTimeInterval(3_600), reminder: Reminder(enabled: true))
        try await store.add(item)
        var edited = try #require(store.item(item.id))
        let receipt = try #require(ReminderReceipt(edited))
        edited.body = "Lunch and a drink"
        // Same timestamp is insufficient proof of identity.
        #expect(ReminderReceipt(edited) != receipt)
        try await store.update(edited)
        await #expect(throws: ItemCompletionChange.Unavailable.self) {
            try await store.completeFromReminder(receipt)
        }
        let saved = try #require(store.item(item.id))
        #expect(!saved.done && saved.body == edited.body)
        let latest = try #require(ReminderReceipt(saved))
        let first = Task { try await store.completeFromReminder(latest) }
        let second = Task { try await store.completeFromReminder(latest) }
        var completions = 0
        for task in [first, second] {
            do { try await task.value; completions += 1 }
            catch is ItemCompletionChange.Unavailable { }
        }
        #expect(completions == 1 && store.item(item.id)?.done == true)
        #expect(store.pendingSaveFailureCount == 0)
        let pending = await center.pendingRequests()
        #expect(pending.isEmpty)
        try await store.softDelete(item.id)
        await #expect(throws: ItemStore.MutationConflictError.deletedItemRequiresRestore) {
            try await store.completeFromReminder(latest)
        }
        #expect(store.item(item.id)?.deletedAt != nil)
    }

    @Test func relativeReminderRetainsTheRequestedSecondAndSnoozeNamesMidnight() async throws {
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        let date = Calendar.current.startOfDay(for: .now).addingTimeInterval(36 * 3_600 + 29)
        let item = Item(type: .task, title: "Ready", listId: ItemList.inboxId, due: date, reminder: .init(enabled: true))
        await scheduler.schedule(item)
        let pending = await center.pendingRequests()
        let request = try #require(pending.first)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(trigger.dateComponents.second == 29)
        #expect(trigger.nextTriggerDate() == date)
        let midnight = Calendar.current.startOfDay(for: date)
        let night = midnight.addingTimeInterval(-120)
        let alert = midnight.addingTimeInterval(480)
        #expect(ScheduleSummary.snoozeDescription(until: alert, now: night)?.hasPrefix("Snoozed until tomorrow at ") == true)
        #expect(ScheduleSummary.snoozeDescription(until: alert, now: midnight)?.contains("tomorrow") == false)
        #expect(ScheduleSummary.snoozeDescription(until: alert, now: alert) == nil)
    }

    @Test func eachReminderChecksThatItsOwnVersionReachedTheQueue() async throws {
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        var item = Item(type: .task, title: "Pack", listId: ItemList.inboxId,
                        due: .now.addingTimeInterval(7_200), reminder: Reminder(enabled: true))
        let before = await scheduler.hasCurrentRequest(for: item)
        #expect(!before)
        await scheduler.schedule(item)
        let scheduled = await scheduler.hasCurrentRequest(for: item)
        #expect(scheduled)
        item.title = "Pack and leave"
        let stale = await scheduler.hasCurrentRequest(for: item)
        #expect(!stale)
        await scheduler.schedule(item)
        let updated = await scheduler.hasCurrentRequest(for: item)
        #expect(updated)
        await scheduler.cancel(item.id)
        let cancelled = await scheduler.hasCurrentRequest(for: item)
        #expect(!cancelled)
    }

    @Test @MainActor func snoozeKeepsTheOriginalDeadlineOnDiskAndAppliesOnlyOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Snooze-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        try await files.ensureRoot()
        try await files.writeList(.makeInbox())
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        let store = ItemStore(store: files, scheduler: scheduler)
        try await store.bootstrap()
        let library = ListsLibrary(store: store)
        let start = Date.now
        let due = Calendar.current.startOfDay(for: start).addingTimeInterval(-120)
        let task = Item(type: .task, title: "Check the tyres", body: "Before the trip.", listId: ItemList.inboxId,
                        due: due, reminder: Reminder(enabled: true), recurrence: Recurrence(rrule: "FREQ=DAILY"))
        try await store.add(task)
        let original = try #require(store.item(task.id))
        let receipt = try #require(ReminderReceipt(original))
        await library.handle(.snooze(receipt, .tenMinutes))
        #expect(library.openings.notice == nil)
        let saved = try #require(store.item(task.id))
        let delayed = try #require(saved.snoozedUntil)
        #expect(delayed >= start.addingTimeInterval(599))
        #expect(delayed <= Date.now.addingTimeInterval(601))
        #expect(saved.due == original.due && saved.recurrenceOccurrences == original.recurrenceOccurrences)
        #expect(saved.body == original.body && !saved.done)
        #expect(saved.isOverdue(now: start))
        #expect(ScheduleSummary(saved)?.additionalReminder?.hasPrefix("Snoozed until ") == true)
        #expect(ScheduleSummary(saved)?.spokenReminder == ScheduleSummary(saved)?.snooze)
        let passed = try #require(saved.snoozedUntil)
        #expect(ScheduleSummary(saved, now: passed)?.spokenReminder?.hasPrefix("Reminder passed, ") == true)
        let requests = await center.pendingRequests()
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        let trigger = try #require(request.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(!trigger.repeats && trigger.timeInterval <= 601 && trigger.timeInterval > 540)
        #expect(ReminderReceipt(request: request) == ReminderReceipt(saved))
        await library.handle(.snooze(receipt, .oneHour))
        #expect(library.openings.notice == .snoozeFailed(task.id))
        #expect(store.item(task.id) == saved && store.pendingSaveFailureCount == 0)
        await library.handle(.complete(receipt))
        #expect(store.item(task.id) == saved)

        let restored = ItemStore(store: FileStore(root: root), scheduler: scheduler)
        try await restored.bootstrap()
        let previous = try #require(restored.item(task.id))
        #expect(previous.snoozedUntil == delayed)
        #expect(NotificationScheduler.singleReminderFireDate(for: previous) == delayed)
        #expect(NotificationScheduler.singleReminderFireDate(for: previous, now: delayed.addingTimeInterval(1)) == nil)
        let afterLaunch = await center.pendingRequests()
        #expect(afterLaunch.count == 1)
        let pending = try #require(afterLaunch.first)
        let remaining = try #require(pending.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(remaining.timeInterval <= trigger.timeInterval)
        #expect(ReminderReceipt(request: pending) == ReminderReceipt(previous))
        let change = try await restored.toggleLinkedItem(task.id)
        let advanced = try #require(restored.item(task.id))
        #expect(advanced.snoozedUntil == nil && advanced.due != previous.due)
        #expect(advanced.recurrenceOccurrences.filter { $0.status == .completed }.count == 1)
        try await restored.undoLinkedCompletion(change)
        #expect(restored.item(task.id)?.snoozedUntil == delayed)
        let active = try #require(restored.item(task.id))
        let current = try #require(ReminderReceipt(active))
        try await restored.completeFromReminder(current)
        await #expect(throws: ItemCompletionChange.Unavailable.self) {
            _ = try await restored.snooze(current, by: .oneHour)
        }
        #expect(restored.item(task.id)?.reminder?.snooze == nil)
        #expect(restored.pendingSaveFailureCount == 0)
    }

    @Test @MainActor func snoozedEventsKeepTheirSpanAndAScheduleEditOrCopyDropsTheDelay() async throws {
        let now = Date.now
        let start = Calendar.current.startOfDay(for: now)
        let end = try #require(Calendar.current.date(byAdding: .day, value: 3, to: start))
        var event = Item(type: .event, title: "Festival", listId: ItemList.inboxId,
                         due: start, dueAllDay: true,
                         reminder: Reminder(enabled: true, early: .init(value: 1, unit: .day)))
        event.end = end
        event.dueTimeZone = "Pacific/Auckland"
        let snooze = try #require(Reminder.Snooze(item: event, until: ReminderDelay.oneHour.fireDate(after: now)))
        event.reminder?.snooze = snooze
        let encoded = try FrontmatterCodec.encode(event)
        #expect(encoded.contains("snooze:") && encoded.contains("until:"))
        let saved = try FrontmatterCodec.decode(encoded)
        #expect(saved.due == start && saved.end == end && saved.dueAllDay)
        #expect(saved.snoozedUntil == event.snoozedUntil)
        let initial = QuickCaptureDraft.editingSchedule(of: saved)
        #expect(initial.makeItem().snoozedUntil == event.snoozedUntil)
        #expect(QuickCaptureDraft.pasted(saved).makeItem().snoozedUntil == nil)
        #expect(ItemClipboard.copies([saved], destination: .init()).first?.snoozedUntil == nil)
        let unchanged = try #require(initial.applyingSchedule(to: saved, from: initial))
        #expect(unchanged == saved)
        var draft = initial
        draft.snooze = nil
        let cancelled = try #require(draft.applyingSchedule(to: saved, from: initial))
        #expect(cancelled.reminder?.snooze == nil && cancelled.reminder?.early == saved.reminder?.early)
        #expect(cancelled.due == start && cancelled.end == end && cancelled.dueAllDay)
        #expect(cancelled.dueTimeZone == event.dueTimeZone)
        draft = initial
        draft.moveStart(to: end)
        #expect(draft.makeItem().reminder?.snooze == nil)
        draft = initial
        draft.earlyPreset = .oneHour
        #expect(draft.makeItem().reminder?.snooze == nil)
        draft = initial
        draft.setReminderEnabled(false)
        draft.setReminderEnabled(true)
        #expect(draft.makeItem().reminder?.snooze == nil)
    }

    @Test @MainActor func failedDelayDoesNotPromiseAnAlertAndCanBeRetried() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RetrySnooze-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        try await files.ensureRoot()
        try await files.writeList(.makeInbox())
        let center = FakeNotificationCenter()
        let store = ItemStore(store: files, scheduler: NotificationScheduler(center: center))
        try await store.bootstrap()
        let task = Item(type: .note, title: "Groceries", listId: ItemList.inboxId,
                        due: .now.addingTimeInterval(-3_600), reminder: Reminder(enabled: true))
        try await store.add(task)
        let library = ListsLibrary(store: store)
        let item = try #require(store.item(task.id))
        let receipt = try #require(ReminderReceipt(item))
        center.failNextAdds(3)
        await library.handle(.snooze(receipt, .oneHour))
        #expect(library.openings.notice == .snoozeFailed(item.id))
        let updated = try #require(store.item(item.id))
        #expect(updated.snoozedUntil != nil && updated.due == item.due)
        let queued = await center.pendingRequests()
        #expect(queued.isEmpty)
        center.failNextAdds(0)
        try await store.update(updated)
        let retried = await center.pendingRequests()
        #expect(retried.count == 1)
        try await store.softDelete(task.id)
        let removed = await center.pendingRequests()
        #expect(removed.isEmpty)
    }

    @Test func recurringReminderIdentifierCarriesCurrentOccurrenceIdentity() async throws {
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        let scheduledAt = Date.now.addingTimeInterval(3_600)
        let occurrence = RecurrenceOccurrence(
            scheduledAt: scheduledAt,
            status: .open
        )
        let item = Item(
            type: .task,
            title: "Recurring reminder",
            listId: ItemList.inboxId,
            due: scheduledAt,
            reminder: Reminder(enabled: true),
            recurrence: Recurrence(rrule: "FREQ=DAILY"),
            recurrenceOccurrences: [occurrence]
        )

        await scheduler.schedule(item)

        let snapshot = await center.snapshot()
        let identifier = try #require(snapshot.pendingTitles.keys.first)
        #expect(identifier.hasPrefix(item.id.uuidString))
        #expect(identifier.contains(".o.\(occurrence.id.uuidString.lowercased())."))
    }





    // MARK: - Legacy raw frequencies normalize













    // MARK: - Guards




    // MARK: - Single reminders

    @Test func singleReminderUsesCompletionSemanticsForNotes() {
        var note = Item(type: .note, title: "N", listId: "inbox", done: true)
        note.due = due
        note.reminder = Reminder(enabled: true)

        #expect(NotificationScheduler.singleReminderFireDate(for: note, now: due.addingTimeInterval(-60)) == due)
    }

    @Test func singleReminderSkipsCompletedTask() {
        var task = Item(type: .task, title: "T", listId: "inbox", done: true)
        task.due = due
        task.reminder = Reminder(enabled: true)

        #expect(NotificationScheduler.singleReminderFireDate(for: task, now: due.addingTimeInterval(-60)) == nil)
    }

    @Test func singleReminderSkipsCompletedCompletableEvent() {
        var event = Item(type: .event, title: "E", listId: "inbox", done: true, completable: true)
        event.due = due
        event.end = due.addingTimeInterval(3_600)
        event.reminder = Reminder(enabled: true)

        #expect(NotificationScheduler.singleReminderFireDate(for: event, now: due.addingTimeInterval(-60)) == nil)
    }

    @Test func singleReminderUsesEventCompletionSemantics() {
        var event = Item(type: .event, title: "E", listId: "inbox", done: true)
        event.due = due
        event.end = due.addingTimeInterval(3_600)
        event.reminder = Reminder(enabled: true)

        #expect(NotificationScheduler.singleReminderFireDate(for: event, now: due.addingTimeInterval(-60)) == due)
    }


    @Test func anAllDayAlertUsesThePreferredWallTimeBeforeSubtractingItsOffset() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Australia/Sydney"))
        let suite = "ReminderClock-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = try #require(calendar.date(from: .init(year: 2026, month: 3, day: 3, hour: 10, minute: 30)))
        ReminderPreferences.setDefaultTime(preference, defaults: defaults, calendar: calendar)
        let midnight = try #require(calendar.date(from: .init(year: 2026, month: 10, day: 4)))
        let expected = try #require(calendar.date(from: .init(year: 2026, month: 10, day: 4, hour: 10, minute: 15)))
        var event = Item(type: .event, title: "Show", listId: "inbox", due: midnight, dueAllDay: true,
                         reminder: .init(enabled: true, early: .init(value: 15, unit: .minute)))
        #expect(NotificationScheduler.effectiveFireDate(for: event, calendar: calendar, defaults: defaults) == expected)
        event.dueAllDay = false
        #expect(NotificationScheduler.effectiveFireDate(for: event, calendar: calendar, defaults: defaults)
                == midnight.addingTimeInterval(-900))
    }

    @Test @MainActor func reminderDeliveryExplainsWhenAnAlertMayNotInterrupt() {
        #expect(ReminderDeliveryNotice.message(for: .enabled) == nil)
        #expect(ReminderDeliveryNotice.message(for: .quiet)?.contains("quietly") == true)
        #expect(ReminderDeliveryNotice.message(for: .denied)?.contains("off") == true)
        #expect(ReminderDeliveryNotice.message(for: .summarized)?.contains("delay") == true)
        #expect(ReminderDeliveryNotice.message(for: .notDetermined)?.contains("Allow") == true)
    }

    @Test func deliveryStatusDistinguishesPermissionFromAlertPresentation() {
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .notDetermined,
            notificationCenterSetting: .disabled,
            alertSetting: .disabled,
            scheduledDeliverySetting: .disabled
        ) == .notDetermined)
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .denied,
            notificationCenterSetting: .enabled,
            alertSetting: .enabled,
            scheduledDeliverySetting: .disabled
        ) == .denied)
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .provisional,
            notificationCenterSetting: .enabled,
            alertSetting: .enabled,
            scheduledDeliverySetting: .disabled
        ) == .quiet)
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .authorized,
            notificationCenterSetting: .enabled,
            alertSetting: .disabled,
            scheduledDeliverySetting: .disabled
        ) == .quiet)
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .authorized,
            notificationCenterSetting: .disabled,
            alertSetting: .enabled,
            scheduledDeliverySetting: .disabled
        ) == .quiet)
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .authorized,
            notificationCenterSetting: .enabled,
            alertSetting: .enabled,
            scheduledDeliverySetting: .enabled
        ) == .summarized)
        #expect(NotificationScheduler.deliveryStatus(
            authorizationStatus: .authorized,
            notificationCenterSetting: .enabled,
            alertSetting: .enabled,
            scheduledDeliverySetting: .disabled
        ) == .enabled)
    }

    // MARK: - Queue ordering and reconciliation

    @Test(.timeLimit(.minutes(1)))
    func delayedRemovalReplaysOnlyTheLatestScheduleIntent() async throws {
        let id = UUID()
        let base = id.uuidString
        let oldRequest = UNNotificationRequest(
            identifier: base,
            content: UNMutableNotificationContent(),
            trigger: nil
        )
        let center = FakeNotificationCenter(
            pending: [oldRequest],
            settlementQueries: 100
        )
        let scheduler = NotificationScheduler(center: center)

        await scheduler.cancel(id)
        var first = Item(
            id: id,
            type: .task,
            title: "First replacement",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )
        await scheduler.schedule(first)
        first.title = "Latest replacement"
        await scheduler.schedule(first)

        center.settleRemovals()
        try await Task.sleep(for: .milliseconds(50))
        let snapshot = await center.snapshot()
        let itemTitles = snapshot.pendingTitles.filter { $0.key.hasPrefix(base) }
        #expect(itemTitles.count == 1)
        #expect(itemTitles.values.first == "Latest replacement")
        #expect(snapshot.removalCalls[base] == 1,
                "one cancellation generation must issue exactly one base removal")
    }

    @Test(.timeLimit(.minutes(1)))
    func failedReplacementKeepsTheOldRequestUntilRetrySucceeds() async throws {
        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(center: center)
        var item = Item(
            type: .task,
            title: "Known-good reminder",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )
        await scheduler.schedule(item)
        let first = await center.snapshot()
        let firstIdentifier = try #require(
            first.pendingTitles.first { $0.key.hasPrefix(item.id.uuidString) }?.key
        )

        center.failNextAdds(1)
        item.title = "Latest durable reminder"
        item.modifiedAt = .now.addingTimeInterval(1)
        await scheduler.schedule(item)

        let failed = await center.snapshot()
        #expect(failed.pendingTitles[firstIdentifier] == "Known-good reminder")

        try await Task.sleep(for: .milliseconds(700))
        let retried = await center.snapshot()
        let itemTitles = retried.pendingTitles.filter {
            $0.key.hasPrefix(item.id.uuidString)
        }
        #expect(itemTitles.count == 1)
        #expect(itemTitles.values.first == item.title)
    }

    @Test func fullQueueAtomicallyMigratesTheItemsExistingSlot() async {
        let item = Item(
            type: .task,
            title: "Updated at capacity",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )
        let oldContent = UNMutableNotificationContent()
        oldContent.title = "Stale at capacity"
        let old = UNNotificationRequest(
            identifier: item.id.uuidString,
            content: oldContent,
            trigger: nil
        )
        let unrelated = (0..<(NotificationScheduler.pendingLimit - 1)).map { _ in
            UNNotificationRequest(
                identifier: UUID().uuidString,
                content: UNMutableNotificationContent(),
                trigger: nil
            )
        }
        let center = FakeNotificationCenter(pending: [old] + unrelated)
        let scheduler = NotificationScheduler(center: center)

        await scheduler.schedule(item)

        let snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.count == NotificationScheduler.pendingLimit)
        #expect(snapshot.pendingTitles[item.id.uuidString] == item.title)
    }

    @Test func fullQueueLetsANearerNewReminderCompeteByFireDate() async {
        let existing = (0..<NotificationScheduler.pendingLimit).map { offset in
            request(
                fireDate: .now.addingTimeInterval(
                    (48 * 3_600) + TimeInterval(offset * 60)
                )
            )
        }
        let center = FakeNotificationCenter(
            pending: existing,
            pendingLimit: NotificationScheduler.pendingLimit
        )
        let scheduler = NotificationScheduler(center: center)
        let urgent = Item(
            type: .task,
            title: "Sooner than the full queue",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )

        await scheduler.schedule(urgent)

        let snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.count == NotificationScheduler.pendingLimit)
        #expect(snapshot.pendingTitles.contains { identifier, title in
            identifier.hasPrefix(urgent.id.uuidString) && title == urgent.title
        })
    }

    @Test(.timeLimit(.minutes(1)))
    func nearerReminderRetainsTheDisplacedItemUntilCapacityReturns() async throws {
        let center = FakeNotificationCenter(
            pendingLimit: NotificationScheduler.pendingLimit
        )
        let scheduler = NotificationScheduler(center: center)
        let existingItems = (0..<NotificationScheduler.pendingLimit).map { offset in
            Item(
                type: .task,
                title: "Queued \(offset)",
                listId: ItemList.inboxId,
                due: .now.addingTimeInterval(
                    (48 * 3_600) + TimeInterval(offset * 60)
                ),
                reminder: Reminder(enabled: true)
            )
        }
        for item in existingItems {
            await scheduler.schedule(item)
        }
        let urgent = Item(
            type: .task,
            title: "Urgent",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )

        await scheduler.schedule(urgent)
        var snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.count == NotificationScheduler.pendingLimit)
        #expect(snapshot.pendingTitles.keys.contains {
            $0.hasPrefix(urgent.id.uuidString)
        })
        #expect(existingItems.contains { displaced in
            snapshot.pendingTitles.keys.contains {
                $0.hasPrefix(displaced.id.uuidString)
            } == false
        })

        await scheduler.cancel(urgent.id)
        try await Task.sleep(for: .milliseconds(700))

        snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.count == NotificationScheduler.pendingLimit)
        for item in existingItems {
            #expect(snapshot.pendingTitles.keys.contains {
                $0.hasPrefix(item.id.uuidString)
            })
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func omittedLaterReminderRetriesAfterAnotherSlotIsFreed() async throws {
        let existing = (0..<NotificationScheduler.pendingLimit).map { offset in
            request(
                fireDate: .now.addingTimeInterval(
                    3_600 + TimeInterval(offset * 60)
                )
            )
        }
        let center = FakeNotificationCenter(
            pending: existing,
            pendingLimit: NotificationScheduler.pendingLimit
        )
        let scheduler = NotificationScheduler(center: center)
        let later = Item(
            type: .task,
            title: "Waiting for a slot",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(7 * 24 * 3_600),
            reminder: Reminder(enabled: true)
        )

        await scheduler.schedule(later)
        var snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.keys.contains {
            $0.hasPrefix(later.id.uuidString)
        } == false)

        await center.removePendingRequests(
            withIdentifiers: [try #require(existing.first?.identifier)]
        )
        try await Task.sleep(for: .milliseconds(700))

        snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.count == NotificationScheduler.pendingLimit)
        #expect(snapshot.pendingTitles.contains { identifier, title in
            identifier.hasPrefix(later.id.uuidString) && title == later.title
        })
    }

    @Test func newlyFiredReplacementIsNotClearedAsStaleHistory() async {
        let center = FakeNotificationCenter(deliversNextAddedRequest: true)
        let scheduler = NotificationScheduler(center: center)
        let item = Item(
            type: .task,
            title: "Boundary fire",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )

        await scheduler.schedule(item)

        let snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.keys.contains {
            $0.hasPrefix(item.id.uuidString)
        } == false)
        #expect(snapshot.deliveredIdentifiers.contains {
            $0.hasPrefix(item.id.uuidString)
        })
    }

    @Test func predecessorFiringWhileItsReplacementSettlesRemainsDelivered() async {
        let id = UUID()
        let oldIdentifier = id.uuidString
        let old = UNNotificationRequest(
            identifier: oldIdentifier,
            content: UNMutableNotificationContent(),
            trigger: nil
        )
        let center = FakeNotificationCenter(
            pending: [old],
            deliversRemovedRequests: true
        )
        let scheduler = NotificationScheduler(center: center)
        var replacement = Item(
            id: id,
            type: .task,
            title: "Future replacement",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )
        replacement.modifiedAt = .now.addingTimeInterval(1)

        await scheduler.schedule(replacement)
        try? await Task.sleep(for: .milliseconds(50))

        let snapshot = await center.snapshot()
        #expect(snapshot.deliveredIdentifiers.contains(oldIdentifier))
        #expect(snapshot.pendingTitles.contains { identifier, title in
            identifier.hasPrefix(id.uuidString)
                && identifier != oldIdentifier
                && title == replacement.title
        })
    }

    @Test func replacementFiringBeforePendingVerificationIsNotRetried() async {
        let center = FakeNotificationCenter(deliversAddedOnPendingQuery: true)
        let scheduler = NotificationScheduler(center: center)
        let item = Item(
            type: .task,
            title: "Immediate boundary fire",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )

        await scheduler.schedule(item)
        try? await Task.sleep(for: .milliseconds(600))

        let snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.keys.contains {
            $0.hasPrefix(item.id.uuidString)
        } == false)
        #expect(snapshot.deliveredIdentifiers.filter {
            $0.hasPrefix(item.id.uuidString)
        }.count == 1)
    }









    @Test func reconciliationPreservesRelevantDeliveredNotifications() async {
        let overdueId = UUID()
        var overdue = Item(
            id: overdueId,
            type: .task,
            title: "Already delivered",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(-3_600),
            reminder: Reminder(enabled: true)
        )
        overdue.done = false
        let future = Item(
            type: .task,
            title: "Moved into the future",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )
        let staleId = UUID()
        let overduePending = UNNotificationRequest(
            identifier: overdueId.uuidString,
            content: UNMutableNotificationContent(),
            trigger: nil
        )
        let center = FakeNotificationCenter(
            pending: [overduePending],
            delivered: [
                overdueId.uuidString,
                future.id.uuidString,
                staleId.uuidString,
                "\(staleId.uuidString).wd.3"
            ]
        )
        let scheduler = NotificationScheduler(center: center)

        await scheduler.reconcile([overdue, future])

        let snapshot = await center.snapshot()
        #expect(snapshot.deliveredIdentifiers.contains(overdueId.uuidString))
        #expect(!snapshot.deliveredIdentifiers.contains(future.id.uuidString))
        #expect(!snapshot.deliveredIdentifiers.contains(staleId.uuidString))
        #expect(!snapshot.deliveredIdentifiers.contains("\(staleId.uuidString).wd.3"))
        #expect(snapshot.pendingTitles[overdueId.uuidString] == nil,
                "overdue delivered history must not preserve a stale pending request")
        #expect(snapshot.pendingTitles.first {
            $0.key.hasPrefix(future.id.uuidString)
        }?.value == future.title)
    }

    @Test func reconciliationReplacesPendingStateAndRemovesStaleRequests() async {
        let staleId = UUID()
        let staleRequest = UNNotificationRequest(
            identifier: staleId.uuidString,
            content: UNMutableNotificationContent(),
            trigger: nil
        )
        let center = FakeNotificationCenter(pending: [staleRequest])
        let scheduler = NotificationScheduler(center: center)
        let upcoming = Item(
            type: .task,
            title: "Durable upcoming reminder",
            listId: ItemList.inboxId,
            due: .now.addingTimeInterval(3_600),
            reminder: Reminder(enabled: true)
        )

        await scheduler.reconcile([upcoming])

        let snapshot = await center.snapshot()
        #expect(snapshot.pendingTitles.first {
            $0.key.hasPrefix(upcoming.id.uuidString)
        }?.value == upcoming.title)
        #expect(snapshot.pendingTitles[staleId.uuidString] == nil)
    }
}
