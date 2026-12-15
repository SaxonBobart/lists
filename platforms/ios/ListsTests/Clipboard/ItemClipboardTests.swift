import Foundation
import Testing
import UIKit
@testable import Lists

@Suite(.serialized) @MainActor struct ItemClipboardTests {
    private func store() async throws -> ItemStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Clipboard-\(UUID())")
        let store = ItemStore(store: FileStore(root: root))
        try await store.bootstrap()
        return store
    }
    @Test func editingAPastedDocumentKeepsCustomPropertiesAndExceptionsOnDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EditedPaste-\(UUID())")
        let store = ItemStore(store: FileStore(root: folder))
        try await store.bootstrap()
        let original = ItemClipboard()
        var item = Item(type: .task, title: "Service", body: "Keep the receipt.", listId: ItemList.inboxId,
                        due: Date(timeIntervalSince1970: 1_800_000_000),
                        recurrence: Recurrence(rrule: "FREQ=YEARLY", excludedDates: ["2028-01-15T08:00:00.000Z"]))
        item.customProperties = [.init(name: "Odometer", value: "12345")]
        item.frontmatterExtensions = ["custom_source": "manual"]
        let payload = try await original.prepare(item, store: store)
        var draft = try QuickCaptureDraft.pasted(payload.items()[0])
        draft.title = "Annual service"
        draft.notes += "\n- [ ] Check tyres"
        let pasted = try await original.paste(payload, into: .init(listId: item.listId),
                                              store: store, editedRoot: draft.makeItem())
        let reopened = ItemStore(store: FileStore(root: folder))
        try await reopened.bootstrap()
        let saved = try #require(reopened.item(pasted.id))
        #expect(saved.id != item.id)
        #expect(saved.title == draft.title)
        #expect(saved.body == draft.notes + "\n")
        #expect(saved.recurrence == item.recurrence)
        #expect(saved.customProperties == item.customProperties)
        #expect(saved.frontmatterExtensions["custom_source"]?.trimmingCharacters(in: .whitespacesAndNewlines) == "manual")
    }

    @Test func pastingOntoAPropertyDayPreservesScheduleAndExistingValues() async throws {
        let store = try await store()
        let transfer = ItemClipboard()
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let date = DatabaseField(name: "Registration", kind: .date)
        let status = DatabaseField(name: "Status", kind: .select, options: [.init(name: "New"), .init(name: "Called")])
        var source = Item(type: .event, title: "Service", listId: ItemList.inboxId,
                          due: when, end: when.addingTimeInterval(3600))
        source.customProperties = [.init(name: "Mileage", value: "12500")]
        #expect(DatabaseSchema.set(status.options[1].id.uuidString, field: status, in: &source))
        #expect(DatabaseSchema.set(ISO8601.string(from: when), field: date, in: &source))
        let payload = try await transfer.prepare(source, store: store)
        let chosenDay = ISO8601.string(from: Calendar.current.startOfDay(for: when.addingTimeInterval(86400)))
        let placement = QuickCaptureDraft(viewProperties: [
            .init(field: date, raw: chosenDay), .init(field: status, raw: status.options[0].id.uuidString)
        ])
        var draft = try QuickCaptureDraft.pasted(payload.items()[0], placement: placement)
        #expect(draft.viewProperties.last?.raw == status.options[1].id.uuidString)
        let pasted = try await transfer.paste(payload, into: .init(listId: source.listId), store: store,
                                               editedRoot: draft.makeItem(), propertyEdits: draft.viewProperties)
        #expect(pasted.due == source.due && pasted.end == source.end)
        #expect(pasted.customProperties.first == source.customProperties.first)
        #expect(DatabaseSchema.property(status, in: pasted) == DatabaseSchema.property(status, in: source))
        #expect(DatabaseSchema.property(date, in: pasted)?.value == chosenDay)
        draft.viewProperties[1].raw = ""
        let cleared = try await transfer.paste(payload, into: .init(listId: source.listId), store: store,
                                                editedRoot: draft.makeItem(), propertyEdits: draft.viewProperties)
        #expect(DatabaseSchema.property(status, in: cleared) == nil)
        #expect(DatabaseSchema.property(date, in: cleared)?.value == chosenDay)
    }

    @Test func copiesKeepRepeatAndMetadataButRemapHierarchy() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let root = Item(type: .event, title: "Meeting", body: "**Notes**", listId: "inbox", tags: ["work"],
            done: true, due: start, end: start.addingTimeInterval(3600), priority: .high, flagged: true,
            reminder: .init(enabled: true, early: .init(value: 10, unit: .minute)), recurrence: .init(rrule: "FREQ=WEEKLY"))
        let child = Item(type: .task, title: "Prepare", listId: "inbox", parentId: root.id)
        let pasted = ItemClipboard.copies([root, child], destination: .init(listId: "destination", section: "section"))
        #expect(pasted[0].id != root.id)
        #expect(pasted[1].parentId == pasted[0].id)
        #expect(pasted[0].recurrence == root.recurrence)
        #expect(pasted[0].reminder == root.reminder)
        #expect(pasted[0].body == root.body)
        #expect(pasted[0].priority == .high && pasted[0].flagged)
        #expect(!pasted[0].done && pasted[0].recurrenceOccurrences.isEmpty)
        #expect(pasted[0].due == start)
    }
    @Test func slotPasteKeepsEventDurationAndTaskInstant() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let slot = start.addingTimeInterval(86400)
        let event = Item(type: .event, title: "Event", listId: "inbox", due: start, end: start.addingTimeInterval(5400))
        let copied = ItemClipboard.copies([event], destination: .init(schedule: .init(start: slot, isAllDay: false)))[0]
        #expect(copied.due == slot && copied.end == slot.addingTimeInterval(5400))
        let task = Item(type: .task, title: "Task", listId: "inbox", due: start)
        let taskCopy = ItemClipboard.copies([task], destination: .init(schedule: .init(start: slot, isAllDay: false)))[0]
        #expect(taskCopy.due == slot && taskCopy.end == nil)
    }
    @Test func payloadRoundTripsMarkdownBodyAndAttachments() async throws {
        let store = try await store()
        let file = try await store.importAttachment(data: Data("attachment".utf8), originalFileName: "test.txt")
        let item = Item(type: .note, title: "Note", body: "[File](\(file.relativePath))\nBody", listId: ItemList.inboxId)
        let payload = try await ItemClipboard.shared.prepare(item, store: store)
        let decoded = try JSONDecoder().decode(ItemClipboardPayload.self, from: JSONEncoder().encode(payload))
        #expect(try decoded.items()[0].body.contains("Body"))
        #expect(decoded.attachments[file.relativePath] == Data("attachment".utf8))
    }
    @Test func escapedAttachmentLabelsAreIncludedInClipboardPayload() async throws {
        let store = try await store()
        let file = try await store.importAttachment(data: Data("attachment".utf8), originalFileName: "test.txt")
        let item = Item(type: .note, title: "Escaped", body: "[File \\[original\\]](../\(file.relativePath))", listId: ItemList.inboxId)
        let payload = try await ItemClipboard().prepare(item, store: store)
        #expect(payload.attachments[file.relativePath] == Data("attachment".utf8))
    }

    @Test func attachmentRestoreRewritesOnlyDestinationsAndRebasesToNewList() async throws {
        let store = try await store()
        let parent = ItemList(id: "attachment-parent", name: "Parent", icon: "folder", color: .blue,
                              createdAt: .now, modifiedAt: .now, position: 1)
        let child = ItemList(id: "attachment-child", name: "Child", icon: "folder", color: .blue,
                             createdAt: .now, modifiedAt: .now, position: 0, parentId: parent.id)
        try await store.addList(parent)
        try await store.addList(child)
        let oldPath = "Attachments/original.pdf"
        let example = "~~~markdown\n[Example](../\(oldPath))\n~~~\n\n`[Inline](../\(oldPath))`"
        let original = Item(type: .note, title: "Copied", body: "Path: \(oldPath)\n\n[\(oldPath)](../\(oldPath))\n\n\(example)", listId: ItemList.inboxId)
        let payload = try ItemClipboardPayload(documents: [FrontmatterCodec.encode(original)], attachments: [oldPath: Data("pdf bytes".utf8)])
        let pasted = try await ItemClipboard().paste(payload, into: .init(listId: child.id), store: store)
        let reference = try #require(MarkdownMediaReference.references(in: pasted.body).first)
        #expect(pasted.body.hasPrefix("Path: \(oldPath)"))
        #expect(reference.label == oldPath)
        #expect(reference.path.hasPrefix("../../Attachments/"))
        #expect(reference.path != "../../" + oldPath)
        #expect(pasted.body.hasSuffix(example + "\n"))
        let url = try await store.attachmentURL(for: reference.path)
        #expect(try Data(contentsOf: url) == Data("pdf bytes".utf8))
    }

    @Test func pasteRebasesExistingAttachmentWithoutDuplicatingItsFile() async throws {
        let store = try await store()
        let file = try await store.importAttachment(data: Data("image".utf8), originalFileName: "image.png")
        let original = Item(type: .note, title: "Source", body: "![Image](../../\(file.relativePath))", listId: ItemList.inboxId)
        let clipboard = ItemClipboard()
        let payload = try await clipboard.prepare(original, store: store)
        let pasted = try await clipboard.paste(payload, into: .init(listId: ItemList.inboxId), store: store)
        #expect(pasted.body == "![Image](../\(file.relativePath))\n")
    }

    @Test func copyingAttachmentSyntaxExamplesDoesNotRequireTheirFiles() async throws {
        let store = try await store()
        let body = "~~~markdown\n![Image](Attachments/example.png)\n~~~\n\n`[File](Attachments/example.pdf)`"
        let original = Item(type: .note, title: "Markdown help", body: body, listId: ItemList.inboxId)
        let payload = try await ItemClipboard().prepare(original, store: store)
        #expect(payload.attachments.isEmpty)
        #expect(try payload.items().first?.body == body + "\n")
        // Cleanup deliberately errs on the side of retaining an asset even
        // when a user has temporarily put its reference in a code example.
        #expect(MarkdownAttachmentIndex.referencedPaths(in: body) == ["Attachments/example.png", "Attachments/example.pdf"])
    }
    @Test func immediateCutMovesOnceThenCopies() async throws {
        let store = try await store()
        let root = Item(type: .task, title: "Cut root", listId: ItemList.inboxId)
        let child = Item(type: .note, title: "Child", listId: root.listId, parentId: root.id)
        try await store.add(root)
        try await store.add(child)
        let clipboard = ItemClipboard()
        try await clipboard.cut(root, store: store, undoManager: nil)
        #expect(store.item(root.id)?.deletedAt != nil)
        #expect(store.item(child.id)?.deletedAt != nil)
        let first = try await clipboard.paste(into: .init(listId: root.listId), store: store)
        #expect(first.id == root.id && first.deletedAt == nil)
        #expect(store.item(child.id)?.deletedAt == nil)
        let second = try await clipboard.paste(into: .init(listId: root.listId), store: store)
        #expect(second.id != root.id)
        #expect(store.items.contains { $0.parentId == second.id && $0.deletedAt == nil })
    }
    @Test func draftReadDoesNotCreateAnythingAndPasteInsertsBeneath() async throws {
        let store = try await store()
        let first = Item(type: .task, title: "First", listId: ItemList.inboxId, sortIndex: 0)
        let last = Item(type: .task, title: "Last", listId: ItemList.inboxId, sortIndex: 1)
        try await store.add(first); try await store.add(last)
        let clipboard = ItemClipboard()
        try await clipboard.copy(first, store: store)
        let count = store.items.count
        let payload = try clipboard.read()
        #expect(store.items.count == count)
        let pasted = try await clipboard.paste(payload, into: .init(listId: first.listId, afterId: first.id), store: store)
        let ordered = store.items.filter { [first.id, last.id, pasted.id].contains($0.id) }.sorted { $0.sortIndex < $1.sortIndex }
        #expect(ordered.map(\.id) == [first.id, pasted.id, last.id])
    }
    @Test func futureOccurrenceExclusionRoundTripsAndDoesNotAdvanceCurrent() throws {
        let current = Date(timeIntervalSince1970: 1_800_000_000)
        let future = current.addingTimeInterval(86400)
        let item = Item(type: .task, title: "Repeat", listId: ItemList.inboxId, due: current,
            recurrence: .init(rrule: "FREQ=DAILY", excludedDates: [ISO8601.string(from: future)]))
        let decoded = try FrontmatterCodec.decode(FrontmatterCodec.encode(item))
        #expect(decoded.due == current)
        #expect(decoded.recurrence?.excludes(future) == true)
        let next = try #require(CalendarTimelinePolicy.deletingCurrentOccurrence(from: decoded))
        #expect(next.due == future.addingTimeInterval(86400))
    }
    @Test func cutUndoRestoresTreeAndLaterPasteCopies() async throws {
        let store = try await store()
        let item = Item(type: .task, title: "Undo", listId: ItemList.inboxId)
        try await store.add(item)
        let clipboard = ItemClipboard()
        try await clipboard.cut(item, store: store, undoManager: nil)
        #expect(clipboard.canUndoCut)
        try await clipboard.undoCut()
        #expect(store.item(item.id)?.deletedAt == nil)
        #expect(!clipboard.canUndoCut)
        let pasted = try await clipboard.paste(into: .init(listId: item.listId), store: store)
        #expect(pasted.id != item.id)
    }

    @Test func consumedCutCannotMoveTwiceEvenAfterAnotherDeletion() async throws {
        let store = try await store()
        let item = Item(type: .task, title: "Once", listId: ItemList.inboxId)
        try await store.add(item)
        let clipboard = ItemClipboard()
        try await clipboard.cut(item, store: store, undoManager: nil)
        let payload = try clipboard.read()
        let moved = try await clipboard.paste(payload, into: .init(listId: item.listId), store: store)
        try await store.softDelete(moved.id)
        let copied = try await clipboard.paste(payload, into: .init(listId: item.listId), store: store)
        #expect(copied.id != moved.id)
    }

    @Test func cutDraftPreservesEditedMetadataAndChildScheduleOffsets() async throws {
        let store = try await store()
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let item = Item(type: .event, title: "Event", listId: ItemList.inboxId, due: time, end: time.addingTimeInterval(3600))
        let child = Item(type: .task, title: "Prepare", listId: item.listId, parentId: item.id, due: time.addingTimeInterval(-600))
        try await store.add(item); try await store.add(child)
        let clipboard = ItemClipboard()
        try await clipboard.cut(item, store: store, undoManager: nil)
        var draft = item
        draft.id = UUID()
        draft.due = time.addingTimeInterval(86400)
        draft.end = draft.due?.addingTimeInterval(5400)
        draft.flagged = true
        draft.priority = .high
        draft.tags = ["new"]
        draft.recurrence = .init(rrule: "FREQ=WEEKLY")
        let result = try await clipboard.paste(into: .init(listId: item.listId), store: store, editedRoot: draft)
        #expect(result.id == item.id)
        #expect(result.flagged && result.priority == .high && result.tags == ["new"])
        #expect(result.recurrence?.rrule == "FREQ=WEEKLY")
        #expect(store.item(child.id)?.due == time.addingTimeInterval(86400 - 600))
    }

    @Test func malformedClipboardFailsBeforeChangingLibrary() async throws {
        let store = try await store()
        let item = Item(type: .task, title: "Keep", listId: ItemList.inboxId)
        try await store.add(item)
        let before = store.items
        let payload = ItemClipboardPayload(documents: ["invalid"], attachments: [:])
        await #expect(throws: (any Error).self) {
            try await ItemClipboard().paste(payload, into: .init(listId: item.listId), store: store)
        }
        #expect(store.items == before)
    }

    @Test func nativeMenuUsesMediumHeaderAndCompactEditOrder() async throws {
        let store = try await store()
        let item = Item(type: .task, title: "Menu", listId: ItemList.inboxId)
        let actions = ItemActions(item: item, store: store, onOpen: {}, onDelete: {}, onError: { _ in })
        let header = try #require(actions.menu().children.first as? UIMenu)
        #expect(header.preferredElementSize == .medium)
        #expect(header.children.map(\.title) == ["Details", "Flag", "Delete"])
        #expect(actions.menu(compact: true).children.prefix(4).map(\.title) == ["Cut", "Copy", "Delete", "Duplicate"])
    }

}
