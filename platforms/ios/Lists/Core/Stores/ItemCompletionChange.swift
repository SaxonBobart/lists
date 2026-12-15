import Foundation

/// A short-lived receipt for a completion initiated from another document.
/// Undo restores only the fields changed by the toggle. A second tap on a
/// repeating task would complete its next occurrence instead of undoing it.
struct ItemCompletionChange: Identifiable, Sendable {
    struct Unavailable: LocalizedError {
        var errorDescription: String? { "This item or its schedule changed. Open it to check its current state." }
    }

    let id = UUID()
    let itemID: UUID
    let title: String
    let wasDone: Bool
    private let before: Fields
    private let after: Fields

    init(original: Item, updated: Item) {
        itemID = original.id
        title = original.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        wasDone = original.done
        before = Fields(original)
        after = Fields(updated)
    }

    func undoing(in current: Item, now: Date) throws -> Item {
        guard current.id == itemID, current.deletedAt == nil, Fields(current) == after else { throw Unavailable() }
        var copy = current
        copy.done = before.done
        copy.completedAt = before.completedAt
        copy.due = before.due
        copy.end = before.end
        copy.recurrenceOccurrences = before.occurrences
        if let snooze = before.snooze, snooze.date(for: copy) != nil {
            copy.reminder?.snooze = snooze
        }
        copy.modifiedAt = now
        return copy
    }

    private struct Fields: Sendable, Equatable {
        let type: Item.ItemType
        let completable: Bool
        let done: Bool
        let completedAt: Date?
        let due: Date?
        let end: Date?
        let allDay: Bool
        let timeZone: String?
        let recurrence: Recurrence?
        let occurrences: [RecurrenceOccurrence]
        let snooze: Reminder.Snooze?

        init(_ item: Item) {
            type = item.type
            completable = item.completable
            done = item.done
            completedAt = item.completedAt
            due = item.due
            end = item.end
            allDay = item.dueAllDay
            timeZone = item.dueTimeZone
            recurrence = item.recurrence
            occurrences = item.recurrenceOccurrences
            snooze = item.reminder?.snooze
        }
    }
}
