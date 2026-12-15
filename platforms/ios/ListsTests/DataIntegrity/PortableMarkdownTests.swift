import Foundation
import Testing
@testable import Lists

struct PortableMarkdownTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000.123456)

    private func render(_ document: Item, _ edit: (String) -> String = { $0 }) throws -> PortableMarkdown.File {
        let exported = try PortableMarkdown.export(document, as: .document)
        return try PortableMarkdown.read(Data(edit(String(decoding: exported, as: UTF8.self)).utf8), named: "A copy.md")
    }

    @Test func plainTextAndForeignHeadersKeepTheirSource() throws {
        let body = "# Starting point\n\n- [ ] Review **today**\n\n"
        let source = "\u{FEFF}" + body.replacingOccurrences(of: "\n", with: "\r\n")
        let read = try PortableMarkdown.read(Data(source.utf8), named: "Ideas for 海.md")
        #expect(read.content == .note && read.originalID == nil)
        #expect(read.item.title == "Ideas for 海")
        #expect(read.item.type == .note && read.item.body == body)
        #expect(try PortableMarkdown.export(read.item, as: .body) == Data(body.utf8))
        let foreign = "---\ntitle: Project\npeople: [Bob, Jane]\n---\n" + body
        let file = try PortableMarkdown.read(Data(foreign.utf8), named: "Notes.markdown")
        #expect(file.content == .preservedHeader)
        #expect(file.item.body == foreign && file.item.title == "Notes")
        #expect(try PortableMarkdown.compare(file, to: read.item, fields: []) == .new)
    }

    @Test func coordinatedReadOnlyAcceptsBoundedRegularFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("Project.md")
        let original = String(repeating: "## Idea\n", count: 10_000)
        try Data(original.utf8).write(to: url)
        let read = try await PortableMarkdown.readFile(at: url)
        #expect(read.item.title == "Project" && read.item.body == original)
        let link = root.appendingPathComponent("Alias.md")
        try files.createSymbolicLink(at: link, withDestinationURL: url)
        await #expect(throws: PortableMarkdown.Failure.unreadable) { try await PortableMarkdown.readFile(at: link) }
        await #expect(throws: PortableMarkdown.Failure.unreadable) { try await PortableMarkdown.readFile(at: root) }
        try Data(repeating: 65, count: PortableMarkdown.byteLimit + 1).write(to: url)
        await #expect(throws: PortableMarkdown.Failure.tooLarge) { try await PortableMarkdown.readFile(at: url) }
    }

    @Test func invalidTextAndOversizedFilesAreRejectedBeforeReview() {
        for data in [Data([0, 1]), Data([0xFF, 0xFE])] {
            #expect(throws: PortableMarkdown.Failure.notText) {
                try PortableMarkdown.read(data, named: "Unreadable.md")
            }
        }
        #expect(throws: PortableMarkdown.Failure.tooLarge) {
            try PortableMarkdown.read(Data(repeating: 65, count: PortableMarkdown.byteLimit + 1), named: "Large.md")
        }
    }

    @Test func unknownOrLossyMetadataNeverBecomesAnEditableTask() throws {
        let document = Item(type: .note, title: "Title", body: "Body", listId: "work")
        for newValue in ["type: future", "type: note\ntype: task", "type: note\nnote: &a [one]\nsection: *a",
                         "type: note\nrecurrence_occurrences:\n- broken: yes",
                         "type: note\nhistory: " + String(repeating: "[", count: 128) + String(repeating: "]", count: 128)] {
            let file = try render(document) { $0.replacingOccurrences(of: "type: note", with: newValue) }
            #expect(file.content == .preservedHeader)
            #expect(file.item.body.hasPrefix("---\n") && file.item.body.contains(newValue))
            #expect(file.originalID == nil)
        }
    }

    @Test func aFileCanNeverStartAnAlertOrAdoptAnExistingIdentityWhenCopied() throws {
        let item = Item(type: .task, title: "Fish & Chips *draft*", body: "[Local](Local.md)", listId: "team",
                        parentId: UUID(), tags: ["work"], done: true, completedAt: start, due: start,
                        reminder: Reminder(enabled: true), recurrence: Recurrence(rrule: "FREQ=DAILY"),
                        triggers: Triggers(alarm: TriggerToggle(enabled: true)))
        let file = try render(item)
        #expect(file.originalID == item.id)
        #expect(file.preview.due == file.item.due && file.preview.reminder == nil && file.preview.recurrence == nil)
        #expect(file.preview.triggers == nil && file.preview.recurrenceOccurrences.isEmpty)
        let copy = file.copy(into: ItemList.inboxId, now: start)
        #expect(copy.id != item.id && copy.parentId == nil && copy.listId == ItemList.inboxId)
        #expect(copy.title == item.title && copy.tags == item.tags && copy.type == item.type)
        #expect(copy.createdAt == start && copy.modifiedAt == start && !copy.done && copy.completedAt == nil)
        #expect(copy.calendarImport == nil && copy.reminder == nil && copy.triggers == nil)
        #expect(copy.recurrence == nil && copy.recurrenceOccurrences.isEmpty)
        #expect(copy.due == file.item.due && copy.body == item.body + "\n")
        #expect(try PortableMarkdown.compare(file, to: item, fields: []) == .unchanged)
    }

    @Test func documentRoundTripKeepsExactNativePrecisionAndUnknownKeys() throws {
        let field = DatabaseField(name: "Odometer", kind: .number)
        var local = Item(type: .note, title: "Old model", body: "Review the report", listId: "cars",
                         tags: ["work"], createdAt: start)
        local.frontmatterExtensions["future"] = "kind: external\nnested:\n- item\n"
        #expect(DatabaseSchema.set("61500", field: field, in: &local))
        let file = try render(local) {
            $0.replacingOccurrences(of: "Old model", with: "New model")
                .replacingOccurrences(of: "61500", with: "62650")
                .replacingOccurrences(of: "Review the report", with: "## Inspection\n\nTyres")
                .replacingOccurrences(of: "work", with: "travel")
                .replacingOccurrences(of: "\n", with: "\r\n")
        }
        #expect(file.originalID == local.id)
        guard case .update(let update) = try PortableMarkdown.compare(file, to: local, fields: [field]) else {
            Issue.record("Expected a reviewable document edit")
            return
        }
        #expect(update.original == local)
        #expect(update.changes == ["Title", "Text", "Tags", "Odometer"])
        #expect(update.proposed.customProperties.first?.value == "62650")
        #expect(update.proposed.body == "## Inspection\n\nTyres\n" && update.proposed.tags == ["travel"])
        #expect(update.proposed.createdAt == start)
        #expect(update.proposed.frontmatterExtensions == local.frontmatterExtensions)
        let invalid = try render(local) { $0.replacingOccurrences(of: "61500", with: "unknown") }
        guard case .copyOnly = try PortableMarkdown.compare(invalid, to: local, fields: [field]) else {
            Issue.record("A number cannot be replaced by text")
            return
        }
    }

    @Test func eventDatesCanMoveWithoutImportingAlerts() throws {
        var local = Item(type: .event, title: "Lunch", listId: "work", due: start,
                         end: start.addingTimeInterval(3600))
        let nextEnd = start.addingTimeInterval(7200)
        func longer(_ item: Item) throws -> PortableMarkdown.Match {
            let file = try render(item) {
                $0.replacingOccurrences(of: ISO8601.string(from: start.addingTimeInterval(3600)),
                                        with: ISO8601.string(from: nextEnd))
            }
            return try PortableMarkdown.compare(file, to: item, fields: [])
        }
        guard case .update(let update) = try longer(local) else { Issue.record("Expected an editable end"); return }
        #expect(update.changes == ["Date and time"])
        #expect(update.proposed.end.map(ISO8601.string(from:)) == ISO8601.string(from: nextEnd))
        #expect(update.proposed.due == local.due)
        local.reminder = .init(enabled: true)
        guard case .copyOnly = try longer(local) else { Issue.record("An active alert must be reviewed in Lists"); return }
        local.reminder = nil
        local.recurrence = Recurrence(rrule: "FREQ=WEEKLY")
        guard case .copyOnly = try longer(local) else { Issue.record("Cannot reschedule a series"); return }
    }

    @Test func missingRevisionNewerLocalEditAndUnsupportedChangesCannotReplaceOriginal() throws {
        var current = Item(type: .note, title: "Design", body: "Line", listId: "work")
        func blocked(_ file: PortableMarkdown.File) throws -> Bool {
            if case .copyOnly = try PortableMarkdown.compare(file, to: current, fields: []) { return true }
            return false
        }
        let noRevision = try PortableMarkdown.read(Data(FrontmatterCodec.encode(current).utf8), named: "Design.md")
        #expect(try blocked(noRevision))
        #expect(try blocked(render(current) { $0.replacingOccurrences(of: "type: note", with: "type: task") }))
        #expect(try blocked(render(current) { $0.replacingOccurrences(of: "list: work", with: "list: other") }))
        #expect(try blocked(render(current) { $0.replacingOccurrences(of: "type: note", with: "type: note\nfuture: new") }))
        let edit = try render(current) { $0 + "\nExternal edit" }
        current.body += "\nNewer work"
        #expect(try blocked(edit))
        current.deletedAt = start
        #expect(try blocked(edit))
    }
}

@MainActor struct PortableMarkdownStoreTests {
    private struct SilentScheduler: NotificationScheduling {
        func schedule(_ item: Item) async {}
        func cancel(_ id: UUID) async {}
    }

    private func open(_ url: URL, hooks: ItemStore.MaintenanceTestHooks = .init()) async throws -> ItemStore {
        let store = ItemStore(store: FileStore(root: url), scheduler: SilentScheduler(), maintenanceTestHooks: hooks)
        try await store.bootstrap()
        return store
    }

    private func prepare(_ store: ItemStore, _ id: UUID) throws -> PortableMarkdown.Update {
        let live = try #require(store.item(id))
        let data = try PortableMarkdown.export(live, as: .document)
        let new = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "Working draft", with: "Final draft")
            .replacingOccurrences(of: "Old text", with: "New text")
        let file = try PortableMarkdown.read(Data(new.utf8), named: "Revised.md")
        guard case .update(let update) = try PortableMarkdown.compare(file, to: live, fields: []) else {
            throw PortableMarkdown.Failure.changed
        }
        return update
    }

    @Test func copiesRebaseResolvedLinksWithoutRewritingLocalHeadingsOrExamples() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try await SampleData.prepareLinkedSamples(at: root)
        let store = try await open(root)
        var original = try #require(store.items.first { $0.title == "Buying a car" })
        let task = try #require(store.items.first { $0.title == "Call the seller" })
        let parentID = try #require(store.lists.first { $0.id == "example-cars" }?.id)
        let folder = ItemList(id: "archive-folder", name: "Archive", icon: "folder", color: .teal,
                              createdAt: .now, modifiedAt: .now, position: 0, parentId: parentID)
        try await store.addList(folder)
        let media = try await store.importAttachment(data: Data("report".utf8), originalFileName: "report.pdf")
        let oldLink = DocumentMarkdownIndex.portableDestination(from: original, to: task, lists: store.lists,
                                                                 documentFileNames: store.documentFileNamesById)
        let literal = "`[Sample](\(oldLink))`\n\n~~~md\n[Sample](\(oldLink))\n~~~"
        original.body += """

        [Call](\(oldLink)#notes)
        [Contents](#before-the-inspection)
        [Invoice](../\(media.relativePath))
        [Not in library](Another%20file.md)
        [Web](https://example.org/cars.md)

        \(literal)

        """
        try await store.update(original)
        let current = try #require(store.item(original.id))
        let data = try PortableMarkdown.export(current, as: .document)
        let file = try PortableMarkdown.read(data, named: "Cars.md")
        let imported = try await store.addMarkdownCopy(file, into: folder.id)
        let clipboard = ItemClipboard()
        let payload = try await clipboard.prepare(current, store: store)
        let pasted = try await clipboard.paste(payload, into: .init(listId: folder.id), store: store)
        let resolved = "[Call the seller](../../Research/Inspections/Call%20the%20seller.md \"lists:item:"
        #expect(store.item(imported)?.body.contains(resolved) == true)
        #expect(pasted.body.contains(resolved))
        // Text without a Lists header has no old folder. Stable preview
        // IDs are repaired on library load independently of copying.
        let plainSource = "[Call](\(oldLink)#notes)\n\n\(literal)\n"
        let bodyOnly = try PortableMarkdown.read(Data(plainSource.utf8), named: "Text.md")
        let plain = try await store.addMarkdownCopy(bodyOnly, into: folder.id)
        let reopened = try await open(root)
        #expect(reopened.item(current.id)?.body == current.body)
        #expect(reopened.item(plain)?.body == plainSource)
        for id in [imported, pasted.id] {
            let copy = try #require(reopened.item(id))
            #expect(copy.listId == folder.id)
            #expect(copy.body.contains("[Call](../../Research/Inspections/Call%20the%20seller.md#notes)"))
            #expect(copy.body.contains("[Call the seller](../../Research/Inspections/Call%20the%20seller.md \"lists:item:"))
            #expect(copy.body.contains("[Cars · Shortlist](../.list.yml#view-"))
            #expect(copy.body.contains("[Contents](#before-the-inspection)"))
            #expect(copy.body.contains("[Invoice](../../\(media.relativePath))"))
            #expect(copy.body.contains("[Not in library](Another%20file.md)"))
            #expect(copy.body.contains("[Web](https://example.org/cars.md)"))
            #expect(copy.body.contains(literal))
            #expect(DocumentPreviewBlock.blocks(in: copy.body).map(\.target) ==
                    DocumentPreviewBlock.blocks(in: current.body).map(\.target))
        }
    }

    @Test func recoverySurvivesReopeningAndRestoresWithoutDuplicatingAlerts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await open(root)
        let parent = Item(type: .note, title: "Project", body: "[Draft](Working%20draft.md)", listId: ItemList.inboxId)
        try await store.add(parent)
        let draft = Item(type: .task, title: "Working draft", body: "Old text", listId: parent.listId, parentId: parent.id,
                         due: Date(timeIntervalSince1970: 1_900_000_000), reminder: Reminder(enabled: true))
        try await store.add(draft)
        let review = try prepare(store, draft.id)
        let recovery = try await store.applyMarkdownUpdate(review)
        #expect(recovery != draft.id)
        #expect(store.item(draft.id)?.body == "New text\n")
        try await store.flushPendingWrites()
        let reopened = try await open(root)
        #expect(reopened.loadIssues.isEmpty)
        let updated = try #require(reopened.item(draft.id))
        #expect(updated.parentId == parent.id && updated.title == "Final draft")
        #expect(updated.reminder == draft.reminder && updated.due == draft.due)
        #expect(updated.body == "New text\n")
        #expect(reopened.item(parent.id)?.body.contains("Final%20draft.md") == true)
        let prior = try #require(reopened.item(recovery))
        #expect(prior.deletedAt != nil && prior.parentId == nil)
        #expect(prior.title == "Working draft (before import)" && prior.body == "Old text\n")
        #expect(prior.reminder == nil && prior.triggers == nil)
        try await reopened.restore(recovery)
        #expect(reopened.item(recovery)?.deletedAt == nil && reopened.item(recovery)?.reminder == nil)
        #expect(reopened.item(draft.id)?.body == "New text\n")
        await #expect(throws: PortableMarkdown.Failure.changed) {
            try await reopened.applyMarkdownUpdate(review)
        }
    }

    @Test func aFreshlyReopenedOriginalStillAcceptsTheExportRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await open(root)
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let end = try #require(Calendar.current.date(byAdding: .day, value: 3, to: start))
        let event = Item(type: .event, title: "Conference", body: "Day one", listId: ItemList.inboxId,
                         due: start, dueAllDay: true, end: end)
        try await store.add(event)
        let original = try #require(store.item(event.id))
        let data = try await PortableMarkdown.exportInBackground(original, as: .document)
        let reopened = try await open(root)
        let live = try #require(reopened.item(event.id))
        let file = try PortableMarkdown.read(data + Data("\nDay two".utf8), named: "Travel.md")
        let comparison = try await PortableMarkdown.compareInBackground(file, to: live, fields: [])
        guard case .update(let update) = comparison else { Issue.record("Revision lost on relaunch"); return }
        #expect(update.changes == ["Text"])
        try await reopened.applyMarkdownUpdate(update)
        let saved = try #require(reopened.item(event.id))
        #expect(saved.body == "Day one\n\nDay two" && saved.dueAllDay)
        #expect(saved.due == start && saved.end == end)
    }

    @Test func staleReviewCannotOverwriteNewWriting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await open(root)
        var draft = Item(type: .note, title: "Working draft", body: "Old text", listId: ItemList.inboxId)
        try await store.add(draft)
        let review = try prepare(store, draft.id)
        let before = Set(store.items.map(\.id))
        draft.body = "Latest"
        #expect(store.applyUpdateSync(draft))
        await #expect(throws: PortableMarkdown.Failure.changed) { try await store.applyMarkdownUpdate(review) }
        #expect(Set(store.items.map(\.id)) == before)
        let reopened = try await open(root)
        #expect(reopened.item(draft.id)?.body == "Latest\n")
    }

    @Test func competingEditWhileWritingRecoveryWins() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try await open(root)
        let draft = Item(type: .note, title: "Working draft", body: "Old text", listId: ItemList.inboxId)
        try await first.add(draft)
        @MainActor final class EditHook {
            weak var store: ItemStore?
            func change(_ id: UUID) {
                guard let store, var current = store.item(id) else { return }
                current.body = "Concurrent edit"
                #expect(store.applyUpdateSync(current))
            }
        }
        let hook = EditHook()
        let store = try await open(root, hooks: .init(mutationWriteCommitted: { hook.change(draft.id) }))
        let before = Set(store.items.filter { $0.deletedAt == nil }.map(\.id))
        hook.store = store
        let review = try prepare(store, draft.id)
        await #expect(throws: PortableMarkdown.Failure.changed) { try await store.applyMarkdownUpdate(review) }
        let reopened = try await open(root)
        #expect(reopened.item(draft.id)?.body == "Concurrent edit\n")
        #expect(Set(reopened.items.filter { $0.deletedAt == nil }.map(\.id)) == before)
        #expect(reopened.items.contains { $0.title == "Working draft (before import)" && $0.deletedAt != nil })
    }

    @Test func failedRecoveryWriteLeavesTheOriginalFileUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        let store = ItemStore(store: files, scheduler: SilentScheduler())
        try await store.bootstrap()
        let draft = Item(type: .note, title: "Working draft", body: "Old text", listId: ItemList.inboxId)
        try await store.add(draft)
        let review = try prepare(store, draft.id)
        let folder = try await files.listDirectory(for: draft.listId)
        let original = folder.appendingPathComponent(FileStore.documentBaseFileName(for: draft))
        let bytes = try Data(contentsOf: original)
        let before = Set(store.items.map(\.id))
        var prior = draft
        prior.title += " (before import)"
        let blocked = folder.appendingPathComponent(FileStore.documentBaseFileName(for: prior))
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { try await store.applyMarkdownUpdate(review) }
        #expect(try Data(contentsOf: original) == bytes)
        #expect(store.item(draft.id) == review.original)
        #expect(Set(store.items.map(\.id)) == before)
    }
}
