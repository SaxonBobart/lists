import SwiftUI
import Testing
import UIKit
@testable import Lists

/// Render smoke coverage for the document detail route. The document page hosts
/// UIKit-backed title/body editors, so this follows the existing
/// Mount the view in a real window and
/// assert the view graph builds without crashing.
@MainActor
struct ItemDocumentViewRenderTests {
    @Test(.serialized, arguments: [true, false])
    func reminderExpiryWhileVisibleOrReturningFromBackground(background: Bool) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let fire = Date.now.addingTimeInterval(1.25)
        var item = Item(type: .task, title: "Call back", listId: ItemList.inboxId,
                        due: fire.addingTimeInterval(-600), reminder: Reminder(enabled: true))
        let snooze = Reminder.Snooze(item: item, until: fire)
        item.reminder?.snooze = snooze
        let until = try #require(item.snoozedUntil)
        let original = item
        var transitions: [Bool] = []
        func screen(_ phase: ScenePhase) -> some View {
            ReminderTimeline(fire: until) { now in
                let summary = ScheduleSummary(original, now: now)
                let snoozed = summary?.snooze != nil && summary?.isPastReminder == false
                Text(summary?.additionalReminder ?? "Missing")
                    .onChange(of: snoozed, initial: true) { _, value in transitions.append(value) }
            }
            .environment(\.scenePhase, phase)
        }
        let host = UIHostingController(rootView: screen(background ? .background : .active))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        if background {
            try await Task.sleep(for: .milliseconds(1400))
            #expect(transitions == [true])
            host.rootView = screen(.active)
            host.view.layoutIfNeeded()
        }
        for _ in 0..<100 where transitions.count < 2 {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(transitions == [true, false])
    }

    @Test func removingLastPersistedTagKeepsTheInputMountedAndUsable() async throws {
        let store = try await TestStore.seeded()
        let item = Item(type: .note, title: "Tag removal regression",
                        listId: ItemList.inboxId, tags: ["existing"])
        try await store.add(item)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: DocumentTagsRow(tags: Binding(
            get: { store.item(item.id)?.tags ?? [] },
            set: { tags in
                guard var live = store.item(item.id) else { return }
                live.tags = tags; store.applyUpdateSync(live)
            }), focusToken: 1, isVisible: true, alignsToLeadingControl: false))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        await Task.yield()
        host.view.layoutIfNeeded()
        func inputs(_ view: UIView) -> [UITextField] {
            (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(inputs)
        }
        let input = try #require(inputs(host.view).first)
        #expect(input.becomeFirstResponder())
        input.deleteBackward()
        try await Task.sleep(for: .milliseconds(30))
        host.view.layoutIfNeeded()
        #expect(store.item(item.id)?.tags.isEmpty == true)
        #expect(input.window != nil)
        #expect(input.isFirstResponder)
        #expect(inputs(host.view).contains { $0 === input })
        input.text = "replacement"
        input.sendActions(for: .editingChanged)
        _ = input.delegate?.textFieldShouldReturn?(input)
        #expect(store.item(item.id)?.tags == ["replacement"])
        try await store.flushPendingWrites()
    }

    @Test func savedTagsDoNotMountTheAddTagsInputUntilEditing() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let view = DocumentTagsRow(tags: .constant(["work"]), focusToken: 0,
                                   isVisible: false, alignsToLeadingControl: false)
        let host = UIHostingController(rootView: view.frame(width: 350))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        await Task.yield()
        host.view.layoutIfNeeded()
        func containsInput(_ view: UIView) -> Bool {
            view is UITextField || view.subviews.contains(where: containsInput)
        }
        #expect(!containsInput(host.view), "saved tags display without an Add Tags input until editing starts")
    }

    @Test func endEditingResignsPropertyInputInTheDocumentWindow() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        let title = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 40))
        let propertyInput = UITextField(frame: CGRect(x: 0, y: 50, width: 300, height: 40))
        controller.view.addSubview(title)
        controller.view.addSubview(propertyInput)
        controller.view.layoutIfNeeded()
        let bridge = DocumentFocusBridge()
        bridge.titleView = title
        #expect(propertyInput.becomeFirstResponder())
        #expect(propertyInput.isFirstResponder)
        bridge.endEditing()
        #expect(!propertyInput.isFirstResponder)
    }

    private func host(_ view: some View) {
        let frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let controller = UIHostingController(rootView: view.frame(width: 393, height: 852))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:))
        if let window {
            window.frame = frame
            window.rootViewController = controller
            window.makeKeyAndVisible()
        }
        controller.view.frame = frame
        controller.view.layoutIfNeeded()
        #expect(controller.view != nil, "the document detail route must build and lay out without crashing")
        window?.isHidden = true
        window?.rootViewController = nil
    }

    @Test func outlineFoldingPreservesAnchorsAndSkippedHeadingLevels() throws {
        let body = """
        # Travel
        ### Hotels
        ##### Brisbane
        ### Hotels
        ```
        ## Hidden
        ```
        # Receipts
        ## Scans
        """
        let entries = DocumentMarkdownIndex.outline(title: "Trip", body: body)
        let visible = DocumentOutlineRow.visible(entries, folded: [])
        #expect(visible.map(\.depth) == [0, 0, 1, 2, 1, 0, 1])
        #expect(visible.map(\.hasChildren) == [false, true, true, false, false, true, false])
        let travel = try #require(entries.first { $0.anchor == "travel" })
        let nested = try #require(entries.first { $0.anchor == "hotels" })
        let folded = DocumentOutlineRow.visible(entries, folded: [travel.navigationKey, nested.navigationKey])
        #expect(folded.map(\.entry.title) == ["Trip", "Travel", "Receipts", "Scans"])
        let longer = DocumentMarkdownIndex.outline(title: "Trip", body: "An earlier paragraph.\n" + body)
        let afterEdit = DocumentOutlineRow.visible(longer, folded: [travel.navigationKey, nested.navigationKey])
        #expect(afterEdit.map(\.entry.title) == folded.map(\.entry.title))
        #expect(afterEdit.map(\.entry.id) != folded.map(\.entry.id))
        let reopened = DocumentOutlineRow.visible(entries, folded: [nested.navigationKey])
        #expect(reopened.map(\.entry.anchor) == ["", "travel", "hotels", "hotels-1", "receipts", "scans"])
        #expect(reopened.map(\.id) == entries.filter { $0.title != "Brisbane" }.map(\.id))
    }

    @Test func documentFindLimitsExcerptsPreservesUTF16AndCountsLiteralMatches() throws {
        let text = String(repeating: "👨‍👩‍👧‍👦 hello ", count: 400)
        let source = "## Heading\n- [ ] Check the service history\n" + text + "service 🇦🇺 Service"
        let results = DocumentMarkdownIndex.find(" service ", title: "Service log", body: source, limit: 3)
        #expect(results.count == 3)
        #expect(results[0].target == .title(NSRange(location: 0, length: 7)))
        #expect(results[1].excerpt == "Check the service history")
        for hit in results {
            let range = try #require(hit.highlight)
            #expect((hit.excerpt as NSString).substring(with: range).lowercased() == "service")
            #expect(!hit.excerpt.contains("�"))
            #expect(hit.excerpt.utf16.count < 150)
        }
        let all = DocumentMarkdownIndex.find("service", title: "Service log", body: source)
        #expect(all.count == 4)
        guard case .body(let range) = all[3].target else {
            Issue.record("Expected the second service match in the body")
            return
        }
        #expect((source as NSString).substring(with: range) == "Service")
        let many = DocumentMarkdownIndex.find("o", title: "", body: text, limit: 81)
        #expect(many.count == 81 && many.allSatisfy { $0.excerpt.utf16.count < 120 })
        #expect(DocumentMarkdownIndex.find("[ ]", title: "", body: source).count == 1)
        #expect(DocumentMarkdownIndex.find(" ", title: "Title", body: source).isEmpty)
    }

    @Test func navigatorIndexesUnsavedEditsAndSkipsCodeAndDeletedSources() async throws {
        var note = Item(type: .note, title: "Old", listId: ItemList.inboxId)
        note.body = "[Stale](https://example.com)"
        var source = Item(type: .note, title: "Inbox", listId: ItemList.inboxId)
        source.body = "[[Travel]]\n`[[Travel]]`\n```\n[[Travel]]\n```"
        var deleted = Item(type: .note, title: "Discarded", listId: ItemList.inboxId)
        deleted.body = "[[Travel]]"
        deleted.deletedAt = .now
        let result = await DocumentConnections.load(
            itemID: note.id, title: "Travel",
            body: "[Go there](#packing)\n# Packing\n`[sample](https://example.com)`",
            items: [note, source, deleted], lists: [], fileNames: [:])
        #expect(result.links.map(\.destination) == [.internalItem(note.id, heading: "packing")])
        #expect(result.backlinks.map(\.sourceItemId) == [source.id])
        #expect(note.title == "Old")
        let revised = await DocumentConnections.load(
            itemID: note.id, title: "Travel", body: "[New](#flights)\n# Flights",
            items: [note], lists: [], fileNames: [:], existingBacklinks: result.backlinks)
        #expect(revised.links.map(\.destination) == [.internalItem(note.id, heading: "flights")])
        #expect(revised.backlinks == result.backlinks)
    }

    @Test func documentFocusTracksItsOwnFieldsAndExcludesAdjacentSearch() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        let scroll = UIScrollView(frame: controller.view.bounds)
        controller.view.addSubview(scroll)
        let bridge = DocumentFocusBridge()
        let title = UITextView()
        let body = UITextView()
        let cell = UITextView()
        let tags = UITextField()
        let inspector = UITextField()
        bridge.titleView = title
        bridge.bodyView = body
        scroll.addSubview(title)
        scroll.addSubview(body)
        body.addSubview(cell)
        scroll.addSubview(tags)
        controller.view.addSubview(inspector)
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            previous?.makeKeyAndVisible()
        }
        for input in [title, body, cell, tags] as [UIView] {
            #expect(bridge.owns(input))
            #expect(input.becomeFirstResponder())
            #expect(bridge.isEditingDocument)
        }
        #expect(inspector.becomeFirstResponder())
        #expect(!bridge.owns(inspector))
        #expect(!bridge.isEditingDocument)
    }

    @Test func readingJumpLeavesKeyboardHiddenAndEditingJumpPreservesHeading() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let bridge = DocumentFocusBridge()
        let text = String(repeating: "Before 🧳\n", count: 48) + "## Packing\n" + String(repeating: "After\n", count: 36)
        let host = UIHostingController(rootView: ScrollView {
            DocumentBodyEditor(text: .constant(text), bridge: bridge)
        })
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 600)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.view.layoutIfNeeded()
        let body = try #require(bridge.bodyView)
        let scroll = try #require(body.enclosingDocumentScrollView)
        let heading = try #require(DocumentMarkdownIndex.heading("packing", title: "Trip", body: text))
        bridge.jump(to: heading.target, editing: false)
        #expect(!body.isFirstResponder)
        #expect(scroll.contentOffset.y > 120)
        let position = bridge.position()
        #expect(position.editing == nil)
        bridge.jump(to: .title, editing: false)
        #expect(abs(scroll.contentOffset.y + scroll.adjustedContentInset.top) < 1)
        bridge.restore(position)
        #expect(abs(bridge.position().offsetFromTop - position.offsetFromTop) < 1)
        bridge.jump(to: heading.target, editing: true)
        let expected = NSRange(location: NSMaxRange((text as NSString).range(of: "## Packing")), length: 0)
        #expect(body.selectedRange == expected)
        #expect(body.isFirstResponder)
        #expect(body.text == text)
        let caret = bridge.position()
        #expect(caret.editing == .editor(.body(expected)))
        bridge.endEditing()
        bridge.restore(caret)
        #expect(body.selectedRange == expected)
        #expect(body.isFirstResponder)
        bridge.focusBody(range: NSRange(location: NSNotFound, length: 1))
        bridge.jump(to: .body(NSRange(location: 5, length: Int.max)), editing: true)
        #expect(body.selectedRange == expected)
        bridge.endEditing()
    }

    @Test func aPageOffersContentsInsteadOfOpeningTheSameDocumentAgain() async throws {
        let store = try await TestStore.seeded()
        let note = Item(type: .note, title: "Trip", listId: ItemList.inboxId)
        var contents = false
        var schedule = false
        var actions = ItemActions(item: note, store: store, onOpen: { contents = true },
                                  onDelete: {}, onError: { _ in }, onSchedule: { schedule = true })
        #expect(actions.primary.map(\.id) == ["details", "flag", "delete"])
        actions.isDocumentOpen = true
        #expect(actions.primary.map(\.id) == ["contents", "flag", "delete"])
        actions.primary.first?.run()
        #expect(contents && !schedule)
        actions.secondary.first?.run()
        #expect(schedule)
    }

    @MainActor @Observable final class DraftHost { var value = QuickCaptureDraft(selectedType: .note) }

    @Test func capturePastedImagePreviewsBeforeSaveAndReopensAsARealFile() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let bridge = DocumentFocusBridge()
        let session = CaptureEditingSession()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ListsCaptureUITest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ItemStore(store: FileStore(root: directory))
        try await store.bootstrap()
        let initial = "Inspection 🚙"
        let model = DraftHost()
        model.value.notes = initial
        let draft = Binding(get: { model.value }, set: { model.value = $0 })
        let form = Form {
            QuickCaptureTitleSection(draft: draft, bridge: bridge, session: session,
                                     tagFocusToken: .constant(0), onEditSchedule: {},
                                     onBeginTitle: {}, onFormat: { _ in })
        }
        .modifier(CaptureEditingTools(draft: draft, session: session, bridge: bridge, store: store))
        let host = UIHostingController(rootView: form)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let editor = try #require(bridge.bodyView)
        let coordinator = try #require(editor.delegate as? EditorCoordinator)
        let storage = try #require(editor.textStorage as? MarkdownStyler)
        #expect(bridge.attachmentMenu?().children.count == 2)
        let trigger = try #require(coordinator.onRequestAttachment)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 6)).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 6))
        }
        let end = NSRange(location: initial.utf16.count, length: 0)
        bridge.focusBody(range: end)
        trigger(.init(range: end, selectedText: ""), image)
        for _ in 0..<50 where session.transfer != nil { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(140))
        host.view.layoutIfNeeded()
        #expect(session.failure == nil)
        let source = model.value.notes
        #expect(source.hasPrefix(initial + "\n![Image]("))
        #expect(storage.string == source)
        let photo = try #require(MarkdownMediaReference.references(in: source).first)
        #expect(storage.mediaForDisplay(photo).stagedFile != nil)
        #expect(storage.mediaHeight(at: photo.range.location) != nil)
        #expect(editor.subviews.contains { $0.accessibilityIdentifier == "markdown.media.overlay.\(photo.range.location)" })
        #expect(editor.isFirstResponder)
        #expect(editor.selectedRange == NSRange(location: source.utf16.count, length: 0))
        #expect((try? await store.attachmentURL(for: photo.path)) == nil)
        model.value.selectType(.task)
        model.value.title = "Follow up"
        let saved = model.value.makeItem()
        try await session.attachments.importReferenced(in: saved, store: store)
        try await store.add(saved)
        try await store.flushPendingWrites()
        let reopened = ItemStore(store: FileStore(root: directory))
        try await reopened.bootstrap()
        let url = try await reopened.attachmentURL(for: photo.path)
        #expect(try Data(contentsOf: url) == image)
        #expect(reopened.item(saved.id)?.body == source)
        #expect(reopened.item(saved.id)?.type == .task)
    }

    @Test func savedNoteKeepsTheRowHandleInsideTheVisibleTableWhenScrolledToTheLastColumn() async throws {
        let store = try await TestStore.seeded()
        let note = Item(type: .note, title: "Comparison", body: """
        Compare quotes.

        | Model | Year | Distance | Region | Notes |
        | --- | --- | --- | --- | --- |
        | Swift | 2018 | 64,000 | North | Check |

        After the table.
        """, listId: ItemList.inboxId)
        try await store.add(note)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: ItemDetailSheet(item: note, store: store)
            .frame(width: 393, height: 720))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        @MainActor func element(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for subview in view.subviews {
                if let match = element(id, in: subview) { return match }
            }
            return nil
        }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let viewport = try #require(element("markdown.table.scroll.0", in: host.view) as? UIScrollView)
        let last = try #require(element("markdown.table.cell.1.4", in: viewport) as? UITextView)
        let handle = try #require(element("markdown.table.row.menu", in: viewport))
        #expect(viewport.isScrollEnabled)
        #expect(last.becomeFirstResponder())
        last.selectedRange = NSRange(location: 5, length: 0)
        try await Task.sleep(for: .milliseconds(150))
        #expect(viewport.contentOffset.x > 100)
        #expect(last.isFirstResponder && !handle.isHidden)
        let center = handle.convert(CGPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: viewport)
        #expect(viewport.bounds.contains(center))
        let border = last.convert(last.bounds, to: viewport).maxX + MarkdownTableVisualMetrics.horizontalCellPadding
        #expect(viewport.bounds.maxX - border >= MarkdownTableVisualMetrics.selectionGripDiameter / 2)
        let windowPoint = viewport.convert(center, to: window)
        #expect(window.hitTest(windowPoint, with: nil) === handle)
        let rendered = UIGraphicsImageRenderer(bounds: viewport.bounds).image { context in
            UIColor.systemBackground.resolvedColor(with: viewport.traitCollection).setFill()
            context.fill(viewport.bounds)
            viewport.drawHierarchy(in: viewport.bounds, afterScreenUpdates: true)
        }
        try #require(rendered.pngData()).write(to: TestStore.renderingDirectory.appendingPathComponent("lists-audit-scrolled-table.png"))
        last.insertText(" tyres")
        try await Task.sleep(for: .milliseconds(150))
        #expect(last.isFirstResponder)
        #expect(last.text == "Check tyres")
        let body = try #require(element("document.body", in: host.view) as? UITextView)
        #expect(body.text.contains("| Check tyres |"))
        #expect(body.text.contains("After the table."))
        #expect(host.view.endEditing(true))
        // The normal typing debounce is 700 ms. Leaving the cell must make
        // the change available to a shortcut without waiting that long.
        let edited = try #require(body.text)
        for _ in 0..<12 where store.item(note.id)?.body != edited {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.item(note.id)?.body == edited)
        try await store.flushPendingWrites()
        try await store.reloadFromDisk()
        // FrontmatterCodec terminates a nonempty file with a newline.
        let expectedOnDisk = edited.hasSuffix("\n") ? edited : edited + "\n"
        #expect(store.item(note.id)?.body == expectedOnDisk)
    }

    @Test func openingAnOldEventAndTypingPreservesLiveChangesWithoutLosingTheCaret() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OpenEvent-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ItemStore(store: FileStore(root: root), scheduler: TestStore.SilentScheduler())
        try await store.bootstrap()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = Item(type: .event, title: "Plan", body: "Map",
                            listId: ItemList.inboxId, due: start, end: start.addingTimeInterval(3600))
        var latest = snapshot
        latest.title = "Ferry trip"
        latest.due = start.addingTimeInterval(600)
        latest.body = "Packing"
        latest.flagged = true
        try await store.add(latest)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: ItemDetailSheet(item: snapshot, store: store))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        func editor(_ id: String, in view: UIView) -> UITextView? {
            if let text = view as? UITextView, view.accessibilityIdentifier == id { return text }
            for child in view.subviews {
                if let found = editor(id, in: child) { return found }
            }
            return nil
        }
        // Read the first mounted editor, before a deferred binding update can
        // mask the stale snapshot or the first keystroke can commit it.
        host.view.layoutIfNeeded()
        for _ in 0..<50 where editor("document.body", in: host.view) == nil {
            try await Task.sleep(for: .milliseconds(20))
            host.view.layoutIfNeeded()
        }
        let body = try #require(editor("document.body", in: host.view))
        let title = try #require(editor("document.title", in: host.view))
        #expect(store.item(snapshot.id)?.due == latest.due)
        #expect(store.item(snapshot.id)?.flagged == true)
        #expect(title.text == latest.title)
        #expect(body.text == latest.body)
        #expect(body.becomeFirstResponder())
        body.selectedRange = NSRange(location: body.text.utf16.count, length: 0)
        body.insertText(" list")
        let selection = body.selectedRange
        // Before the debounced body write, a different surface changes the title.
        #expect(store.applyDocumentTextSync(snapshot.id, title: "Morning ferry"))
        store.applyDocumentEditSync(snapshot.id, changing: .priority(.high))
        for _ in 0..<50 where title.text != "Morning ferry" {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(title.text == "Morning ferry")
        #expect(body.text == "Packing list")
        #expect(body.isFirstResponder && body.selectedRange == selection)
        // The debounce task can start after first keyboard presentation.
        // Wait for the actual promotion, then inspect a fresh disk read
        // without replacing the live editor's store in the middle of typing.
        for _ in 0..<150 {
            if store.item(snapshot.id)?.body != latest.body { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await store.flushPendingWrites()
        let saved = try #require(store.item(snapshot.id))
        #expect(saved.title == "Morning ferry")
        #expect(saved.body == "Packing list")
        #expect(saved.flagged && saved.priority == .high && saved.due == latest.due)
        let disk = try await FileStore(root: root).loadAll()
        let entry = try #require(disk.lists.flatMap(\.items).first { $0.id == snapshot.id })
        #expect(entry.body == "Packing list\n")
        #expect(entry.title == "Morning ferry" && entry.priority == .high && entry.flagged)
        #expect(store.applyDocumentTextSync(snapshot.id, body: "Revised packing list"))
        for _ in 0..<50 where body.text != "Revised packing list" {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(body.text == "Revised packing list")
        #expect(body.isFirstResponder)
        try await store.flushPendingWrites()
    }

    @Test func taskDocumentRouteRenders() async throws {
        let store = try await TestStore.seeded()
        var item = Item(
            type: .task,
            title: "Pay phone bill",
            listId: ItemList.inboxId,
            tags: ["finance"],
            due: .now,
            dueAllDay: false,
            priority: .high,
            flagged: true,
            reminder: Reminder(enabled: true, early: nil)
        )
        item.body = "Confirmation number and account notes."
        try await store.add(item)

        host(ItemDetailSheet(item: item, store: store))
    }

    @Test func eventDocumentRouteRenders() async throws {
        let store = try await TestStore.seeded()
        var event = Item(
            type: .event,
            title: "Lunch with Alex",
            listId: ItemList.inboxId,
            tags: ["family"],
            due: .now,
            dueAllDay: false
        )
        event.end = Date().addingTimeInterval(3600)
        event.body = "Meet at the corner table."
        try await store.add(event)

        host(ItemDetailSheet(item: event, store: store))
    }
}

@MainActor
struct DocumentPropertyVisibilityTests {
    @Test func freshPageShowsOnlyActiveValues() {
        let visibility = DocumentPropertyVisibility()
        #expect(!visibility.shows(.flag, active: false))
        #expect(!visibility.shows(.priority, active: false))
        #expect(visibility.shows(.tags, active: true))
    }

    @Test func explicitFieldRemainsVisibleWithoutAValue() {
        var visibility = DocumentPropertyVisibility()
        visibility.add(.date)
        #expect(visibility.shows(.date, active: false))
    }

    @Test func hideOverridesActiveValueAndAddRevealsIt() {
        var visibility = DocumentPropertyVisibility()
        visibility.add(.flag)
        visibility.hide(.flag)
        #expect(!visibility.shows(.flag, active: true))
        visibility.add(.flag)
        #expect(visibility.shows(.flag, active: true))
    }

    @Test func preferencesPersistPerItemAndRetainUnknownFutureFields() throws {
        let suite = "document-visibility-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID(), second = UUID()
        var visibility = DocumentPropertyVisibility(selected: ["future-property"], hidden: [])
        visibility.add(.date)
        visibility.hide(.flag)
        visibility.collapsed = true
        visibility.save(for: first, defaults: defaults)
        #expect(DocumentPropertyVisibility.load(for: first, defaults: defaults) == visibility)
        #expect(DocumentPropertyVisibility.load(for: second, defaults: defaults) == DocumentPropertyVisibility())
    }
}


private struct SearchStripFixture: View {
    @State private var text = ""
    @State private var presented = false
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            Color(.systemBackground)
                .modifier(LibrarySearchPresentation(text: $text, isPresented: $presented, focused: $focused))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !presented { ToolbarItem(placement: .topBarLeading) { Text("Lists") } }
                }
                .task { presented = true; focused = true }
        }
    }
}
@Suite(.serialized)
@MainActor struct NativeSearchPresentationTests {
    @Test func homeContentRemainsMountedAcrossSearchPresentation() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let state = SearchPresentationFixtureState()
        let counter = SearchContentMountCounter()
        let window = UIWindow(windowScene: scene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let host = UIHostingController(rootView: SearchLifecycleFixture(state: state, counter: counter))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        for presented in [false, true, false] {
            state.presented = presented
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            host.view.layoutIfNeeded()
            #expect(counter.mounts == 1)
        }
    }

    @Test func searchUsesSystemSearchFieldAtRegularAndNarrowWidths() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for width in [393.0, 320.0] {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 852)
            let host = UIHostingController(rootView: SearchStripFixture().environment(\.dynamicTypeSize, .large).preferredColorScheme(.dark))
            window.rootViewController = host; window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            host.view.layoutIfNeeded()
            func fields(_ view: UIView) -> [UITextField] {
                (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields)
            }
            let field = try #require(fields(host.view).first { $0 is UISearchTextField })
            #expect(field.becomeFirstResponder())
            try await Task.sleep(for: .milliseconds(500))
            host.view.layoutIfNeeded()
            #expect(field.isFirstResponder)
            #expect(field.bounds.width > 130)
            func navigationControllers(_ controller: UIViewController) -> [UINavigationController] {
                (controller as? UINavigationController).map { [$0] } ?? controller.children.flatMap(navigationControllers)
            }
            let item = try #require(navigationControllers(host).first?.topViewController?.navigationItem)
            #expect(item.preferredSearchBarPlacement == .stacked)
            #if !os(visionOS)
            #expect(!item.searchBarPlacementAllowsToolbarIntegration)
            #endif
            let frame = field.convert(field.bounds, to: window)
            #expect(frame.minY >= 0)
            #expect(frame.maxY < window.bounds.height / 3, "Focused search stays at the top, matching the supplied reference")
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            try #require(image.pngData()).write(to: TestStore.renderingDirectory.appendingPathComponent("lists-search-strip-\(Int(width)).png"))
        }
    }
}

@MainActor @Observable private final class SearchPresentationFixtureState {
    var text = ""
    var presented = false
}
@MainActor private final class SearchContentMountCounter { var mounts = 0 }
private struct SearchContentMountProbe: UIViewRepresentable {
    let counter: SearchContentMountCounter
    func makeUIView(context: Context) -> UIView { counter.mounts += 1; return UIView() }
    func updateUIView(_ view: UIView, context: Context) {}
}
private struct SearchLifecycleFixture: View {
    @Bindable var state: SearchPresentationFixtureState
    let counter: SearchContentMountCounter
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            SearchContentMountProbe(counter: counter)
                .modifier(LibrarySearchPresentation(text: $state.text, isPresented: $state.presented, focused: $focused))
                .navigationTitle("Lists")
        }
    }
}
