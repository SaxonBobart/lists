import Foundation
import Testing
@testable import Lists

/// Persisted auto-list order is de-duplicated on read so corrupt UserDefaults
/// cannot make a SmartList appear twice in the Edit Pinned Lists screen.
@MainActor
struct AutoListPreferencesTests {

    private func freshDefaults() -> (UserDefaults, String) {
        let name = "AutoListPrefsTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    @Test func duplicateOrderEntriesAreDeduplicated() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["today", "scheduled", "today", "flagged", "scheduled"],
                     forKey: "lists.autolists.order.v1")

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(prefs.order.count == Set(prefs.order).count, "no SmartList appears twice")
        #expect(Set(prefs.order) == Set(AutoListPreferences.defaultOrder),
                "every active smart list is present exactly once")
        #expect(Array(prefs.order.prefix(3)) == [.today, .scheduled, .flagged],
                "first-seen order of the stored prefix is preserved")
    }

    @Test func unknownOrderEntriesAreDroppedNotDuplicated() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["bogus", "today", "garbage"], forKey: "lists.autolists.order.v1")

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(prefs.order.first == .today, "known ids survive; unknown ids are dropped")
        #expect(Set(prefs.order) == Set(AutoListPreferences.defaultOrder))
        #expect(prefs.order.count == AutoListPreferences.defaultOrder.count)
    }

    @Test func emptyOrderFallsBackToDefault() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(prefs.order == AutoListPreferences.defaultOrder)
    }

    @Test func defaultNewItemTypePersists() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let prefs = AutoListPreferences(defaults: defaults)
        prefs.defaultNewItemType = .event

        #expect(AutoListPreferences(defaults: defaults).defaultNewItemType == .event)
    }

    @Test func invalidDefaultNewItemTypeFallsBackToTask() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("bookmark", forKey: "lists.newitem.defaultType.v1")

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(prefs.defaultNewItemType == .task)
    }

    @Test func oldAssignedTileRawValueIsDroppedFromStoredPreferences() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["today", "assigned", "scheduled"], forKey: "lists.autolists.order.v1")
        defaults.set(["assigned"], forKey: "lists.autolists.hidden.v1")

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(!prefs.order.map(\.rawValue).contains("assigned"))
        #expect(!prefs.visible.map(\.rawValue).contains("assigned"))
        #expect(prefs.hidden == [.notes])
    }

    @Test func oldUrgentTileRawValueMigratesToAlarms() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["today", "urgent", "scheduled"], forKey: "lists.autolists.order.v1")
        defaults.set(["urgent"], forKey: "lists.autolists.hidden.v1")

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(Array(prefs.order.prefix(3)) == [.today, .alarms, .scheduled])
        #expect(prefs.hidden == [.alarms, .notes])
        #expect(!prefs.visible.contains(.alarms))
    }

    @Test func calendarAndScheduledMergeAtTheirEarliestPosition() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(
            ["today", "calendar", "flagged", "scheduled", "all"],
            forKey: "lists.autolists.order.v1"
        )

        let prefs = AutoListPreferences(defaults: defaults)

        #expect(Array(prefs.order.prefix(3)) == [.today, .scheduled, .flagged])
        #expect(prefs.order.filter { $0 == .scheduled }.count == 1)
        let stored = defaults.stringArray(forKey: "lists.autolists.order.v1") ?? []
        #expect(!stored.contains("calendar"))
    }

    @Test func mergedScheduledIsHiddenOnlyWhenBothLegacyTilesWereHidden() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["calendar", "scheduled"], forKey: "lists.autolists.order.v1")
        defaults.set(["calendar"], forKey: "lists.autolists.hidden.v1")
        #expect(!AutoListPreferences(defaults: defaults).hidden.contains(.scheduled))

        defaults.set(["calendar", "scheduled"], forKey: "lists.autolists.order.v1")
        defaults.set(["calendar", "scheduled"], forKey: "lists.autolists.hidden.v1")
        #expect(AutoListPreferences(defaults: defaults).hidden.contains(.scheduled))
    }

    @Test func mergedScheduledRemainsVisibleWhenOnlyScheduledWasHiddenWithDefaultOrder() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["scheduled"], forKey: "lists.autolists.hidden.v1")

        let migrated = AutoListPreferences(defaults: defaults)

        #expect(!migrated.hidden.contains(.scheduled))
        migrated.setHidden(.scheduled, true)
        #expect(AutoListPreferences(defaults: defaults).hidden.contains(.scheduled))
    }

    @Test func freshHomeStartsWithSixPinsAndRestoresEdits() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AutoListPreferences(defaults: defaults)
        #expect(prefs.visible == [.today, .scheduled, .reminders, .notes, .flagged, .all])
        #expect(prefs.unpinned == [.completed, .tags, .alarms])
        prefs.setHidden(.completed, false)
        prefs.setHidden(.reminders, true)
        let reopened = AutoListPreferences(defaults: defaults)
        #expect(reopened.visible == [.today, .scheduled, .notes, .flagged, .all, .completed])
        #expect(reopened.unpinned == [.reminders, .tags, .alarms])
    }

    @Test func previousPinOrderAndChoicesSurviveTheNewNotesDestination() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let order: [SmartList] = [.alarms, .flagged, .scheduled, .today, .all, .reminders, .tags, .completed]
        defaults.set(true, forKey: "lists.autolists.mergedCalendarIntoScheduled.v1")
        defaults.set(order.map(\.rawValue), forKey: "lists.autolists.order.v1")
        defaults.set(["scheduled", "tags"], forKey: "lists.autolists.hidden.v1")
        let prefs = AutoListPreferences(defaults: defaults)
        #expect(prefs.visible == [.alarms, .flagged, .today, .all, .reminders, .completed])
        #expect(prefs.unpinned == [.scheduled, .tags, .notes])
        prefs.setHidden(.notes, false)
        #expect(AutoListPreferences(defaults: defaults).visible.last == .notes)
    }

    @Test func notesDefaultToRecentEditsWithoutReorderingAnyOtherList() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = ListViewPreferences(defaults: defaults)
        let key = "smart:notes"
        #expect(prefs.sort(for: key) == .modified)
        #expect(prefs.sortDirection(for: key) == .descending)
        #expect(prefs.sort(for: "smart:reminders") == .manual)
        #expect(prefs.sort(for: "notes") == .manual)
        prefs.setSort(.alphabetical, for: key)
        #expect(prefs.sortDirection(for: key) == .ascending)
        prefs.setSortDirection(.descending, for: key)
        let reopened = ListViewPreferences(defaults: defaults)
        #expect(reopened.sort(for: key) == .alphabetical)
        #expect(reopened.sortDirection(for: key) == .descending)
    }
}
