import Foundation
import Testing
@testable import Lists

struct TelevisionShareTests {
    private let code = "0925"

    private var sample: TelevisionList {
        let row = TelevisionList.Row(id: 0, title: "Pick up tent", kind: .task,
                                     group: "Weekend", flagged: true, schedule: nil)
        return .init(title: "Camping", rows: [row], omitted: 0)
    }

    @Test func oneListOnlyWithNoIdentifiersBodiesChildrenOrHiddenTitles() throws {
        var list = ItemList.makeInbox()
        list.name = "Camping"
        let section = ListSection(name: "Supplies", position: 0)
        list.sections = [section]
        let now = Date()
        let task = Item(type: .task, title: "Get fuel", body: "private-body", listId: list.id,
                        section: section.id.uuidString, tags: ["private-tag"], flagged: true)
        let event = Item(type: .event, title: "Meet up", listId: list.id, due: now.addingTimeInterval(3_600))
        let note = Item(type: .note, title: "Journal", body: "private-text", listId: list.id, sortIndex: 1)
        var items = [
            task, event, note,
            Item(type: .task, title: "Hidden", listId: "sublist"),
            Item(type: .task, title: "Nested", listId: list.id, parentId: task.id),
            Item(type: .task, title: "Done", listId: list.id, done: true),
            Item(type: .task, title: "Removed", listId: list.id, deletedAt: now),
            Item(type: .event, title: "Past", listId: list.id,
                 due: now.addingTimeInterval(-172_800), end: now.addingTimeInterval(-86_400))
        ]
        let preview = try #require(TelevisionListBuilder.preview(of: list, items: items, includeNotes: false, now: now))
        #expect(preview.rows.map(\.title) == ["Meet up", "Get fuel"])
        #expect(preview.rows.first?.schedule != nil)
        #expect(preview.rows.last?.group == "Supplies")
        #expect(preview.rows.last?.flagged == true)
        let bytes = try TelevisionMessage.show(preview).framed()
        for secret in [task.id.uuidString, "private-body", "private-tag", "Journal", "private-text", section.id.uuidString] {
            #expect(bytes.range(of: Data(secret.utf8)) == nil)
        }
        let withNotes = try #require(TelevisionListBuilder.preview(of: list, items: items, includeNotes: true, now: now))
        #expect(withNotes.rows.map(\.title) == ["Meet up", "Journal", "Get fuel"])
        #expect(try TelevisionMessage.show(withNotes).framed().range(of: Data("private-text".utf8)) == nil)
        items[0].title = "Added after preview"
        #expect(preview.rows.last?.title == "Get fuel")
        list.deletedAt = now
        #expect(TelevisionListBuilder.preview(of: list, items: items, includeNotes: true) == nil)
    }

    @Test func savedFilterRestrictsThePreviewAndNeverDisclosesItsRules() throws {
        var list = ItemList.makeInbox()
        let field = DatabaseField(name: "Private amount", kind: .number)
        list.databaseFields = [field]
        var view = DatabaseView()
        view.name = "My budget"
        view.filters = [DatabaseFilter(field: field.key, operation: "less", value: "18000")]
        view.sorts = [DatabaseSort(field: field.key)]
        list.databaseViews = [view]
        var items = [Item]()
        for (index, amount) in ["17000", "20000", "9000"].enumerated() {
            var car = Item(type: .note, title: "Car \(index)", listId: list.id, sortIndex: index)
            _ = DatabaseSchema.set(amount, field: field, in: &car)
            items.append(car)
        }
        let snapshot = try #require(TelevisionListBuilder.preview(of: list, items: items, includeNotes: true, filterID: view.id))
        #expect(snapshot.rows.map(\.title) == ["Car 2", "Car 0"])
        #expect(snapshot.omitted == 0)
        let packet = try TelevisionMessage.show(snapshot).framed()
        for secret in ["Car 1", field.name, field.key, "17000", "18000", view.name] {
            #expect(packet.range(of: Data(secret.utf8)) == nil)
        }
        let hidden = TelevisionListBuilder.preview(of: list, items: items, includeNotes: false, filterID: view.id)
        #expect(hidden?.rows.isEmpty == true)
        list.databaseViews[0].filters[0].field = "missing"
        #expect(TelevisionListBuilder.preview(of: list, items: items, includeNotes: true, filterID: view.id) == nil)
        list.databaseViews.removeAll()
        #expect(TelevisionListBuilder.preview(of: list, items: items, includeNotes: true, filterID: view.id) == nil)
    }

    @Test func longTitlesStayReadableAndBounded() throws {
        var list = ItemList.makeInbox()
        list.name = String(repeating: "🍉", count: 120)
        let title = String(repeating: "🍎🥭🥝", count: 160)
        let items = (0..<55).map { n in
            Item(type: .task, title: "\(n) " + title, listId: list.id, sortIndex: n)
        }
        let snapshot = try #require(TelevisionListBuilder.preview(of: list, items: items, includeNotes: false))
        #expect(snapshot.rows.count == 50)
        #expect(snapshot.omitted == 5)
        #expect(snapshot.valid)
        #expect(snapshot.rows.allSatisfy { $0.title.hasSuffix("…") })
        let frame = try TelevisionMessage.show(snapshot).framed()
        var decoder = TelevisionMessage.Decoder()
        var result: [TelevisionMessage] = []
        for data in stride(from: 0, to: frame.count, by: 991) {
            result += try decoder.append(Data(frame.dropFirst(data).prefix(991)))
        }
        #expect(result == [.show(snapshot)])
    }

    @Test func reviewMustMatchOneLiveRequestAndConfirmationComesFromTheScreen() throws {
        var approval = TelevisionApproval()
        #expect(approval.approve(sample, matching: code) == nil)
        #expect(approval.receive(.request(code)) == true)
        #expect(approval.state == .reviewing(code))
        #expect(approval.receive(.keepAlive) == true)
        #expect(approval.approve(sample, matching: "2233") == nil)
        #expect(approval.approve(.init(title: "Empty", rows: [], omitted: 0), matching: code) == nil)
        let approved = approval.approve(sample, matching: code)
        let payload = try #require(approved)
        #expect(payload == .show(sample))
        #expect(approval.state == .sending)
        #expect(approval.approve(sample, matching: code) == nil)
        var remote = TelevisionScreen()
        remote.receive(payload)
        #expect(remote.list == sample)
        #expect(approval.receive(.shown) == true)
        #expect(approval.state == .showing)
        #expect(approval.receive(.keepAlive) == true)
        remote.receive(.keepAlive)
        #expect(remote.list == sample)
        remote.receive(.stop)
        remote.receive(payload)
        #expect(remote.ended && remote.list == nil)
        #expect(approval.receive(.stop) == false)
        #expect(approval.approve(sample, matching: code) == nil)
    }

    @Test func unexpectedMessagesFailClosedAndASecondPayloadBlanksTheScreen() {
        for unexpected: TelevisionMessage in [.shown, .request("1"), .keepAlive, .show(sample), .stop] {
            var approval = TelevisionApproval()
            #expect(approval.receive(unexpected) == false)
            #expect(approval.receive(.request(code)) == false)
            #expect(approval.approve(sample, matching: code) == nil)
        }
        var approval = TelevisionApproval()
        #expect(approval.receive(.request(code)) == true)
        #expect(approval.receive(.request("1234")) == false)
        #expect(approval.approve(sample, matching: code) == nil)
        var remote = TelevisionScreen()
        remote.receive(.show(sample))
        remote.receive(.show(sample))
        #expect(remote.ended && remote.list == nil)
    }

    @Test func fragmentedHeaderJoinedPacketsAndInvalidLengths() throws {
        var decoder = TelevisionMessage.Decoder()
        let request = try TelevisionMessage.request(code).framed()
        let joined = try TelevisionMessage.keepAlive.framed() + TelevisionMessage.stop.framed()
        #expect(try decoder.append(Data(request.prefix(3))).isEmpty)
        #expect(try decoder.append(Data(request.dropFirst(3)) + joined) == [.request(code), .keepAlive, .stop])
        for header in [Data(repeating: 0, count: 4), Data(repeating: 255, count: 4)] {
            var bad = TelevisionMessage.Decoder()
            #expect(throws: TelevisionMessage.Failure.self) { try bad.append(header) }
        }
        let invalid = TelevisionList(title: "Too many", rows: sample.rows, omitted: Int.max)
        #expect(throws: TelevisionMessage.Failure.self) { try TelevisionMessage.show(invalid).framed() }
        #expect(throws: TelevisionMessage.Failure.self) { try TelevisionMessage.request("٠٩٢٥").framed() }
    }

    #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
    @MainActor @Test func aDismissedRequestCannotShowInANewSessionAndLeavingClearsThePreview() throws {
        let sharing = TelevisionSharing()
        sharing.previewRequest()
        let first = try #require(sharing.request)
        sharing.show(sample, for: first)
        #expect(sharing.displayed == nil && !sharing.confirmed)
        #expect(sharing.claim(first.id))
        #expect(!sharing.claim(first.id))
        sharing.stop(first.id)
        sharing.previewRequest()
        let second = try #require(sharing.request)
        #expect(first.id != second.id)
        #expect(sharing.claim(second.id))
        sharing.show(sample, for: first)
        sharing.stop(first.id)
        #expect(sharing.request?.id == second.id && sharing.displayed == nil)
        sharing.show(sample, for: second)
        #expect(sharing.displayed == sample && sharing.confirmed)
        sharing.stopDisplaying()
        #expect(sharing.request == nil && sharing.displayed == nil && !sharing.confirmed)
    }
    #endif
}
