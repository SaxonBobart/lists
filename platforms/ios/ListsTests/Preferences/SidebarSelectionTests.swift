import Foundation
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
struct NavigationTitleColorTests {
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
}
