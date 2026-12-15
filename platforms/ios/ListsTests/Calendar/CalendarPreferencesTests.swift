import Foundation
import Testing
@testable import Lists

@MainActor
struct CalendarPreferencesTests {
    @Test func monthLayoutsPersistWithoutChangingDayLayout() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = CalendarPreferences(defaults: defaults)
        #expect(preferences.monthLayout(for: "work") == .list)
        preferences.setViewKind(.twoDay, for: "work")
        preferences.setMonthLayout(.details, for: "work")
        preferences.setViewKind(.month, for: "work")
        let restored = CalendarPreferences(defaults: defaults)
        #expect(restored.monthLayout(for: "work") == .details)
        #expect(restored.dayLayout(for: "work") == .twoDay)
        #expect(restored.monthLayout(for: "other") == .list)
    }

    @Test func stackedMonthRetainsTheListAndDayChoicesAndLeavesLegacyMarkersAlone() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = CalendarPreferences(defaults: defaults)
        preferences.setViewKind(.day, for: "planning")
        preferences.setMonthLayout(.stacked, for: "planning")
        preferences.setMonthDensity(.details, for: "planning")
        let restored = CalendarPreferences(defaults: defaults)
        #expect(restored.monthLayout(for: "planning") == .stacked)
        #expect(restored.monthDensity(for: "planning") == .details)
        #expect(restored.dayLayout(for: "planning") == .day)
        #expect(restored.monthLayout(for: "other") == .list)
        #expect(CalendarMonthDensity(rawValue: "stacked") == .compact)
        #expect(CalendarMonthSpace.barCount(entries: 0, rowHeight: 84, caption: 15) == 0)
        #expect(CalendarMonthSpace.barCount(entries: 4, rowHeight: 84, caption: 15) == 4)
        #expect(CalendarMonthSpace.barCount(entries: 12, rowHeight: 84, caption: 15) == 3)
        #expect(CalendarMonthSpace.barCount(entries: 12, rowHeight: 126, caption: 15) == 8)
    }

    @Test func defaultsFavorAQuietUsefulCalendar() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let preferences = CalendarPreferences(defaults: defaults)

        #expect(preferences.recurrenceVisibility == .nextOccurrence)
        #expect(preferences.showTasks)
        #expect(preferences.showEvents)
        #expect(preferences.showNotes)
        #expect(preferences.showCompletedItems)
        #expect(!preferences.showCompletedHistory)
        #expect(!preferences.showMissedHistory)
        #expect(preferences.showWeekends)
        #expect(!preferences.showWeekNumbers)
    }

    @Test func legacyCalendarSurfaceAndBarsMigrateWithoutOverwritingScheduled() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(
            ["smart:calendar": "week", "smart:scheduled": "month"],
            forKey: "lists.calendar.viewKinds.v1"
        )
        defaults.set(
            ["smart:calendar": "stacked"],
            forKey: "lists.calendar.monthDensities.v1"
        )

        let preferences = CalendarPreferences(defaults: defaults)

        #expect(preferences.viewKind(for: "smart:scheduled") == .month)
        #expect(preferences.monthDensity(for: "smart:scheduled") == .compact)
        #expect(CalendarMonthDensity(rawValue: "stacked") == .compact)
        let storedViews = defaults.dictionary(forKey: "lists.calendar.viewKinds.v1")
        #expect(storedViews?["smart:calendar"] == nil)
    }

    @Test func projectionAndSurfaceChoicesPersist() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let preferences = CalendarPreferences(defaults: defaults)
        preferences.recurrenceVisibility = .visibleRange
        preferences.showNotes = false
        preferences.showCompletedHistory = true
        preferences.setListHidden("private", true)
        preferences.setViewKind(.week, for: "global")
        preferences.setMonthDensity(.compact, for: "global")

        let restored = CalendarPreferences(defaults: defaults)
        #expect(restored.recurrenceVisibility == .visibleRange)
        #expect(!restored.showNotes)
        #expect(restored.showCompletedHistory)
        #expect(restored.hiddenListIds == ["private"])
        #expect(restored.viewKind(for: "global") == .twoDay)
        #expect(restored.monthDensity(for: "global") == .compact)
    }

    @Test func legacyThreeDayPreferenceMigratesToTwoDays() throws {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(
            ["smart:scheduled": "threeDay"],
            forKey: "lists.calendar.viewKinds.v1"
        )

        let preferences = CalendarPreferences(defaults: defaults)

        #expect(preferences.viewKind(for: "smart:scheduled") == .twoDay)
        let stored = defaults.dictionary(forKey: "lists.calendar.viewKinds.v1")
        #expect(stored?["smart:scheduled"] as? String == "twoDay")
        #expect(try JSONDecoder().decode(CalendarViewKind.self, from: Data("\"threeDay\"".utf8)) == .twoDay)
        #expect(CalendarViewKind.week.compactPhoneValue == .twoDay)
        #expect(CalendarViewKind.month.compactPhoneValue == .month)
    }

    @Test func navigationRestoresDayLayoutThroughParentLevels() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = CalendarPreferences(defaults: defaults)
        #expect(preferences.viewKind(for: "new") == .year)
        preferences.setViewKind(.list, for: "new")
        preferences.setViewKind(.month, for: "new")
        preferences.setViewKind(.year, for: "new")
        let restored = CalendarPreferences(defaults: defaults)
        #expect(restored.viewKind(for: "new") == .year)
        #expect(restored.dayLayout(for: "new") == .list)
        #expect(restored.dayLayout(for: "another") == .day)
    }

    @Test func allLegacyLayoutsMapToTheirNavigationLevel() {
        for kind in CalendarViewKind.allCases {
            let state = CalendarNavigationState(legacy: kind)
            #expect(state.viewKind == kind.adaptiveValue)
            #expect(state.level == (kind == .year ? .year : kind == .month ? .month : .day))
        }
    }

    @Test func monthOpeningDefaultIgnoresLastNavigationLevel() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = CalendarPreferences(defaults: defaults)
        preferences.setViewKind(.list, for: "scheduled")
        #expect(preferences.openingView(for: "scheduled") == .month)
        preferences.applyOpeningView(for: "scheduled")
        #expect(preferences.viewKind(for: "scheduled") == .month)
        preferences.applyOpeningView(for: "new")
        #expect(preferences.viewKind(for: "new") == .month)
    }

    @Test(arguments: CalendarOpeningView.allCases)
    func explicitOpeningDefaultPersistsAndAppliesOnReentry(_ choice: CalendarOpeningView) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = CalendarPreferences(defaults: defaults)
        preferences.setViewKind(.list, for: "scheduled")
        preferences.setOpeningView(choice, for: "scheduled")
        // Changing the setting does not jump a calendar already on screen.
        #expect(preferences.viewKind(for: "scheduled") == .list)
        let restored = CalendarPreferences(defaults: defaults)
        restored.applyOpeningView(for: "scheduled")
        #expect(restored.viewKind(for: "scheduled") == choice.viewKind)
        restored.setViewKind(.month, for: "scheduled")
        #expect(restored.viewKind(for: "scheduled") == .month)
        restored.applyOpeningView(for: "scheduled")
        #expect(restored.viewKind(for: "scheduled") == choice.viewKind)
        restored.applyOpeningView(for: "another")
        #expect(restored.viewKind(for: "another") == CalendarViewKind.month)
    }

    @Test(arguments: [CalendarViewKind.day, .twoDay, .list])
    func backWalksLevelsWithoutLosingTheDayLayout(_ kind: CalendarViewKind) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = CalendarPreferences(defaults: defaults)
        preferences.setViewKind(kind, for: "scheduled")
        preferences.goToParent(for: "scheduled")
        #expect(preferences.viewKind(for: "scheduled") == .month)
        preferences.goToParent(for: "scheduled")
        #expect(preferences.viewKind(for: "scheduled") == .year)
        #expect(preferences.dayLayout(for: "scheduled") == kind)
        #expect(CalendarViewKind.year.parentViewKind == nil)
    }

    private func freshDefaults() -> (UserDefaults, String) {
        let name = "CalendarPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }
}
