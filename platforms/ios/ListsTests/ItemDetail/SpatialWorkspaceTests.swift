#if os(visionOS)
import SwiftUI
import Testing
@testable import Lists

@MainActor @Suite(.serialized)
struct SpatialWorkspaceTests {
    /// A spatial keyboard can't host an iPhone input accessory. Exercise the
    /// actual text views and commands, including the shared bar in a table.
    @Test func makingNotesAndEditingTableCellsUsesTheSameTools() async throws {
        let store = try await TestStore.seeded()
        let note = Item(type: .note, title: "A day at the coast",
                        body: "## Packing\nSun cream\n\n| Time | Plan |\n| --- | --- |\n| 9 am | Ferry |\n",
                        listId: ItemList.inboxId)
        try await store.add(note)
        try await host(ItemDetailSheet(item: note, store: store), name: "document") { page in
            let title = try #require(self.field("document.title", in: page))
            let body = try #require(self.field("document.body", in: page))
            #expect(title.editingBar == nil)
            #expect(title.accessibilityLabel == String(localized: "Title"))
            #expect(body.accessibilityLabel == String(localized: "Notes"))
            #expect(!body.isFirstResponder)
            #expect(body.becomeFirstResponder())
            let location = (body.text as NSString).range(of: "Sun cream")
            #expect(location.location != NSNotFound)
            body.selectedRange = NSRange(location: location.location, length: 0)
            try await Task.sleep(for: .milliseconds(350))
            let tools = try #require(body.editingBar as? MarkdownReminderToolbar)
            #expect(tools.window != nil)
            let checklist = try #require(self.button("markdown.toolbar.task", in: tools))
            #expect(checklist.bounds.height >= 60 && checklist.bounds.width >= 60)
            checklist.sendActions(for: .touchUpInside)
            try await Task.sleep(for: .milliseconds(300))
            #expect(body.text.contains("- [ ] Sun cream"))
            let cell = try #require(self.field("markdown.table.cell.1.1", in: page))
            #expect(cell.editingBar === tools)
            #expect(cell.becomeFirstResponder())
            cell.selectedRange = NSRange(location: cell.text.utf16.count, length: 0)
            cell.insertText(" ticket")
            try await Task.sleep(for: .milliseconds(500))
            #expect(tools.window != nil)
            #expect(cell.text.contains("Ferry ticket"))
            #expect(body.text.contains("Ferry ticket"))
            page.endEditing(true)
            try await Task.sleep(for: .milliseconds(850))
            let edited = try #require(store.item(note.id))
            #expect(edited.body.contains("Ferry ticket"))
            #expect(edited.body.contains("- [ ] Sun cream"))
        }
    }

    @Test func calendarAndCaptureRenderWithSpatialControls() async throws {
        let store = try await TestStore.seeded()
        let suite = "SpatialWorkspace-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = CalendarPreferences(defaults: defaults)
        preferences.setOpeningView(.month, for: "trip")
        let date = Calendar.current.startOfDay(for: .now).addingTimeInterval(9 * 3600)
        try await store.add(Item(type: .event, title: "Ferry", listId: ItemList.inboxId,
                                 due: date, end: date.addingTimeInterval(3600)))
        let calendar = CalendarPlannerView(store: store, items: store.items, preferences: preferences,
                                           surfaceKey: "trip", tint: ListsTokens.smartColor(.scheduled),
                                           defaultListId: ItemList.inboxId,
                                           defaultSection: nil, defaultNewItemType: .task)
        try await host(NavigationStack { calendar }, name: "calendar") { _ in
            #expect(preferences.viewKind(for: "trip", default: .year) == .month)
        }
        let task = Item(type: .task, title: "Pack a picnic", body: "Bring the blanket.", listId: ItemList.inboxId,
                        due: Calendar.current.startOfDay(for: date), dueAllDay: true, flagged: true)
        try await store.add(task)
        let today = TodayView(store: store, defaultNewItemType: .task, moveSession: ItemMoveSession(),
                              documentLinkSession: DocumentLinkSession())
        try await host(NavigationStack { today }, name: "today") { page in
            // The accessible SwiftUI button lives inside a hosting cell.
            // Follow the diffable data source to verify the visible row.
            let row = self.collections(in: page).compactMap { list -> UICollectionViewCell? in
                guard let data = list.dataSource as? UICollectionViewDiffableDataSource<SmartListGroup, SmartListRow>,
                      let path = data.indexPath(for: .item(id: task.id, indent: 0)) else { return nil }
                return list.cellForItem(at: path)
            }.first
            let cell = try #require(row)
            #expect(cell.window != nil && cell.bounds.height >= 60)
        }
        try await host(QuickCaptureSheet(store: store, defaultNewItemType: .note), name: "capture") { page in
            let title = try #require(self.field("quickcapture.title", in: page))
            let body = try #require(self.field("quickcapture.body", in: page))
            #expect(title.becomeFirstResponder())
            title.insertText("Before we go\nCheck the tide")
            try await Task.sleep(for: .milliseconds(250))
            #expect(title.text == "Before we go")
            #expect(body.text == "Check the tide")
            #expect(body.editingBar is MarkdownReminderToolbar)
        }
    }

    private func collections(in root: UIView) -> [UICollectionView] {
        if let view = root as? UICollectionView { return [view] }
        return root.subviews.flatMap(collections(in:))
    }

    private func field(_ id: String, in root: UIView) -> ListsEditingTextView? {
        if root.accessibilityIdentifier == id, let view = root as? ListsEditingTextView { return view }
        for subview in root.subviews {
            if let found = field(id, in: subview) { return found }
        }
        return nil
    }

    private func button(_ id: String, in root: UIView) -> UIButton? {
        if let view = root as? UIButton, view.accessibilityIdentifier == id { return view }
        for subview in root.subviews {
            if let found = button(id, in: subview) { return found }
        }
        return nil
    }

    private func host(_ view: some View, name: String, inspect: (UIView) async throws -> Void) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        try await Task.sleep(for: .milliseconds(800))
        controller.view.layoutIfNeeded()
        #expect(controller.view.bounds.width > 0 && controller.view.bounds.height > 0)
        try await inspect(controller.view)
        let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        try #require(image.pngData()).write(to: TestStore.renderingDirectory.appendingPathComponent("lists-audit-vision-" + name + ".png"))
    }
}
#endif
