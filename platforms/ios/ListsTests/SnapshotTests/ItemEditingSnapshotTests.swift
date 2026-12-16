import SwiftUI
import SnapshotTesting
import XCTest
@testable import Lists

@MainActor final class ItemEditingSnapshotTests: XCTestCase {

    private var day: Date { Calendar.current.date(from: DateComponents(year: 2024, month: 7, day: 17))! }
    private func entry(_ title: String, type: Item.ItemType, hour: Double) -> CalendarEntry {
        let id = UUID()
        let start = day.addingTimeInterval(hour * 3600)
        return CalendarEntry(id: .init(itemId: id, source: .current, scheduledAt: start, occurrenceId: nil),
            itemId: id, title: title, type: type, listId: "inbox", section: nil, start: start,
            end: type == .event ? start.addingTimeInterval(3600) : start, isAllDay: false, status: .open,
            isCompletable: type == .task, priority: .high, flagged: true, hasRecurrence: true,
            reminderEnabled: true, alarmEnabled: true)
    }
    private func cards(width: CGFloat, larger: Bool = false) -> some View {
        let event = entry("Design review", type: .event, hour: 9)
        let task = entry("Prepare review notes", type: .task, hour: 9)
        let index = CalendarEntryIndex(entries: [event, task], interval: DateInterval(start: day, duration: 86400), calendar: .current)
        let targets = CalendarTimelineGeometry.targets(days: [day], index: index, width: width, calendar: .current, markerHeight: larger ? 88 : 44)
        return VStack(spacing: 20) {
            CalendarTimelineCanvas(days: [day], targets: targets, preview: nil,
                selection: targets.first(where: { $0.entry.type == .event })?.id,
                width: width, calendar: .current, tint: .blue, color: { _ in .blue },
                onOpen: { _ in }, onDuplicate: { _ in }, onAccessibleMove: { _, _ in }, onAccessibleResize: { _, _, _ in })
                .offset(y: -CalendarTimelineGeometry.y(minute: 8 * 60))
                .frame(height: larger ? 300 : 220, alignment: .top).clipped()
            CalendarAgendaEntryRow(entry: event, color: .blue, canToggle: false, onToggle: {}, onOpen: {}, onDuplicate: {})
                .padding(.horizontal, 16)
            CalendarAgendaEntryRow(entry: task, color: .blue, canToggle: true, onToggle: {}, onOpen: {}, onDuplicate: {})
                .padding(.horizontal, 16)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.systemBackground))
        .dynamicTypeSize(larger ? .accessibility1 : .large)
    }
    func testSelectedEventAndTimedTask_Narrow() {
        assertSnapshot(of: cards(width: 393), as: .image(layout: .fixed(width: 393, height: 450), traits: SnapshotEnvironment.fixedDarkTraits))
    }
    func testSelectedEventAndTimedTask_Wide() {
        assertSnapshot(of: cards(width: 768), as: .image(layout: .fixed(width: 768, height: 450), traits: SnapshotEnvironment.fixedLightTraits))
    }
    func testSelectedEventAndTimedTask_Accessibility() {
        assertSnapshot(of: cards(width: 393, larger: true), as: .image(layout: .fixed(width: 393, height: 700), traits: SnapshotEnvironment.fixedDarkTraits))
    }
    func testTaskReadyForFirstReminder() async throws {
        let store = try await TestStore.seeded()
        let item = Item(type: .task, title: "Book the campsite", listId: ItemList.inboxId)
        try await store.add(item)
        try await assertMountedPage(ItemDetailSheet(item: item, store: store))
    }

    func testScheduledEventReadingPage() async throws {
        let store = try await TestStore.seeded()
        let start = day.addingTimeInterval(9 * 3600)
        let event = Item(type: .event, title: "Meet at the trailhead", body: "## Directions\nTake the second entrance.",
                         listId: ItemList.inboxId, due: start, end: start.addingTimeInterval(5400),
                         priority: .high, flagged: true)
        try await store.add(event)
        try await assertMountedPage(ItemDetailSheet(item: event, store: store), style: .dark)
    }

    func testSavedNote() async throws {
        let store = try await TestStore.seeded()
        var note = Item(type: .note, title: "Weekend trip", listId: ItemList.inboxId)
        note.body = """
        Leave before breakfast and stop for coffee on the way.

        ## Packing
        - [ ] Camera
        - [x] Walking shoes

        ## Places to visit
        Take the coastal path at low tide.
        """
        try await store.add(note)
        try await assertMountedPage(ItemDetailSheet(item: note, store: store))
    }

    func testLinkedTaskAndList() async throws {
        let store = try await TestStore.seeded()
        let list = ItemList(id: "shop", name: "Groceries", icon: "cart", color: .teal,
                            createdAt: .now, modifiedAt: .now, position: 5)
        try await store.addList(list)
        for (index, title) in ["Lemons", "Olive oil", "Fresh basil", "Pasta"].enumerated() {
            try await store.add(Item(type: .task, title: title, listId: list.id, sortIndex: index))
        }
        var note = Item(type: .note, title: "Dinner on Saturday", listId: ItemList.inboxId)
        let task = Item(type: .task, title: "Check the guest list", listId: ItemList.inboxId)
        try await store.add(task)
        let itemLink = try XCTUnwrap(DocumentPreviewTarget.item(task.id)
            .markdown(from: note, items: store.items, lists: store.lists))
        let listLink = try XCTUnwrap(DocumentPreviewTarget.list(.init(id: list.id, viewID: nil))
            .markdown(from: note, items: store.items, lists: store.lists))
        note.body = """
        A late dinner in the garden.

        ## Before we shop
        \(itemLink)
        - [ ] Borrow an extra chair

        ## Ingredients
        \(listLink)

        Pick up bread on the way home.
        """
        try await store.add(note)
        try await assertMountedPage(ItemDetailSheet(item: note, store: store))
    }

    func testWideMarkdownTable() async throws {
        let store = try await TestStore.seeded()
        let note = Item(type: .note, title: "Trip options", body: """
        Compare direct trains before booking.

        | Station | Outbound | Return | Price | Ticket | Seat |
        | --- | --- | --- | ---: | --- | --- |
        | Central | 7:15 am | 4:30 pm | $62 | Adult | Aisle |
        | North | 8:15 am | 4:45 pm | $54 | Adult | Window |
        | Junction | 10:00 am | 6:30 pm | $49 | Flex | Aisle |

        ## Before leaving
        - [ ] Charge the camera
        - [ ] Pack lunch

        | Bag | Contents |
        | --- | --- |
        | Backpack | Snacks and water |
        | Carry-on | Clothing |

        Check the departing platform when we arrive.
        """, listId: ItemList.inboxId)
        try await store.add(note)
        try await assertMountedPage(ItemDetailSheet(item: note, store: store), style: .dark)
    }

    func testComparisonTable() async throws {
        let store = try await TestStore.seeded()
        var list = ItemList(id: "comparison", name: "Cars", icon: "car.fill", color: .teal,
                            createdAt: .now, modifiedAt: .now, position: 5)
        let distance = DatabaseField(name: "Odometer (km)", kind: .number)
        let price = DatabaseField(name: "Price", kind: .number)
        list.databaseFields = [distance, price]
        var view = DatabaseView()
        view.name = "Shortlist"
        view.columns = ["title", distance.key, price.key, "date"]
        list.databaseViews = [view]
        try await store.addList(list)
        for (index, title) in ["2020 i30", "2019 Corolla", "2017 Mazda 3", "2016 Swift"].enumerated() {
            var car = Item(type: .note, title: title, listId: list.id, sortIndex: index)
            XCTAssertTrue(DatabaseSchema.set(String(54000 + index * 13000), field: distance, in: &car))
            XCTAssertTrue(DatabaseSchema.set(String(12950 - index * 650), field: price, in: &car))
            try await store.add(car)
        }
        try await assertMountedPage(NavigationStack {
            ListDetailView(store: store, list: list, autoListPrefs: AutoListPreferences(),
                           calendarPreferences: CalendarPreferences(),
                           openingView: DocumentListDestination(id: list.id, viewID: view.id))
        })
    }

    func testReadingOutline() async throws {
        let document = DocumentNavigatorSheet(
            currentItemId: UUID(), title: "Weekend trip",
            bodyText: "# Friday\n## Packing\n### Camera\n### Clothing\n## Train\n# Saturday\n## Places to visit",
            items: [], lists: [], documentFileNames: [:],
            onClose: {}, onSelectOutline: { _ in }, onOpenLink: { _ in },
            onOpenBacklink: { _ in }, onSelectFindResult: { _ in })
        try await assertMountedPage(document, style: .dark)
    }

    /// Render the actual document after TextKit and the glass toolbar have
    /// joined the window. A wait before mounting captures an empty body.
    private func assertMountedPage(_ page: some View, style: UIUserInterfaceStyle = .light,
                                   file: StaticString = #filePath, testName: String = #function,
                                   line: UInt = #line) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: page.transaction { $0.disablesAnimations = true })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.overrideUserInterfaceStyle = style
        host.traitOverrides.preferredContentSizeCategory = .large
        host.traitOverrides.userInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(1500))
        func focusedField(_ view: UIView) -> String? {
            if view.isFirstResponder, view is UITextView || view is UITextField {
                return view.accessibilityIdentifier ?? String(describing: type(of: view))
            }
            for child in view.subviews {
                if let field = focusedField(child) { return field }
            }
            return nil
        }
        XCTAssertNil(focusedField(window), "A reading page must not take focus on presentation.", file: file, line: line)
        let format = UIGraphicsImageRendererFormat(for: UITraitCollection(userInterfaceStyle: style))
        host.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        var strategy: Snapshotting<UIImage, UIImage> = .image
        let exact = strategy.diffing.diffV2
        strategy.diffing.diffV2 = { reference, rendered in
            guard let mismatch = exact(reference, rendered) else { return nil }
            return Self.onlyGlassRounding(reference, rendered) ? nil : mismatch
        }
        assertSnapshot(of: image, as: strategy, file: file, testName: testName, line: line)
    }

    /// iOS 27.2 rounds the glass surround of the trailing bar buttons
    /// differently between frames. Keep all text and page content exact.
    private static func onlyGlassRounding(_ reference: UIImage, _ rendered: UIImage) -> Bool {
        guard let a = reference.cgImage, let b = rendered.cgImage,
              a.width == b.width, a.height == b.height else { return false }
        let width = a.width, height = a.height
        func rgba(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            return drawn ? data : nil
        }
        guard let before = rgba(a), let after = rgba(b) else { return false }
        let scale = CGFloat(width) / 393
        let buttons = CGRect(x: 274 * scale, y: 58 * scale, width: 106 * scale, height: 50 * scale)
        for i in before.indices where before[i] != after[i] {
            let pixel = i / 4
            guard buttons.contains(CGPoint(x: pixel % width, y: pixel / width)),
                  abs(Int(before[i]) - Int(after[i])) <= 2 else { return false }
        }
        return true
    }

    /// SnapshotTesting resizes the current key window. Give each capture
    /// its own, so previous navigation bars and keyboard transitions cannot
    /// contribute a partially laid-out first frame.
    private func assertCapture(_ view: QuickCaptureSheet, size: CGSize, traits: UITraitCollection,
                               file: StaticString = #filePath, testName: String = #function,
                               line: UInt = #line) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = traits.userInterfaceStyle
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        await Task.yield()
        window.layoutIfNeeded()
        assertSnapshot(of: view, as: .image(drawHierarchyInKeyWindow: true,
            layout: .fixed(width: size.width, height: size.height), traits: traits),
            file: file, testName: testName, line: line)
    }

    func testQuickNote() async throws {
        let store = try await TestStore.seeded()
        try await ItemClipboard.shared.copy(Item(type: .note, title: "Example", listId: ItemList.inboxId), store: store)
        let view = QuickCaptureSheet(store: store, defaultNewItemType: .note)
        try await assertCapture(view, size: CGSize(width: 393, height: 852), traits: SnapshotEnvironment.fixedLightTraits)
    }

    func testQuickTaskCompact() async throws {
        let store = try await TestStore.seeded()
        try await ItemClipboard.shared.copy(Item(type: .task, title: "Example", listId: ItemList.inboxId), store: store)
        let view = QuickCaptureSheet(store: store)
        try await assertCapture(view, size: CGSize(width: 320, height: 568), traits: SnapshotEnvironment.fixedDarkTraits)
    }

    func testQuickLongDestination() async throws {
        let store = try await TestStore.seeded()
        let section = ListSection(name: "Test drives", position: 0)
        var list = ItemList(id: "research", name: "Weekend car inspections", icon: "car.fill",
                            color: .teal, createdAt: .now, modifiedAt: .now, position: 5)
        list.sections = [section]
        try await store.addList(list)
        try await ItemClipboard.shared.copy(Item(type: .task, title: "Example", listId: list.id), store: store)
        let view = QuickCaptureSheet(store: store, defaultListId: list.id, defaultSection: section.id.uuidString,
                                     initialSchedule: .init(start: day.addingTimeInterval(36000), isAllDay: false))
        try await assertCapture(view, size: CGSize(width: 393, height: 852), traits: SnapshotEnvironment.fixedLightTraits)
    }

    func testReminderMenuAtAccessibilitySize() throws {
        let now = day.addingTimeInterval(23 * 3600)
        let initial = QuickCaptureDraft.newItem(type: .task, listID: ItemList.inboxId, section: nil,
                                                schedule: nil, smartList: .reminders, now: now)
        let summary = try XCTUnwrap(ScheduleSummary(initial.makeItem(), now: now))
        let menu = QuickCaptureReminderMenu(summary: summary, onRemind: { _ in }, onChooseDate: { _ in })
            .padding(.horizontal, 28)
            .dynamicTypeSize(.accessibility2)
            .background(Color(.systemBackground))
        assertSnapshot(of: menu, as: .image(layout: .fixed(width: 320, height: 294),
                                            traits: SnapshotEnvironment.fixedLightTraits))
    }

    func testCaptureTitleReturnAndMultilinePasteInMountedForm() async throws {
        let store = try await TestStore.seeded()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let oldKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: QuickCaptureSheet(store: store, defaultNewItemType: .note))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            oldKeyWindow?.makeKeyAndVisible()
        }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        func textView(_ identifier: String, in view: UIView) -> UITextView? {
            if let field = view as? UITextView, field.accessibilityIdentifier == identifier { return field }
            for child in view.subviews {
                if let match = textView(identifier, in: child) { return match }
            }
            return nil
        }
        let title = try XCTUnwrap(textView("quickcapture.title", in: host.view))
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if phone {
            XCTAssertNil(textView("quickcapture.body", in: host.view))
            XCTAssertFalse(title.isFirstResponder)
            XCTAssertTrue(title.becomeFirstResponder())
        }
        XCTAssertTrue(title.isFirstResponder)
        XCTAssertEqual(title.inlinePredictionType, .no)
        var typed = ""
        for character in "Sample packing list 🧳" {
            title.insertText(String(character))
            typed.append(character)
            await Task.yield()
            host.view.layoutIfNeeded()
            XCTAssertEqual(title.text, typed)
            XCTAssertEqual(title.selectedRange, NSRange(location: typed.utf16.count, length: 0))
        }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(title.text, typed)
        XCTAssertEqual(title.selectedRange, NSRange(location: typed.utf16.count, length: 0))
        title.insertText("\n")
        if phone {
            XCTAssertFalse(title.isFirstResponder)
            XCTAssertNil(textView("quickcapture.body", in: host.view))
            XCTAssertTrue(title.becomeFirstResponder())
            title.selectedRange = NSRange(location: 0, length: typed.utf16.count)
            title.insertText(typed + "\n")
            try await Task.sleep(for: .milliseconds(200))
        }
        let body = try XCTUnwrap(textView("quickcapture.body", in: host.view))
        XCTAssertTrue(body.isFirstResponder)
        func button(_ id: String, in view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.accessibilityIdentifier == id { return button }
            for child in view.subviews {
                if let match = button(id, in: child) { return match }
            }
            return nil
        }
        let accessory = try XCTUnwrap(body.inputAccessoryView)
        let checklist = try XCTUnwrap(button("markdown.toolbar.task", in: accessory))
        checklist.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(body.text, "- [ ] ")
        body.insertText("Service history")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(title.becomeFirstResponder())
        title.selectedRange = NSRange(location: 0, length: title.text.utf16.count)
        title.insertText("Questions\n- [ ] Book a test drive\n- [ ] Check **brakes**")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(title.text, "Questions")
        XCTAssertTrue(body.isFirstResponder)
        XCTAssertEqual(body.text, "- [ ] Book a test drive\n- [ ] Check **brakes**\n- [ ] Service history")
        XCTAssertEqual(body.selectedRange.location, "- [ ] Book a test drive\n- [ ] Check **brakes**".utf16.count)
        body.insertText("!")
        XCTAssertTrue(body.text.hasSuffix("**brakes**!\n- [ ] Service history"))
    }

    func testPasteDraft() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PasteSnapshot-\(UUID())")
        let store = ItemStore(store: FileStore(root: root))
        try await store.bootstrap()
        let source = Item(type: .event, title: "Design review", body: "Meeting notes", listId: ItemList.inboxId,
            tags: ["work"], due: day.addingTimeInterval(9 * 3600), end: day.addingTimeInterval(10 * 3600),
            priority: .high, flagged: true, reminder: .init(enabled: true, early: .init(value: 10, unit: .minute)), recurrence: .init(rrule: "FREQ=WEEKLY"))
        try await ItemClipboard.shared.copy(source, store: store)
        let view = QuickCaptureSheet(store: store, defaultListId: ItemList.inboxId,
            initialSchedule: .init(start: day.addingTimeInterval(14 * 3600), isAllDay: false), pasteOnOpen: true)
        try await assertCapture(view, size: CGSize(width: 393, height: 852), traits: SnapshotEnvironment.fixedDarkTraits)
    }

}
