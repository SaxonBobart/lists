import Foundation
import Testing
import UIKit
@testable import Lists

@MainActor
struct InlineEditControllerTests {
    @Test func titleTapDefaultsAndOverrides() throws {
        let suite = "test.title.tap." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for type in Item.ItemType.allCases {
            #expect(TitleTapBehavior.edits(type, defaults: defaults))
        }
        defaults.set("open", forKey: TitleTapBehavior.key)
        #expect(!TitleTapBehavior.edits(.task, defaults: defaults))
        defaults.set("custom", forKey: TitleTapBehavior.key)
        defaults.set("open", forKey: TitleTapBehavior.key + ".note")
        #expect(!TitleTapBehavior.edits(.note, defaults: defaults))
        #expect(TitleTapBehavior.edits(.task, defaults: defaults))
        #expect(TitleTapBehavior.edits(.event, defaults: defaults))
    }

    private func freshRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ListsInlineEdit-\(UUID().uuidString)")
    }

    private func makeList(id: String, name: String) -> ItemList {
        ItemList(
            id: id,
            name: name,
            icon: "tray",
            color: .blue,
            createdAt: .now,
            modifiedAt: .now,
            position: 0
        )
    }

    private func seededStore() async throws -> (store: ItemStore, root: URL) {
        let root = freshRoot()
        let setup = FileStore(root: root)
        try await setup.ensureRoot()
        try await setup.writeList(makeList(id: "A", name: "Alpha"))

        let store = ItemStore(store: FileStore(root: root), scheduler: TestStore.SilentScheduler())
        try await store.bootstrap()
        return (store, root)
    }

    @Test func inlineToolbarAnnouncesActionsAndCurrentState() async throws {
        let (store, _) = try await seededStore()
        let item = Item(type: .task, title: "Toolbar", listId: "A")
        try await store.add(item)
        let controller = InlineEditController(itemId: item.id, store: store)
        let toolbar = try #require(controller.titleView.editingBar as? InlineEditToolbar)
        func button(_ id: String) throws -> UIButton {
            func find(_ view: UIView) -> UIButton? {
                if let button = view as? UIButton, button.accessibilityIdentifier == id { return button }
                return view.subviews.lazy.compactMap(find).first
            }
            return try #require(find(toolbar))
        }
        #expect(try button("inline.toolbar.priority").accessibilityLabel == "Priority")
        #expect(try button("inline.toolbar.tags").accessibilityLabel == "Tags")
        #expect(try button("inline.toolbar.type").accessibilityLabel == "Change type")
        #expect(try button("inline.toolbar.type").accessibilityValue == "Task")
        controller.inlineToolbarSetPriority(.high)
        toolbar.refresh()
        #expect(try button("inline.toolbar.priority").accessibilityValue == "High")
        controller.inlineToolbarToggleFlag()
        try await store.flushPendingWrites()
        toolbar.refresh()
        #expect(try button("inline.toolbar.flag").accessibilityValue == "On")
    }

    @Test func openingBlankInlineItemDiscardsItWithoutShowingDetail() async throws {
        let (store, root) = try await seededStore()
        let id = store.addInlineItem(type: .task, listId: "A", section: nil)
        let controller = InlineEditController(itemId: id, store: store)
        var endedId: UUID?
        var didShowDetail = false
        controller.onEndEditing = { endedId = $0 }
        controller.onShowDetail = { didShowDetail = true }

        controller.titleView.text = "  \n"
        controller.requestShowDetail()

        #expect(endedId == id)
        #expect(didShowDetail == false)
        #expect(store.item(id) == nil && store.recentlyDeletedItemRoots.isEmpty)

        try await store.flushPendingWrites()
        let reloaded = ItemStore(store: FileStore(root: root))
        try await reloaded.bootstrap()
        #expect(reloaded.item(id) == nil && reloaded.recentlyDeletedItemRoots.isEmpty)
    }

    @Test func afterTheDragHasReachedDiskEmptyDraftLeavesNoTrashOrFile() async throws {
        let (store, root) = try await seededStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let parent = Item(type: .note, title: "Trip", listId: "A")
        try await store.add(parent)
        let existing = Item(type: .task, title: "Pack", listId: "A", parentId: parent.id)
        try await store.add(existing)
        let id = store.addInlineItem(type: .task, listId: "A", section: nil)
        try await store.flushPendingWrites()
        var placed = try #require(store.item(id))
        placed.parentId = parent.id
        placed.sortIndex = 4
        #expect(store.applyUpdateSync(placed))
        try await store.flushPendingWrites()
        let name = try #require(store.documentFileNamesById[id])
        let url = root.appendingPathComponent("Alpha").appendingPathComponent(name)
        #expect(FileManager.default.fileExists(atPath: url.path))

        let controller = InlineEditController(itemId: id, store: store)
        controller.requestShowDetail()
        #expect(store.item(id) == nil && store.recentlyDeletedItemRoots.isEmpty)
        try await store.flushPendingWrites()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let reloaded = ItemStore(store: FileStore(root: root), scheduler: TestStore.SilentScheduler())
        try await reloaded.bootstrap()
        #expect(reloaded.item(id) == nil && reloaded.recentlyDeletedItemRoots.isEmpty)
        #expect(reloaded.item(existing.id)?.parentId == parent.id && reloaded.item(parent.id)?.title == "Trip")
    }

    @Test func changedFileAndDescendantsSurviveBlankDraftCancellation() async throws {
        let (store, root) = try await seededStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let changed = store.addInlineItem(type: .task, listId: "A", section: nil)
        let parent = store.addInlineItem(type: .note, listId: "A", section: nil)
        let child = Item(type: .task, title: "Keep me", listId: "A", parentId: parent)
        try await store.add(child)
        try await store.flushPendingWrites()
        var document = try #require(store.item(changed))
        document.body = "Text from a different editor\n"
        let name = try #require(store.documentFileNamesById[changed])
        let url = root.appendingPathComponent("Alpha").appendingPathComponent(name)
        let bytes = try Data(FrontmatterCodec.encode(document).utf8)
        try bytes.write(to: url, options: .atomic)

        InlineEditController(itemId: changed, store: store).requestShowDetail()
        InlineEditController(itemId: parent, store: store).requestShowDetail()
        try await store.flushPendingWrites()
        #expect(try Data(contentsOf: url) == bytes)
        #expect(store.item(changed)?.body == document.body)
        #expect(store.item(parent) != nil && store.item(child.id)?.parentId == parent)
        #expect(store.recentlyDeletedItemRoots.isEmpty)
    }

    @Test func closingInlineTitleLeavesTheCurrentTagsAndAlertIntact() async throws {
        let (store, root) = try await seededStore()
        let original = Item(type: .task, title: "Call", listId: "A", tags: ["test drive"])
        try await store.add(original)
        let controller = InlineEditController(itemId: original.id, store: store)
        controller.titleView.text = "Call the seller"
        let date = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) + 3600)
        var live = try #require(QuickCaptureDraft.addingFirstReminder(to: original, at: date))
        live.tags = ["service history", "car"]
        live.body = "## Questions\n- [ ] Check the tyres\n"
        #expect(store.applyUpdateSync(live))
        controller.inlineToolbarToggleFlag()
        controller.requestShowDetail()
        try await store.flushPendingWrites()
        let disk = try await FileStore(root: root).loadAll()
        let saved = try #require(disk.lists.flatMap(\.items).first { $0.id == original.id })
        #expect(saved.title == "Call the seller")
        #expect(saved.tags == live.tags)
        #expect(saved.body == live.body)
        #expect(saved.due == date)
        #expect(saved.reminder?.enabled == true)
        #expect(saved.flagged)
    }

    @Test func changingTagsInlineDoesNotRevertTheTitle() async throws {
        let (store, _) = try await seededStore()
        let item = Item(type: .note, title: "Draft", listId: "A")
        try await store.add(item)
        let controller = InlineEditController(itemId: item.id, store: store)
        controller.tagsView.text = "#first #second"
        #expect(store.applyDocumentTextSync(item.id, title: "Renamed while editing"))
        controller.requestShowDetail()
        try await store.flushPendingWrites()
        #expect(store.item(item.id)?.title == "Renamed while editing")
        #expect(store.item(item.id)?.tags == ["first", "second"])
    }

    @Test func emptyingAnExistingTitleDoesNotDeleteItsPageOrChildren() async throws {
        let (store, root) = try await seededStore()
        let parent = Item(type: .task, title: "Trip", body: "Packing\n", listId: "A")
        let child = Item(type: .task, title: "Tickets", listId: "A", parentId: parent.id)
        try await store.add(parent)
        try await store.add(child)
        let controller = InlineEditController(itemId: parent.id, store: store)
        controller.titleView.text = "  "
        controller.requestShowDetail()
        try await store.flushPendingWrites()
        let disk = try await FileStore(root: root).loadAll()
        let rows = disk.lists.flatMap(\.items).filter { $0.deletedAt == nil }
        #expect(rows.first { $0.id == parent.id }?.body == parent.body)
        #expect(rows.first { $0.id == parent.id }?.title == "Trip")
        #expect(rows.first { $0.id == child.id }?.parentId == parent.id)
    }

    @Test func newlyNamedRowIsKeptIfItsInlineEditorStillLooksBlank() async throws {
        let (store, _) = try await seededStore()
        let id = store.addInlineItem(type: .task, listId: "A", section: nil)
        let controller = InlineEditController(itemId: id, store: store)
        #expect(store.applyDocumentTextSync(id, title: "New title"))
        controller.requestShowDetail()
        try await store.flushPendingWrites()
        let saved = try #require(store.item(id))
        #expect(saved.title == "New title")
        #expect(saved.deletedAt == nil)
    }

    @Test func existingUntitledDocumentAndNewReminderSurviveBlur() async throws {
        let (store, _) = try await seededStore()
        let note = Item(type: .note, title: "", listId: "A")
        try await store.add(note)
        InlineEditController(itemId: note.id, store: store).requestShowDetail()
        let id = store.addInlineItem(type: .task, listId: "A", section: nil)
        let row = InlineEditController(itemId: id, store: store)
        let time = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) + 3600)
        store.applyEditorChangeSync(id) { QuickCaptureDraft.addingFirstReminder(to: $0, at: time) }
        row.requestShowDetail()
        try await store.flushPendingWrites()
        let saved = try #require(store.item(id))
        #expect(saved.deletedAt == nil && saved.due == time)
        let existing = try #require(store.item(note.id))
        #expect(existing.deletedAt == nil)
    }

    @Test func openingNamedInlineItemPersistsAndShowsDetail() async throws {
        let (store, _) = try await seededStore()
        let id = store.addInlineItem(type: .task, listId: "A", section: nil)
        let controller = InlineEditController(itemId: id, store: store)
        var endedId: UUID?
        var didShowDetail = false
        controller.onEndEditing = { endedId = $0 }
        controller.onShowDetail = { didShowDetail = true }

        controller.titleView.text = "Buy milk"
        controller.requestShowDetail()

        #expect(endedId == id)
        #expect(didShowDetail)
        #expect(store.item(id)?.title == "Buy milk")
        #expect(store.item(id)?.deletedAt == nil)
    }
}
