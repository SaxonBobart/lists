import Foundation
import Testing
@testable import Lists

struct DatabaseTableOutputTests {
    private let list = ItemList.makeInbox()

    private func table(_ items: [Item], view: DatabaseView, fields: [DatabaseField] = [],
                       collapsed: Set<UUID> = []) -> DatabaseTableOutput {
        let rows = DatabaseQuery.rows(items: items, view: view, list: list, fields: fields, collapsed: collapsed)
        let groups = DatabaseQuery.groups(rows: rows, view: view, list: list, fields: fields)
        return DatabaseTableOutput(groups: groups, list: list, view: view, fields: fields)
    }

    @Test func onlyMatchingRowsAndChosenColumnsLeaveTheView() throws {
        let details = DatabaseField(name: "Phone")
        let status = DatabaseField(name: "Status", kind: .select, options: [.init(name: "Shortlist"), .init(name: "Wait")])
        let price = DatabaseField(name: "Asking", kind: .number)
        let fields = [price, status, details]
        let parent = Item(type: .note, title: "Private project", listId: list.id)
        var match = Item(type: .note, title: "Blue | Green", body: "Private notes", listId: list.id, parentId: parent.id)
        var first = Item(type: .note, title: "Small 🚙", listId: list.id)
        let other = Item(type: .task, title: "Outside", listId: "elsewhere")
        #expect(DatabaseSchema.set("Private details", field: details, in: &match))
        #expect(DatabaseSchema.set("13000", field: price, in: &match))
        #expect(DatabaseSchema.set("12000", field: price, in: &first))
        #expect(DatabaseSchema.set(status.options[0].id.uuidString, field: status, in: &match))
        #expect(DatabaseSchema.set(status.options[0].id.uuidString, field: status, in: &first))
        var view = DatabaseView()
        view.columns = [status.key, price.key, "future", price.key]
        view.filters = [.init(field: status.key, operation: "equals", value: "Shortlist")]
        view.sorts = [.init(field: "title", ascending: false)]
        let output = table([match, other, first, parent], view: view, fields: fields)
        #expect(output.columns.map(\.name) == ["Title", "Status", "Asking"])
        #expect(output.rows == [["Small 🚙", "Shortlist", "12000"], ["Blue | Green", "Shortlist", "13000"]])
        #expect(!String(decoding: output.csv().data, as: UTF8.self).contains("Private"))
        let markdown = output.markdown()
        #expect(!markdown.contains("Private"))
        #expect(markdown.contains(#"Blue \| Green"#))
        let parsed = try #require(MarkdownTableParser.tables(in: markdown).first)
        #expect(parsed.bodyRows.map { $0.cells.map(\.text) } == output.rows)
        #expect(parsed.alignments.last == .right)
    }

    @Test func groupOrderAndExpansionMatchTheDisplayedTable() {
        var pinned = Item(type: .task, title: "Z", listId: list.id)
        pinned.flagged = true
        let child = Item(type: .note, title: "B", listId: list.id, parentId: pinned.id)
        let other = Item(type: .task, title: "A", listId: list.id)
        var view = DatabaseView()
        view.columns = ["title"]
        view.groupBy = "flag"
        view.sorts = [.init(field: "title", ascending: true)]
        let all = [child, pinned, other]
        #expect(table(all, view: view).rows == [["Z"], ["B"], ["A"]])
        let folded = table(all, view: view, collapsed: [pinned.id])
        #expect(folded.rows == [["Z"], ["A"]])
        #expect(folded.markdown() == "| Title |\n| --- |\n| Z |\n| A |")
    }

    @Test func csvKeepsExactCellBoundariesAndWarnsBeforeProtectingFormulaText() {
        let text = DatabaseField(name: "@seller")
        let amount = DatabaseField(name: "Amount", kind: .number)
        var item = Item(type: .note, title: "  =code, \"quote\"", listId: list.id)
        #expect(DatabaseSchema.set("Line one\r\nSecond, \"end\"", field: text, in: &item))
        #expect(DatabaseSchema.set("-12.75", field: amount, in: &item))
        var view = DatabaseView()
        view.columns = [amount.key, text.key]
        let output = table([item], view: view, fields: [amount, text])
        let csv = output.csv()
        #expect(csv.protectedCells == 2)
        #expect(String(decoding: csv.data, as: UTF8.self) ==
            "\"Title\",\"Amount\",\"'@seller\"\r\n\"'  =code, \"\"quote\"\"\",\"-12.75\",\"Line one\r\nSecond, \"\"end\"\"\"\r\n")
        #expect(output.markdown().contains("Line one<br>Second"))
        #expect(!output.markdown().contains("'@seller"))
        for input in ["+10", "-link", "=2", "@name", "  =2", "＝2", "＋2", "\tA", "\n=2", "\u{FEFF}A"] {
            var test = Item(type: .note, title: input, listId: list.id)
            test.body = "Excluded"
            #expect(table([test], view: DatabaseView()).csv().protectedCells == 1)
        }
    }

    @Test func datesStayUnambiguousAndCompletionOnlyAppliesToCompletableRows() throws {
        let day = try #require(ISO8601.date(from: "2027-01-02"))
        let next = day.addingTimeInterval(36000)
        let dateField = DatabaseField(name: "Review", kind: .date)
        var note = Item(type: .note, title: "First", listId: list.id, due: day, dueAllDay: true)
        #expect(DatabaseSchema.set(ISO8601.string(from: next), field: dateField, in: &note))
        let task = Item(type: .task, title: "Second", listId: list.id, due: next)
        var view = DatabaseView()
        view.columns = ["date", "done", dateField.key]
        view.sorts = [.init(field: "title", ascending: true)]
        let output = table([task, note], view: view, fields: [dateField])
        #expect(output.rows == [["First", "2027-01-02", "", "2027-01-02"],
                               ["Second", ISO8601.string(from: next), "No", ""]])
        #expect(output.csv().protectedCells == 0)
    }
}
