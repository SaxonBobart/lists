import Foundation
import Testing
@testable import Lists

struct DatabaseTableInputTests {
    typealias Input = DatabaseTableInput

    @Test func csvAndTSVHandleQuotesUnicodeLineBreaksAndEmptyValues() throws {
        let csv = try Input(source: "\u{feff}Make,Price,Description,Link\r\n\"Mazda, 3\",01230,\"New \"\"tyres\"\"\r\nReady\",\r\n")
        #expect(csv.format == .csv)
        #expect(csv.headings == ["Make", "Price", "Description", "Link"])
        #expect(csv.rows == [["Mazda, 3", "01230", "New \"tyres\"\nReady", ""]])
        let tsv = try Input(source: "\"Model, year\"\tNotes\tWidth\r2017 🛻\t\"Line one\rLine two\"\t16\"\r")
        #expect(tsv.format == .tsv)
        #expect(tsv.rows == [["2017 🛻", "Line one\nLine two", "16\""]])
        let accents = try Input(source: "A,B\n🚲,\u{301}test\n")
        #expect(accents.rows == [["🚲", "\u{301}test"]])
    }

    @Test func markdownAcceptsOptionalOuterPipesWithoutDroppingEdgeValues() throws {
        let input = try Input(source: "\nModel | Description | Year\n:--- | --- | ---:\nSwift | A\\|B<br>Checked | 2016\n")
        #expect(input.format == .markdown)
        #expect(input.headings == ["Model", "Description", "Year"])
        #expect(input.rows == [["Swift", "A|B\nChecked", "2016"]])
        let narrow = try Input(source: "| Title |\n| --- |\n| Walk |\n| Run |")
        #expect(narrow.headings == ["Title"] && narrow.rows == [["Walk"], ["Run"]])
        let edges = try Input(source: "| Title | Subject |\n| --- | --- |\n| Rain | Final \\|")
        #expect(edges.rows == [["Rain", "Final |"]])
        let csv = try Input(source: "\"Title\"\r\n\"Row 1\"\r\n")
        #expect(csv.rows == [["Row 1"]])
    }

    @Test func refusesMalformedOrOversizeTablesWithoutDroppingRows() {
        for source in [
            "", "A,B", "A,B\n1", "A,B\n1,2,3", "A,B\n1,\"unclosed", "A,B\n1,\"bad\"quote",
            "A,B\nun\"quoted,x", "A,b\none,two\n\nthree,four", "A, \n1,2", "Place,plácé\n1,2",
            "A,B\n1,\0", "A,B\n1," + String(repeating: "a", count: 32_769),
            "A,B\n" + String(repeating: "1,2\n", count: 1_001),
            String(repeating: "A,", count: 40) + "B\n1,2",
            String(repeating: "a", count: Input.maxBytes + 1)
        ] {
            #expect(throws: Input.Failure.self) { try Input(source: source) }
        }
        let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        for source in [table + "\nAfter", "Intro\n" + table, "~~~\n" + table + "\n~~~",
                       table + "\n" + table, table + "\n| 3 |", "A | B\n--- | ---\n1 | 2 | 3"] {
            #expect(throws: Input.Failure.self) { try Input(source: source, format: .markdown) }
        }
    }

    @Test func definitionsAreExplicitAndReexportAsLabels() async throws {
        let input = try Input(source: """
        Key,Title,Odometer,Status,Checked,Inspection,Link,Internal
        00001,Swift,28000,Seen,YES,2028-02-29,https://example.org/1,omit
        00002,Yaris,-150.00,New,0,2027-01-02,,omit
        00003,Focus,,Seen,,,,
        """)
        var selection = input.selection(named: " Cars ")
        #expect(selection.title == 1)
        #expect(selection.columns.allSatisfy { $0 == .text })
        selection.columns = [.text, .text, .number, .select, .checkbox, .date, .url, nil]
        let batch = try await input.prepare(selection, position: 4)
        let list = batch.list
        #expect(list.name == "Cars" && list.position == 4)
        let fields = list.databaseFields
        #expect(fields.map(\.name) == ["Key", "Odometer", "Status", "Checked", "Inspection", "Link"])
        #expect(fields[2].options.map(\.name) == ["Seen", "New"])
        let view = try #require(list.databaseViews.first)
        #expect(view.newItemType == "note" && view.columns == ["title"] + fields.map(\.key))
        #expect(batch.items.allSatisfy { $0.type == .note && $0.due == nil && $0.reminder == nil && $0.body.isEmpty })
        #expect(batch.items.map(\.title) == ["Swift", "Yaris", "Focus"])
        #expect(batch.items.map(\.sortIndex) == [0, 1, 2])
        #expect(DatabaseSchema.property(fields[2], in: batch.items[2])?.value == fields[2].options[0].id.uuidString)
        let rows = DatabaseQuery.rows(items: batch.items.reversed(), view: view, list: list, fields: fields)
        let groups = DatabaseQuery.groups(rows: rows, view: view, list: list, fields: fields)
        let output = DatabaseTableOutput(groups: groups, list: list, view: view, fields: fields)
        #expect(output.rows[0] == ["Swift", "00001", "28000", "Seen", "Yes", "2028-02-29", "https://example.org/1"])
        #expect(output.rows[1] == ["Yaris", "00002", "-150", "New", "No", "2027-01-02", ""])
        #expect(output.rows[2] == ["Focus", "00003", "", "Seen", "", "", ""])
        let imported = try Input(source: String(decoding: output.csv().data, as: UTF8.self))
        #expect(imported.rows == output.rows)
        #expect(try Input(source: output.markdown()).rows == output.rows)
    }

    @Test func invalidValuesCannotBecomeSomethingElseSilently() async throws {
        let pairs: [(DatabaseField.Kind, String)] = [
            (.number, "123456789012345678901234567890123456789"), (.number, "10 km"), (.number, "1e300"),
            (.date, "2027-02-29"), (.date, "26/01/2027"), (.checkbox, "probably"),
            (.url, "file:///example.md"), (.url, "https://not a link"), (.multiSelect, "A")
        ]
        for (type, value) in pairs {
            let input = try Input(source: "Title,Detail\nA,\(value)")
            var selected = input.selection(named: "Test")
            selected.columns[1] = type
            await #expect(throws: Input.Failure.self) { try await input.prepare(selected, position: 2) }
            let fallback = try await input.prepare(input.selection(named: "Test"), position: 2)
            #expect(fallback.items[0].customProperties[0].value == value)
        }
        let choices = try Input(source: "Title,Detail\nA,Blue\nB,BLUE")
        var options = choices.selection(named: "Test")
        options.columns[1] = .select
        await #expect(throws: Input.Failure.self) { try await choices.prepare(options, position: 2) }
        options.title = 3
        await #expect(throws: Input.Failure.self) { try await choices.prepare(options, position: 2) }
        let input = try Input(source: "A,B\nFirst,x\n,y")
        await #expect(throws: Input.Failure.self) { try await input.prepare(input.selection(named: "Test"), position: 1) }
        var selection = input.selection(named: "Test")
        selection.title = 1
        let batch = try await input.prepare(selection, position: 1)
        #expect(batch.items.map(\.title) == ["x", "y"])
    }

    @MainActor @Test func installedRowsAreOrdinaryFilesAndExistingFoldersAreUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Table-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        let store = ItemStore(store: files)
        try await store.bootstrap()
        let existing = Item(type: .note, title: "Private", body: "Keep me", listId: ItemList.inboxId)
        try await store.add(existing)
        let original = root.appendingPathComponent("Inbox/Private.md")
        let before = try Data(contentsOf: original)
        let input = try Input(source: """
        Title,Status,Body,Due,Private
        Compare,Open,00123,2027-01-02,Do not import
        Compare,Closed,"No",null,Do not import
        Compare (2),Open,"---
        title: Test
        ---",=1+1,Do not import
        ../Private,Open,"A: B","true",Do not import
        """)
        var selection = input.selection(named: "Inbox")
        selection.columns[1] = .select
        selection.columns[4] = nil
        let list = try await store.addTable(input, selection: selection)
        let added = store.items.filter { $0.listId == list.id }
        #expect(added.count == 4 && Set(added.map(\.id)).count == 4)
        #expect(list.id != ItemList.inboxId)
        #expect(added.map(\.title) == input.rows.map { $0[0] })
        let names = added.compactMap { store.documentFileNamesById[$0.id] }
        #expect(Array(names.prefix(3)) == ["Compare.md", "Compare (2).md", "Compare (2) (2).md"])
        #expect(Set(names).count == 4 && names.allSatisfy { !$0.contains("/") && !$0.hasPrefix(".") })
        let disk = try await FileStore(root: root).loadAll()
        #expect(disk.quarantined.isEmpty)
        let loaded = try #require(disk.lists.first { $0.list.id == list.id })
        #expect(loaded.directory.lastPathComponent == "Inbox (2)")
        #expect(loaded.list == list)
        #expect(loaded.items.sorted { $0.sortIndex < $1.sortIndex } == added)
        for name in names {
            let text = try String(contentsOf: loaded.directory.appendingPathComponent(name), encoding: .utf8)
            #expect(!text.contains("Do not import"))
        }
        var first = added[0]
        first.title = "Revised"
        try await store.update(first)
        #expect(store.documentFileNamesById[first.id] == "Revised.md")
        #expect(try Data(contentsOf: original) == before)
        #expect(store.pendingSaveFailureCount == 0)
    }

    @MainActor @Test func invalidReviewPublishesNothingAndIDsCannotBeReplayed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("TableFail-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root)
        let store = ItemStore(store: files)
        try await store.bootstrap()
        let input = try Input(source: "Title,Cost\nOne,10\nTwo,unfinished")
        var selection = input.selection(named: "Quotes")
        selection.columns[1] = .number
        await #expect(throws: Input.Failure.self) { try await store.addTable(input, selection: selection) }
        #expect(store.lists.map(\.id) == ["inbox"])
        #expect(store.items.isEmpty && store.pendingSaveFailureCount == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Inbox"])
        selection.columns[1] = .text
        let prepared = try await input.prepare(selection, position: 1)
        let names = try await files.installTable(prepared)
        #expect(names.count == 2)
        await #expect(throws: Input.Failure.self) { try await files.installTable(prepared) }
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: root.path)) == ["Inbox", "Quotes"])
    }

    @Test func switchingTitleColumnsKeepsHeadersDistinctAndFilesCanHaveOneColumn() async throws {
        let single = try Input(source: "Title\nCall\nBook", format: .csv)
        #expect(single.rows == [["Call"], ["Book"]])
        let table = try Input(source: "Title,Title (2),Car\nBig,Red,Focus")
        var selection = table.selection(named: "Cars")
        selection.title = 2
        let batch = try await table.prepare(selection, position: 1)
        #expect(batch.items[0].title == "Focus")
        #expect(batch.list.databaseFields.map(\.name) == ["Title (3)", "Title (2)"])
        #expect(batch.items[0].customProperties.map(\.value) == ["Big", "Red"])
    }

    @Test func filePickerHonorsFileTypeAndRefusesAliasesAndBinaryData() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TableSource-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("Table.csv")
        let bytes = Data("Title,Price\r\nCar,100\r\n".utf8)
        try bytes.write(to: file)
        let input = try await Input.readFile(at: file)
        #expect(input.rows == [["Car", "100"]])
        #expect(try Data(contentsOf: file) == bytes)
        let other = root.appendingPathComponent("Different.md")
        try bytes.write(to: other)
        await #expect(throws: Input.Failure.self) { try await Input.readFile(at: other) }
        let alias = root.appendingPathComponent("Link.csv")
        try fm.createSymbolicLink(at: alias, withDestinationURL: file)
        await #expect(throws: Input.Failure.self) { try await Input.readFile(at: alias) }
        await #expect(throws: Input.Failure.self) { try await Input.readFile(at: root) }
        try Data([0xff, 0, 1, 2]).write(to: file)
        await #expect(throws: Input.invalidFile) { try await Input.readFile(at: file) }
        try Data(repeating: 1, count: Input.maxBytes + 1).write(to: file)
        await #expect(throws: Input.tooLarge) { try await Input.readFile(at: file) }
    }
}
