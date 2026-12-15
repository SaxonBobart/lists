import SnapshotTesting
import SwiftUI
import XCTest
@testable import Lists

@MainActor final class WidgetSnapshotTests: XCTestCase {
    private var dates: CalendarWidgetDates {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_AU")
        calendar.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        calendar.firstWeekday = 2
        let first = calendar.date(from: DateComponents(year: 2026, month: 8, day: 16))!
        return CalendarWidgetDates(date: first, calendar: calendar)
    }

    func testCalendarAndShortcuts() {
        let content = VStack(spacing: 20) {
            HStack(spacing: 30) {
                CalendarWidgetFace(dates: dates, layout: .month).frame(width: 126, height: 126)
                CalendarWidgetFace(dates: dates, layout: .date, fullColor: false).frame(width: 126, height: 126)
            }
            CalendarWidgetFace(dates: dates, layout: .shortcuts).frame(width: 306, height: 126)
        }
        .environment(\.locale, Locale(identifier: "en_AU"))
        .background { Color(.systemBackground) }
        assertSnapshot(of: content, as: .image(layout: .fixed(width: 330, height: 300),
                                              traits: SnapshotEnvironment.fixedLightTraits))
    }

    func testMonochromeAndLockScreen() {
        let content = VStack(spacing: 20) {
            HStack(spacing: 30) {
                CalendarWidgetFace(dates: dates, layout: .month, fullColor: false)
                    .frame(width: 126, height: 126)
                CalendarWidgetFace(dates: dates, layout: .month, fullColor: false)
                    .dynamicTypeSize(.accessibility2)
                    .frame(width: 126, height: 126)
            }
            HStack(spacing: 40) {
                CalendarWidgetFace(dates: dates, layout: .rectangular, fullColor: false)
                    .frame(width: 150, height: 60)
                CalendarWidgetFace(dates: dates, layout: .circular, fullColor: false)
                    .frame(width: 50, height: 50)
            }
        }
        .environment(\.locale, Locale(identifier: "en_AU"))
        .background { Color.black }
        assertSnapshot(of: content, as: .image(layout: .fixed(width: 330, height: 230),
                                              traits: SnapshotEnvironment.fixedDarkTraits))
    }
}
