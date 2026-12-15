import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Lists

struct SidebarSelectionTests {
    private func selection(_ chosen: SidebarSelection?, lists: [ItemList],
                           pins: [SmartList] = [.today, .scheduled],
                           choosingDestination: Bool = false) -> SidebarSelection {
        SidebarSelection.resolved(chosen, in: lists, defaultList: .makeInbox(),
                                  visible: pins, choosingDestination: choosingDestination)
    }

    @Test func keepsSelectionWhileListsChangeAndRecoversAfterDeletion() {
        let inbox = ItemList.makeInbox()
        var trips = ItemList(id: "trips", name: "Trips", icon: "suitcase", color: .orange,
                             createdAt: .now, modifiedAt: .now, position: 1)
        #expect(selection(nil, lists: [trips, inbox]) == .list(inbox.id))
        #expect(selection(.list(trips.id), lists: [inbox, trips]) == .list(trips.id))
        trips.name = "Bookings"
        trips.parentId = inbox.id
        #expect(selection(.list(trips.id), lists: [inbox, trips]) == .list(trips.id))
        trips.deletedAt = .now
        #expect(selection(.list(trips.id), lists: [inbox, trips]) == .list(inbox.id))
        #expect(selection(.list(trips.id), lists: [inbox]) == .list(inbox.id))
        #expect(selection(.list(trips.id), lists: []) == .smart(.today))
    }

    @Test func directOpeningsDoNotRequireRepinningASmartList() {
        let lists = [ItemList.makeInbox()]
        #expect(selection(.unpinned(.notes), lists: lists, pins: []) == .unpinned(.notes))
        #expect(selection(.unpinned(.notes), lists: lists, pins: [.notes]) == .smart(.notes))
        #expect(selection(.page(.today), lists: lists, pins: []) == .page(.today))
        #expect(selection(.page(.calendar), lists: lists, pins: []) == .page(.calendar))
        #expect(selection(.smart(.scheduled), lists: lists, pins: []) == .list(ItemList.inboxId))
    }

    @Test func hidesUnavailablePinsAndTrashDuringDestinationPicking() {
        let lists: [ItemList] = [.makeInbox()]
        #expect(selection(.smart(.scheduled), lists: lists) == .smart(.scheduled))
        #expect(selection(.smart(.scheduled), lists: lists, pins: [.today]) == .list("inbox"))
        #expect(selection(.recentlyDeleted, lists: lists) == .recentlyDeleted)
        #expect(selection(.recentlyDeleted, lists: lists, choosingDestination: true) == .list("inbox"))
        #expect(selection(nil, lists: [], pins: []) == .smart(.all))
    }
}

@MainActor
struct NavigationTitleColorTests: HostedViewTests {
    @Test func pinnedTilesUseTheResolvedColoursInASidebar() async throws {
        let pins: [SmartList] = [.today, .scheduled, .reminders, .notes, .flagged, .all]
        for scheme in [ColorScheme.light, .dark] {
            let tiles = LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                ForEach(pins, id: \.self) { pin in
                    SmartListTile(smartList: pin, count: pin == .today ? 3 : 12)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(.systemGroupedBackground))
            try await render(tiles, name: "pinned-\(scheme == .dark ? "dark" : "light")",
                             width: 340, height: 290, scheme: scheme)
        }
    }

    @Test func lightAndDarkTitlesKeepReadableContrastWithoutRecolouringLegibleTints() throws {
        typealias RGB = NavigationTitleColor.RGB
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let base = try #require(RGB(UIColor.systemBackground.resolvedColor(with: traits))).luminance
            for large in [true, false] {
                let minimum = large ? 3.0 : 4.5
                for accent in ListsTokens.listColorPalette {
                    let input = UIColor(ListsTokens.listColor(accent))
                    let color = NavigationTitleColor.adaptive(input, large: large).resolvedColor(with: traits)
                    let resolved = input.resolvedColor(with: traits)
                    let original = try #require(RGB(resolved))
                    let adjusted = try #require(RGB(color))
                    #expect(adjusted.contrast(with: base) >= minimum)
                    if original.contrast(with: base) >= minimum { #expect(color.isEqual(resolved)) }
                }
            }
        }
    }

    @Test func tileLabelsAndCountsStayLegibleOnTheirOwnFill() throws {
        typealias RGB = NavigationTitleColor.RGB
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.accessibilityContrast = contrast }
                let base = try #require(RGB(UIColor.systemGroupedBackground.resolvedColor(with: traits)))
                for list in SmartList.allCases {
                    let tint = UIColor(ListsTokens.smartColor(list))
                    let color = try #require(RGB(tint.resolvedColor(with: traits)))
                    let fill = base.mixed(with: color, amount: SmartListTile.fillOpacity)
                    for icon in [false, true] {
                        let ink = SmartListTile.ink(for: tint, icon: icon).resolvedColor(with: traits)
                        let value = try #require(RGB(ink))
                        let minimum = contrast == .high ? 7.0 : (icon ? 3.0 : 4.5)
                        #expect(value.contrast(with: fill.luminance) >= minimum)
                    }
                }
            }
        }
        #expect(SmartListTile(smartList: .today, count: 0).count == nil)
        #expect(SmartListTile(smartList: .notes, count: 2).count == 2)
        #expect(SmartListTile(smartList: .notes, count: 2, hideCount: true).count == nil)
    }
}
