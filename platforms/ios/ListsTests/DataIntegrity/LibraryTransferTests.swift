import Foundation
import SwiftUI
import Testing
@testable import Lists

@MainActor @Suite(.serialized)
struct LibraryTransferTests {
    private let fm = FileManager.default

    private func directory() throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent("ListsTransfer-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func open(_ root: URL) async throws -> ItemStore {
        let store = ItemStore(store: FileStore(root: root), scheduler: TestStore.SilentScheduler())
        try await store.bootstrap()
        return store
    }

    private func sample(_ root: URL) async throws -> URL {
        try await SampleData.prepareLinkedSamples(at: root)
        return try LibraryExporter.exportLibrary(at: root)
    }

    @Test func reviewFreezesOriginalBytesAndTransfersTheLinkedSampleWithoutRewritingIt() async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let archive = try await sample(folder.appendingPathComponent("source"))
        defer { try? fm.removeItem(at: archive) }
        let destination = folder.appendingPathComponent("destination")
        let receiver = try await open(destination)
        let review = try await LibraryTransfer.review(archive)
        #expect(receiver.canReceiveLibrary)
        #expect(receiver.items.isEmpty)
        #expect(review.summary.lists == 4)
        #expect(review.summary.notes == 10)
        #expect(review.summary.tasks == 1)
        #expect(review.summary.roots.contains("Research"))
        // Simulate a provider syncing different bytes after the review.
        try Data("different".utf8).write(to: archive, options: .atomic)
        try await receiver.receiveLibrary(review)
        #expect(!receiver.canReceiveLibrary)
        #expect(Set(receiver.items.map(\.id)) == review.itemIDs)
        #expect(Set(receiver.lists.map(\.id)) == review.listIDs)
        for (name, data) in review.archive.files {
            #expect(try Data(contentsOf: destination.appendingPathComponent(name)) == data)
        }
        let reopened = try await open(destination)
        let parent = try #require(reopened.items.first { $0.title == "Buying a car" })
        #expect(reopened.items.first { $0.title == "Running costs" }?.parentId == parent.id)
        #expect(reopened.lists.first { $0.name == "Inspections" }?.parentId == parent.listId)
        #expect(reopened.lists.first { $0.name == "Cars" }?.databaseViews.isEmpty == false)
        #expect(parent.body.contains("lists:"))
        #expect(try Data(contentsOf: archive) == Data("different".utf8))
        await #expect(throws: LibraryArchive.Failure.notEmpty) { try await receiver.receiveLibrary(review) }
        var edited = parent
        edited.body += "\n\nVerify the next edit."
        try await receiver.update(edited)
        let latest = try await open(destination)
        #expect(latest.item(edited.id)?.body.contains("Verify the next edit.") == true)
        #expect(latest.items.count == review.itemIDs.count)
        #expect(latest.loadIssues.isEmpty)
    }

    @Test func fileBytesRecoveryDatesAndOpenSeriesSurviveAnExportAndImport() async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let original = try await open(folder.appendingPathComponent("from"))
        let bytes = Data([0x01, 0xFF, 0x11, 0x00])
        let media = try await original.importAttachment(data: bytes, originalFileName: "recording.aac")
        let list = ItemList.inboxId
        let text = "See [clip](../" + media.relativePath + ")\n"
        let check = Item(type: .task, title: "_Café ☕️", body: text, listId: list,
                         due: Date().addingTimeInterval(30_000), reminder: .init(enabled: true),
                         recurrence: .init(rrule: "FREQ=DAILY"))
        try await original.add(check)
        let event = Item(type: .event, title: "Weekend", listId: list, due: .now, end: Date().addingTimeInterval(3_600))
        try await original.add(event)
        let local = folder.appendingPathComponent("Guide 100%.txt")
        try bytes.write(to: local)
        let first = try await original.importStandaloneFile(fileURL: local, into: list)
        let second = try await original.importStandaloneFile(fileURL: local, into: list)
        let trashed = try await original.deleteStandaloneFile(second)
        let url = try await original.exportLibrary()
        defer { try? fm.removeItem(at: url) }

        let review = try await LibraryTransfer.review(url)
        #expect(review.summary.files == 1 && review.summary.deleted == 1)
        #expect(review.summary.attachments == 1)
        #expect(review.summary.alerts == 1 && review.summary.events == 1 && review.summary.tasks == 1)
        let destination = folder.appendingPathComponent("to")
        let receiver = try await open(destination)
        try await receiver.receiveLibrary(review)
        let copy = try await open(destination)
        #expect(copy.standaloneFiles.map(\.id) == [first.id])
        #expect(copy.recentlyDeletedFiles.map(\.id) == [trashed.id])
        #expect(copy.item(check.id)?.reminder?.enabled == true)
        #expect(copy.item(check.id)?.recurrenceOccurrences.map(\.id) == original.item(check.id)?.recurrenceOccurrences.map(\.id))
        #expect(copy.item(check.id)?.body == text)
        #expect(try Data(contentsOf: destination.appendingPathComponent(media.relativePath)) == bytes)
        #expect(copy.item(event.id)?.title == event.title)
        #expect(copy.loadIssues.isEmpty)
    }

    @Test(arguments: ["item", "list", "hidden", "header", "deleted", "index"])
    func neverReplacesAnExistingOrChangedLibrary(_ change: String) async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let url = try await sample(folder.appendingPathComponent("from"))
        defer { try? fm.removeItem(at: url) }
        let review = try await LibraryTransfer.review(url)
        let destination = folder.appendingPathComponent("to")
        let receiver = try await open(destination)
        let item = Item(type: .task, title: "Added during review", listId: ItemList.inboxId)
        let header = destination.appendingPathComponent("Inbox/.list.yml")
        let hidden = destination.appendingPathComponent(".recovery")
        let index = destination.appendingPathComponent(".standalone-files.json")
        switch change {
        case "item", "deleted":
            try await receiver.add(item)
            if change == "deleted" { try await receiver.softDelete(item.id) }
        case "list":
            var inbox = try #require(receiver.lists.first)
            inbox.databaseFields = [DatabaseField(name: "Price", kind: .number)]
            try await receiver.updateList(inbox)
        case "hidden": try Data("Keep".utf8).write(to: hidden)
        case "index": try Data("[]".utf8).write(to: index)
        default:
            var bytes = try Data(contentsOf: header)
            bytes.append(Data("\n# My edits\n".utf8))
            try bytes.write(to: header)
        }
        let before = try Data(contentsOf: header)
        await #expect(throws: LibraryArchive.Failure.notEmpty) { try await receiver.receiveLibrary(review) }
        #expect(try Data(contentsOf: header) == before)
        #expect(receiver.lists.count == 1)
        #expect(receiver.items.allSatisfy { $0.id == item.id })
        if ["item", "deleted"].contains(change) {
            let reopened = try await open(destination)
            #expect(reopened.item(item.id)?.title == item.title)
            #expect((reopened.item(item.id)?.deletedAt != nil) == (change == "deleted"))
        }
        if change == "hidden" { #expect(try Data(contentsOf: hidden) == Data("Keep".utf8)) }
        if change == "index" { #expect(try Data(contentsOf: index) == Data("[]".utf8)) }
    }

    @Test func aRestartedEmptyLibraryCanReceiveAnotherLibrary() async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let source = folder.appendingPathComponent("from")
        let destination = folder.appendingPathComponent("to")
        _ = try await open(destination)
        let url = try await sample(source)
        defer { try? fm.removeItem(at: url) }
        let review = try await LibraryTransfer.review(url)
        let reopened = try await open(destination)
        #expect(reopened.canReceiveLibrary)
        try await reopened.receiveLibrary(review)
        #expect(reopened.items.count == 11)
        #expect(reopened.loadIssues.isEmpty)
    }

    @Test func aMissingFileOrEnormousProviderItemFailsWithoutReadingItsBody() async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Huge.zip")
        await #expect(throws: LibraryArchive.Failure.unavailable) { _ = try await LibraryTransfer.review(file) }
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(LibraryArchive.byteLimit) + 1)
        try handle.close()
        await #expect(throws: LibraryArchive.Failure.tooLarge) { _ = try await LibraryTransfer.review(file) }
        let link = folder.appendingPathComponent("Alias.zip")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        await #expect(throws: LibraryArchive.Failure.unavailable) { _ = try await LibraryTransfer.review(link) }
        await #expect(throws: LibraryArchive.Failure.unavailable) { _ = try await LibraryTransfer.review(folder) }
    }

    @Test func malformedOffsetsCRCAndUntrustedNamesFailBeforeStaging() async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        try Data("contents".utf8).write(to: folder.appendingPathComponent("Sample.md"))
        try Data("second".utf8).write(to: folder.appendingPathComponent("Second.md"))
        let url = try LibraryExporter.exportLibrary(at: folder)
        defer { try? fm.removeItem(at: url) }
        let data = try Data(contentsOf: url)
        let archive = try LibraryArchive(data)
        #expect(archive.files["Sample.md"] == Data("contents".utf8))
        for truncated in [0, 1, 21, 22, 25, 48, data.count - 2, data.count - 1] {
            #expect(throws: LibraryArchive.Failure.invalidArchive) { _ = try LibraryArchive(data.prefix(truncated)) }
        }
        let payload = try #require(data.range(of: Data("contents".utf8)))
        let table = try #require(data.range(of: Data([0x50, 0x4B, 0x01, 0x02]))).lowerBound
        for offset in [0, 8, 27, payload.lowerBound, table, table + 8, table + 29,
                       table + 39, table + 42, data.count - 6, data.count - 1] {
            var changed = data
            changed[offset] ^= 0xFF
            #expect(throws: LibraryArchive.Failure.invalidArchive) { _ = try LibraryArchive(changed) }
        }
        let name = Data("Sample.md".utf8)
        let local = try #require(data.range(of: name))
        let central = try #require(data.range(of: name, options: .backwards))
        for replacement in ["../bad.md", "x/../a.md", "/other.md", "xx:xxy.md", "a\\bcde.md",
                            "a\0bcde.md", "second.md", "Second.md"] {
            var changed = data
            let bytes = Data(replacement.utf8)
            try #require(name.count == bytes.count)
            changed.replaceSubrange(local, with: bytes)
            changed.replaceSubrange(central, with: bytes)
            #expect(throws: LibraryArchive.Failure.invalidArchive) { _ = try LibraryArchive(changed) }
        }
    }

    @Test(arguments: ["journal", "list", "loop", "missing", "duplicate", "wrongFolder", "record",
                      "unknown", "tags", "ordered", "recurrence", "structure", "attachmentList"])
    func refusesAmbiguousInventoriesAndInvalidDocuments(_ kind: String) async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let root = folder.appendingPathComponent("Source")
        let files = FileStore(root: root)
        try await files.ensureRoot()
        try await files.writeList(.makeInbox())
        let list = ItemList(id: "home", name: "Home", icon: "house", color: .sage,
                            createdAt: .now, modifiedAt: .now, position: 1)
        try await files.writeList(list)
        var item = Item(type: .task, title: "Return books", listId: list.id)
        if kind == "loop" { item.parentId = item.id }
        if kind == "missing" { item.parentId = UUID() }
        if kind == "tags" { item.tags = ["Tag", "tag"] }
        if kind == "ordered" { item.sortIndex = .max }
        if kind == "recurrence" { item.recurrence = .init(rrule: "FREQ=DAILY;INTERVAL=0") }
        try await files.writeItem(item)
        let name = try #require(await files.documentFileNames()[item.id])
        let document = root.appendingPathComponent("Home/" + name)
        let header = root.appendingPathComponent("Home/.list.yml")
        switch kind {
        case "journal": try Data("[]".utf8).write(to: root.appendingPathComponent(".pending-restore.json"))
        case "list": try Data("not a list".utf8).write(to: header)
        case "structure": try Data(String(repeating: "[", count: 4_096).utf8).write(to: header)
        case "unknown": try Data("Loose Markdown".utf8).write(to: document)
        case "duplicate": try fm.copyItem(at: document, to: root.appendingPathComponent("Home/copy.md"))
        case "wrongFolder": try fm.moveItem(at: document, to: root.appendingPathComponent("Inbox/moved.md"))
        case "record": try Data("[{}]".utf8).write(to: root.appendingPathComponent(".standalone-files.json"))
        case "attachmentList":
            try fm.moveItem(at: root.appendingPathComponent("Home"), to: root.appendingPathComponent("Attachments"))
        default: break
        }
        let url = try LibraryExporter.exportLibrary(at: root)
        defer { try? fm.removeItem(at: url) }
        await #expect(throws: LibraryArchive.Failure.incomplete) { _ = try await LibraryTransfer.review(url) }
        #expect(fm.fileExists(atPath: root.appendingPathComponent("Inbox/.list.yml").path))
    }

    @Test func exportNeverFollowsAnOutsideFile() async throws {
        let folder = try directory()
        defer { try? fm.removeItem(at: folder) }
        let root = folder.appendingPathComponent("Source")
        _ = try await open(root)
        let secret = folder.appendingPathComponent("Other.md")
        try Data("outside".utf8).write(to: secret)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Inbox/Other.md"), withDestinationURL: secret)
        #expect(throws: (any Error).self) { _ = try LibraryExporter.exportLibrary(at: root) }
    }
}

@MainActor @Suite(.serialized)
struct LibraryTransferRenderTests: HostedViewTests {
    @Test func reviewShowsAlertsBeforeImportAndProtectsAnExistingCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Review-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("from")
        try await SampleData.prepareLinkedSamples(at: original, snoozedAt: .now)
        let zip = try LibraryExporter.exportLibrary(at: original)
        defer { try? fm.removeItem(at: zip) }
        let transfer = try LibraryTransfer(archive: LibraryArchive(Data(contentsOf: zip)),
                                           name: "Lists-20261216-090000-ABC12345.zip")
        let store = ItemStore(store: FileStore(root: root.appendingPathComponent("to")),
                              scheduler: TestStore.SilentScheduler())
        try await store.bootstrap()
        #expect(transfer.summary.alerts == 1)
        #expect(store.canReceiveLibrary)
        let review = LibraryTransferReview(transfer: transfer, store: store) { Issue.record("Unexpected import") }
        try await render(NavigationStack { ExportLibraryView(store: store) },
                         name: "transfer-receive", width: 460, scheme: .light)
        try await render(review, name: "transfer-summary", width: 410, scheme: .light)
        #expect(store.items.isEmpty)
        #expect(store.canReceiveLibrary)
        try await store.receiveLibrary(transfer)
        #expect(!store.canReceiveLibrary)
        let imported = store.items
        try await render(review, name: "transfer-protected", width: 422, scheme: .dark)
        try await render(NavigationStack { ExportLibraryView(store: store) },
                         name: "transfer-large", width: 340, size: .accessibility1, scheme: .dark)
        #expect(store.items == imported)
        #expect(store.items.count == 11)
    }
}
