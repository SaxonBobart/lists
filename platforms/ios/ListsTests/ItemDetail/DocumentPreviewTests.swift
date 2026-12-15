import Foundation
import SwiftUI
import Testing
@testable import Lists

@MainActor struct DocumentPreviewTests {
    private let notes = ItemList(id: "notes", name: "Notes", icon: "doc", color: .blue,
                                 createdAt: .now, modifiedAt: .now, position: 0)
    private let cars = ItemList(id: "cars/% 🛞", name: "Cars (2027)", icon: "car", color: .teal,
                                createdAt: .now, modifiedAt: .now, position: 1)
    private var page: Item { Item(type: .note, title: "Looking", listId: notes.id) }
    private var task: Item { Item(type: .task, title: "Call [first] 🧑🏽‍🔧", listId: cars.id) }

    @Test func ordinaryLinksAndLocalChecklistsStayOrdinaryAndExamplesStayLiteral() throws {
        let page = page, task = task
        let target = DocumentPreviewTarget.item(task.id)
        let link = try #require(target.markdown(from: page, items: [task], lists: [notes, cars]))
        let plain = try #require(target.markdown(from: page, items: [task], lists: [notes, cars], asPreview: false))
        let lines = ["- [ ] Call", plain, "See " + link, link + " in context", "    " + link, ">" + link,
                     "`" + link + "`", "~~~md", link, "~~~", "| " + link + " |", "😀", link]
        let text = lines.joined(separator: "\n")
        let blocks = DocumentPreviewBlock.blocks(in: text)
        #expect(blocks.count == 1)
        let block = try #require(blocks.first)
        #expect(block.target == target)
        #expect(block.source == link)
        #expect(block.label == task.title)
        #expect(block.matches(text))
        #expect(!block.matches("moved\n" + text))
        #expect(!block.matches(text + " new writing"))
        #expect(NSMaxRange(block.range) == text.utf16.count)
        let parsed = try #require(MarkdownInlineLink.links(in: link).first)
        #expect(parsed.destination.hasSuffix(".md"))
        #expect(parsed.previewTarget == target)
        #expect((link as NSString).substring(with: parsed.destinationRange) == parsed.destination)
        #expect(DocumentMarkdownIndex.resolveInternalDestination(
            parsed.destination, from: page, items: [task], lists: [notes, cars])?.itemId == task.id)
        #expect(DocumentPreviewTarget.item(page.id).markdown(from: page, items: [page], lists: [notes]) == nil)
        for bad in ["[a](a.md \"just a title\")", "[a](a.md \"lists:item:invalid\")",
                    "[a](a.md \"lists:list:one\")", "[a](https://host/file.md" + target.titleSuffix + ")",
                    "[a](.list.yml \"lists:list:one/broken\")", "[a](.list.yml \"lists:list:\")"] {
            #expect(DocumentPreviewBlock.blocks(in: bad).isEmpty)
        }
    }

    @Test func movedPathsRetainIDsAndDoNotRebindDeletedTargets() throws {
        var page = page, task = task, cars = cars
        let view = DatabaseView()
        cars.databaseViews = [view]
        let list = DocumentListDestination(id: cars.id, viewID: view.id)
        let targets: [DocumentPreviewTarget] = [.item(task.id), .list(list)]
        let before = [notes, cars]
        let links = try targets.map { try #require($0.markdown(from: page, items: [task], lists: before)) }
        page.body = links.joined(separator: "\n") + "\n~~~\n" + links[0] + "\n~~~"
        #expect(links[1].components(separatedBy: view.id.uuidString.lowercased()).count == 2)
        let oldSource = page, oldTarget = task
        let oldItems = [page, task]
        var nested = notes
        nested.id = "sub"
        nested.name = "Nested"
        nested.parentId = notes.id
        page.listId = nested.id
        cars.name = "Compare cars"
        task.title = "Revised"
        let after = [notes, nested, cars]
        page.body = DocumentMarkdownIndex.rewritingPortableDestinations(
            in: page, oldSource: oldSource, oldItems: oldItems, oldLists: before,
            newItems: [page, task], newLists: after, newDocumentFileNames: [task.id: "Revised (2).md"])
        let updated = MarkdownInlineLink.links(in: page.body)
        #expect(updated.compactMap(\.previewTarget) == targets)
        #expect(updated.first?.destination == "../../Compare%20cars/Revised%20%282%29.md")
        let viewPath = try #require(updated.last?.destination)
        #expect(viewPath.hasPrefix("../../Compare%20cars/.list.yml#view-"))
        #expect(DocumentMarkdownIndex.resolveListDestination(viewPath, from: page, lists: after) == list)
        #expect(page.body.hasSuffix(links[0] + "\n~~~"))
        let entries = DocumentMarkdownIndex.links(in: page, items: [page, task], lists: after)
        #expect(entries.first?.destination == .internalItem(task.id, heading: nil))
        #expect(entries.last?.destination == .list(list))
        #expect(DocumentMarkdownIndex.backlinks(to: task.id, items: [page, task], lists: after).count == 1)
        var impostor = oldTarget
        impostor.id = UUID()
        let missing = DocumentMarkdownIndex.links(in: oldSource, items: [oldSource, impostor], lists: before)
        guard case .unresolved = missing.first?.destination else {
            Issue.record("A new document with the same name must not inherit the old link.")
            return
        }
        var noView = cars
        noView.databaseViews.removeAll()
        let unavailable = DocumentPreview.resolve(Set(targets), sourceID: page.id, items: [page, impostor],
                                                  lists: [notes, nested, noView])
        #expect(unavailable.values.allSatisfy { $0.isMissing })
        #expect(DocumentMarkdownIndex.backlinks(to: impostor.id, items: [oldSource, impostor], lists: before).isEmpty)
    }

    @Test func savedPreviewHonoursFiltersAndSortsAndCapsContentWithoutRecursion() throws {
        var cars = cars
        var view = DatabaseView()
        view.name = "Worth a look"
        view.filters = [DatabaseFilter(field: "title", operation: "contains", value: "car")]
        view.sorts = [DatabaseSort(field: "title", ascending: false)]
        cars.databaseViews = [view]
        var page = page
        page.title = "Car 99"
        page.listId = cars.id
        let target = DocumentPreviewTarget.list(.init(id: cars.id, viewID: view.id))
        let items = ["Car 4", "Car 10", "Car 1", "Out of view", "Car 2"].map {
            Item(type: .task, title: $0, listId: cars.id)
        }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = ListViewPreferences(defaults: defaults)
        prefs.setShowCompleted(false, for: cars.id)
        func preview(_ items: [Item], keeping ids: Set<UUID> = []) throws -> DocumentPreview {
            try #require(DocumentPreview.resolve([target], sourceID: page.id, items: [page] + items,
                                                 lists: [cars], retaining: ids, preferences: prefs)[target])
        }
        let live = try preview(items)
        #expect(live.header?.count == 4)
        #expect(live.rows.map(\.title) == ["Car 10", "Car 4", "Car 2"])
        var done = items
        done[1].done = true
        #expect(try preview(done, keeping: [items[1].id]).rows.first?.done == true)
        #expect(try preview(done).rows.map(\.title) == ["Car 4", "Car 2", "Car 1"])
        #expect(try preview([]).isMissing == false)
        #expect(try preview([]).rows.isEmpty)
        let selfTarget = DocumentPreviewTarget.item(page.id)
        #expect(DocumentPreview.resolve([selfTarget], sourceID: page.id, items: [page], lists: [cars])[selfTarget]?.isMissing == true)
    }

    @Test func linkedSampleRoundTripsWithRealFieldsAndRelativePaths() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try await SampleData.prepareLinkedSamples(at: root)
        try await SampleData.prepareLinkedSamples(at: root)
        let data = try await FileStore(root: root).loadAll()
        #expect(data.quarantined.isEmpty)
        let items = data.lists.flatMap(\.items), lists = data.lists.map(\.list)
        let saved = try #require(lists.first { $0.id == "example-cars" }?.databaseViews)
        #expect(saved.map(\.layout) == ["table", "columns", "calendar"])
        let page = try #require(items.first { $0.title == "Buying a car" })
        #expect(items.filter { $0.parentId == page.id }.count == 1)
        let targets = DocumentPreviewBlock.blocks(in: page.body).map(\.target)
        #expect(targets.count == 2)
        let cards = DocumentPreview.resolve(Set(targets), sourceID: page.id, items: items, lists: lists)
        let row = try #require(cards.values.first { $0.header == nil }?.rows.first)
        #expect(row.title == "Call the seller")
        #expect(row.canComplete)
        let shortlist = try #require(cards.values.first { $0.header != nil })
        #expect(shortlist.header?.count == 4)
        #expect(shortlist.rows.first?.title == "2020 i30")
        let expected = 54_000.formatted()
        #expect(shortlist.rows.first?.subtitle == "Odometer (km) · " + expected)
    }
}
