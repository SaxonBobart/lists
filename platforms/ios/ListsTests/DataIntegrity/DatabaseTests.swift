import Foundation
import Testing
import Yams
@testable import Lists

struct DatabaseTests {
    @Test func optionColorsRoundTripWithoutChangingValues() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let id = UUID()
        let legacy = Data(#"{"id":"\#(id.uuidString)","name":"Booked"}"#.utf8)
        var option = try decoder.decode(DatabaseOption.self, from: legacy)
        #expect(option.color == nil)
        option.color = "green"
        let field = DatabaseField(name: "Status", kind: .select, options: [option])
        let copy = try decoder.decode(DatabaseField.self, from: encoder.encode(field))
        #expect(copy.options.first?.color == "green")
        #expect(DatabaseSchema.display(id.uuidString, field: copy) == "Booked")
        option.color = "future-color"
        let tags = DatabaseField(name: "Tags", kind: .multiSelect, options: [option])
        let saved = try decoder.decode(DatabaseField.self, from: encoder.encode(tags))
        #expect(saved.options.first?.color == "future-color")
        let raw = String(decoding: try encoder.encode([id]), as: UTF8.self)
        #expect(DatabaseSchema.decode(raw, field: saved) == .multiSelect([id]))
    }

    @Test func editorAcceptsOptionNamesAndIDsWithoutSilentlyChangingTheFile() {
        let option = DatabaseOption(name: "Shortlist")
        let status = DatabaseField(name: "Status", kind: .select, options: [option])
        let fields = [status]
        let first = DatabaseFilter.starting(field: status.key, fields: fields, sections: [])
        #expect(first.operation == "equals" && first.value == option.id.uuidString)
        for input in ["Shortlist", "shortlist", option.id.uuidString, option.id.uuidString.lowercased()] {
            let rule = DatabaseFilter(field: status.key, operation: "equals", value: input)
            #expect(rule.selection(fields: fields) == option.id.uuidString)
            #expect(rule.summary(fields: fields) == "Status is Shortlist")
            #expect(rule.value == input)
        }
        let number = DatabaseField(name: "Odometer", kind: .number)
        var rule = DatabaseFilter.starting(field: number.key, fields: [number], sections: [])
        #expect(rule.invalidNumber(fields: [number]))
        #expect(rule.condition("greater", fields: [number]) == "is greater than")
        rule.value = "54000"
        #expect(!rule.invalidNumber(fields: [number]))
        rule.value = "a lot"
        rule.operation = "empty"
        #expect(!rule.invalidNumber(fields: [number]) && rule.summary(fields: [number]) == "Odometer is empty")
        #expect(DatabaseFilter(field: "date").condition("greater", fields: []) == "is after")
    }

    @Test func reorderingKeepsTheTitleFirstAndUnrecognisedColumnsIntact() {
        let field = DatabaseField(name: "Status", kind: .select)
        var view = DatabaseView()
        view.columns = ["type", field.key, "title", "date", "future", field.key, "title"]
        #expect(view.visibleColumns(fields: [field]) == ["title", "type", field.key, "date"])
        view.setVisibleColumns([field.key, "title", "type", "type"], fields: [field])
        #expect(view.columns == ["title", field.key, "type", "future"])
        view.setVisibleColumns([], fields: [field])
        #expect(view.columns == ["title", "future"])
        var other = DatabaseView()
        other.name = "TABLE"
        var second = DatabaseView()
        second.name = "Table 2"
        #expect(view.suggestedName(layoutName: "Table", existing: [other, second]) == "Table 3")
        #expect(view.suggestedName(layoutName: "Calendar", existing: [other]) == "Calendar")
        view.name = "Shortlist"
        view.filters = [.init(field: "flag", operation: "equals", value: "true")]
        let copy = view.duplicate(in: [view])
        #expect(copy.id != view.id && copy.name == "Shortlist Copy")
        #expect(copy.filters == view.filters && copy.columns == view.columns)
        #expect(view.duplicate(in: [view, copy]).name == "Shortlist Copy 2")
    }

    @Test func editorMatchCountExcludesParentContextAndDeletedItems() {
        let list = ItemList.makeInbox()
        var view = DatabaseView()
        view.filters = [.init(field: "type", operation: "equals", value: "task")]
        let note = Item(type: .note, title: "Project", listId: list.id)
        let child = Item(type: .task, title: "Buy", listId: list.id, parentId: note.id)
        var deleted = child
        deleted.id = UUID()
        deleted.deletedAt = .now
        let other = Item(type: .task, title: "Another list", listId: "other")
        let count = view.matchCount(items: [note, child, deleted, other], list: list, fields: [])
        #expect(count.matching == 1 && count.total == 2)
    }

    @Test func filteredEntryUsesUnequivocalCategoriesInEitherPortableForm() throws {
        let list = ItemList.makeInbox()
        let option = DatabaseOption(name: "Shortlist")
        let status = DatabaseField(name: "Status", kind: .select, options: [option, .init(name: "Passed")])
        let inspected = DatabaseField(name: "Inspected", kind: .checkbox)
        let fields = [status, inspected]
        let older = Item(type: .note, title: "One", listId: list.id)
        var view = DatabaseView()
        for label in ["Shortlist", option.id.uuidString, "shortlist"] {
            view.filters = [
                .init(field: status.key, operation: "equals", value: label),
                .init(field: inspected.key, operation: "equals", value: "false"),
                .init(field: "type", operation: "equals", value: "note")
            ]
            let car = DatabaseInlineEntry.makeItem(title: "Two", defaultType: .task, group: "",
                view: view, list: list, fields: fields, items: [older])
            #expect(car.type == .note && car.title == "Two")
            #expect(car.sortIndex == older.sortIndex + 1)
            #expect(DatabaseSchema.property(status, in: car)?.value == option.id.uuidString)
            #expect(DatabaseSchema.property(inspected, in: car)?.value == "false")
            #expect(DatabaseQuery.matches(car, view: view, list: list, fields: fields))
            #expect(car.due == nil && car.reminder == nil && !car.done)
        }
    }

    @Test func filteredEntryDoesNotInventDetailsOrOverrideTheChosenColumn() {
        var list = ItemList.makeInbox()
        list.sections = [ListSection(name: "North", position: 0), ListSection(name: "South", position: 1)]
        let a = DatabaseOption(name: "Shortlist")
        let b = DatabaseOption(name: "Passed")
        var status = DatabaseField(name: "Status", kind: .select, options: [a, b])
        let amount = DatabaseField(name: "Price", kind: .number)
        var view = DatabaseView()
        view.filters = [.init(field: status.key, operation: "equals", value: "Shortlist"),
                        .init(field: "section", operation: "equals", value: "South")]
        func create(_ group: String = "") -> Item {
            DatabaseInlineEntry.makeItem(title: "Entry", defaultType: .task, group: group,
                view: view, list: list, fields: [status, amount], items: [])
        }
        view.matchAny = true
        let undecided = create()
        #expect(undecided.section == nil && undecided.customProperties.isEmpty)
        view.matchAny = false
        status.options.append(.init(name: "SHORTLIST"))
        #expect(create().customProperties.isEmpty)
        status.options.removeLast()
        view.groupBy = status.key
        let passed = create(b.id.uuidString)
        #expect(DatabaseSchema.property(status, in: passed)?.value == b.id.uuidString)
        #expect(passed.section == list.sections[1].id.uuidString)
        #expect(create().customProperties.isEmpty)
        view.groupBy = nil
        view.filters = [
            .init(field: "date", operation: "equals", value: ISO8601.string(from: .now)),
            .init(field: "type", operation: "equals", value: "event"),
            .init(field: "done", operation: "equals", value: "true"),
            .init(field: amount.key, operation: "equals", value: "14999"),
            .init(field: status.key, operation: "equals", value: a.id.uuidString),
            .init(field: status.key, operation: "equals", value: b.id.uuidString)
        ]
        let plain = create()
        #expect(plain.customProperties.isEmpty && plain.type == .task)
        #expect(plain.due == nil && plain.end == nil && plain.reminder == nil && !plain.done)
        #expect(!DatabaseQuery.matches(plain, view: view, list: list, fields: [status, amount]))
    }

    @Test func textBoardGroupsNewCardsByValueAndKeepsUnsetCardsSeparate() {
        let list = ItemList.makeInbox()
        let field = DatabaseField(name: "Location", kind: .text)
        var view = DatabaseView()
        #expect(!field.supportsGrouping(in: view))
        view.layout = "columns"
        view.groupBy = field.key
        let items = ["Brisbane", "", "Brisbane"].map { value in
            DatabaseInlineEntry.makeItem(title: "Card", defaultType: .task, group: value,
                view: view, list: list, fields: [field], items: [])
        }
        let rows = DatabaseQuery.rows(items: items, view: view, list: list, fields: [field])
        let groups = DatabaseQuery.groups(rows: rows, view: view, list: list, fields: [field])
        #expect(groups.map(\.title) == ["No Location", "Brisbane"])
        #expect(groups.map { $0.rows.count } == [1, 2])
    }

    @Test func groupingKeepsEmptyTargetsHierarchyAndRealValues() {
        var list = ItemList.makeInbox()
        list.sections = [ListSection(name: "One", position: 1), ListSection(name: "Two", position: 0)]
        let check = DatabaseField(name: "Inspected", kind: .checkbox)
        var view = DatabaseView()
        view.layout = "columns"
        func groups(_ key: String, _ items: [Item] = []) -> [DatabaseQuery.Group] {
            view.groupBy = key
            let rows = DatabaseQuery.rows(items: items, view: view, list: list, fields: [check])
            return DatabaseQuery.groups(rows: rows, view: view, list: list, fields: [check])
        }
        #expect(groups("section").map(\.title) == ["Two", "One"])
        #expect(groups("type").map(\.id).allSatisfy { Item.ItemType(rawValue: $0) != nil })
        #expect(groups("priority").map(\.id) == ["high", "medium", "low", "none"])
        #expect(groups("done").map(\.title) == ["Incomplete", "Completed"])
        #expect(groups(check.key).map(\.id) == ["true", "false", ""])
        var parent = Item(type: .note, title: "Project", listId: list.id)
        parent.flagged = true
        let child = Item(type: .task, title: "Child", listId: list.id, parentId: parent.id)
        let split = groups("flag", [child, parent])
        #expect(split.map(\.title) == ["Flagged", "Unflagged"])
        #expect(split.first?.rows.map(\.id) == [parent.id, child.id])
        #expect(split.last?.rows.isEmpty == true)
        list.sections = []
        #expect(groups("section").map(\.title) == ["No Section"])
        view.groupBy = "done"
        let now = Date(timeIntervalSince1970: 1700000000)
        let created = DatabaseInlineEntry.makeItem(title: "Done", defaultType: .note, group: "true",
            view: view, list: list, fields: [], items: [], now: now)
        #expect(created.isComplete && created.completedAt == now)
    }

    @Test func completionLingerRetainsHierarchyButNeverDeletedOrOtherListItems() {
        let list = ItemList.makeInbox()
        let parent = Item(type: .task, title: "Parent", listId: list.id)
        let child = Item(type: .task, title: "Completed child", listId: list.id, parentId: parent.id, done: true)
        let elsewhere = Item(type: .task, title: "Elsewhere", listId: "other", done: true)
        var deleted = child; deleted.id = UUID(); deleted.deletedAt = .now
        var view = DatabaseView(); view.filters = [.init(field: "done", operation: "equals", value: "false")]
        let rows = DatabaseQuery.rows(items: [parent, child, elsewhere, deleted], view: view, list: list, fields: [], retaining: [child.id, elsewhere.id, deleted.id])
        #expect(rows.map(\.id) == [parent.id, child.id])
        #expect(rows[1].depth == 1)
        let settled = DatabaseQuery.rows(items: [parent, child], view: view, list: list, fields: [])
        #expect(settled.map(\.id) == [parent.id])
    }

    @Test func typedValuesValidateWithoutCoercingLegacyText() throws {
        let number = DatabaseField(name: "Estimate", kind: .number)
        #expect(DatabaseSchema.decode("12.5", field: number) == .number(Decimal(string: "12.5")!))
        #expect(DatabaseSchema.decode("12oops", field: number) == nil)
        #expect(DatabaseSchema.decode("NaN", field: number) == nil)
        #expect(DatabaseSchema.decode("true", field: .init(name: "Approved", kind: .checkbox)) == .checkbox(true))
        #expect(DatabaseSchema.decode("yes", field: .init(name: "Approved", kind: .checkbox)) == nil)
        let option = DatabaseOption(name: "In Progress")
        let select = DatabaseField(name: "Status", kind: .select, options: [option])
        #expect(DatabaseSchema.decode(option.id.uuidString, field: select) == .select(option.id))
        #expect(DatabaseSchema.decode("In Progress", field: select) == nil)
        #expect(DatabaseSchema.display(option.id.uuidString, field: select) == "In Progress")
        let multi = DatabaseField(name: "Topics", kind: .multiSelect, options: [option])
        let encoded = String(data: try JSONEncoder().encode([option.id]), encoding: .utf8)!
        #expect(DatabaseSchema.decode(encoded, field: multi) == .multiSelect([option.id]))
        #expect(DatabaseSchema.decode("https://example.com/page", field: .init(name: "Source", kind: .url)) != nil)
        #expect(DatabaseSchema.decode("javascript:bad", field: .init(name: "Source", kind: .url)) == nil)
    }
    @Test func legacyNamesShareTextFieldsWithoutMergingDistinctAccentedNames() {
        let list = ItemList.makeInbox()
        var a = Item(type: .note, title: "A", listId: list.id)
        var b = Item(type: .note, title: "B", listId: list.id)
        a.customProperties = [.init(name: "Owner", value: "Alex"), .init(name: "Résumé", value: "One")]
        b.customProperties = [.init(name: "owner", value: "Sam"), .init(name: "Resume", value: "Two")]
        let fields = DatabaseSchema.fields(for: list, items: [a, b])
        #expect(fields.count == 3)
        let owner = fields.first { $0.name.lowercased() == "owner" }!
        #expect(DatabaseSchema.property(owner, in: a)?.value == "Alex")
        #expect(DatabaseSchema.property(owner, in: b)?.value == "Sam")
        #expect(fields.filter { DatabaseSchema.property($0, in: a)?.value == "One" }.count == 1)
        #expect(fields.filter { DatabaseSchema.property($0, in: b)?.value == "Two" }.count == 1)
    }
    @Test func propertyEditsKeepOriginalIdentityAndUnknownYAML() throws {
        var item = Item(type: .note, title: "Metadata", listId: ItemList.inboxId)
        let property = ItemCustomProperty(name: "Owner", value: "Original")
        item.customProperties = [property]
        item.frontmatterExtensions["custom_properties"] = """
        - id: \(property.id.uuidString)
          name: Owner
          value: Original
          vendor_key:
            nested: keep
        """
        item = try FrontmatterCodec.decode(FrontmatterCodec.encode(item))
        let field = DatabaseField(id: property.id, name: "Owner")
        #expect(DatabaseSchema.set("Updated", field: field, in: &item))
        let source = try FrontmatterCodec.encode(item)
        let decoded = try FrontmatterCodec.decode(source)
        #expect(decoded.customProperties.first?.id == property.id)
        #expect(decoded.customProperties.first?.fieldID == field.id)
        #expect(decoded.customProperties.first?.value == "Updated")
        #expect(source.contains("nested: keep"))
        var future = field; future.type = "future-relation"
        let before = item
        #expect(!DatabaseSchema.set("something", field: future, in: &item))
        #expect(item == before)
        #expect(try YAMLDecoder().decode(DatabaseField.self, from: YAMLEncoder().encode(future)).type == "future-relation")
    }
    /// Table date cells read like Reminders: relative words near today,
    /// weekdays within a week, short dates beyond, start time when timed.
    @Test func tableDatesUseFriendlyRelativeWording() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9)))
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }
        #expect(DatabaseDateText.dayText(day(0), now: now, calendar: calendar) == "Today")
        #expect(DatabaseDateText.dayText(day(1), now: now, calendar: calendar) == "Tomorrow")
        #expect(DatabaseDateText.dayText(day(-1), now: now, calendar: calendar) == "Yesterday")
        #expect(DatabaseDateText.dayText(day(3), now: now, calendar: calendar)
            == day(3).formatted(.dateTime.weekday(.abbreviated)))
        #expect(DatabaseDateText.dayText(day(30), now: now, calendar: calendar)
            == day(30).formatted(.dateTime.day().month(.abbreviated).year()))

        var allDay = Item(type: .task, title: "All day", listId: "l")
        allDay.due = day(1); allDay.dueAllDay = true
        #expect(DatabaseDateText.friendly(item: allDay, due: day(1), now: now, calendar: calendar) == "Tomorrow")
        var timed = allDay; timed.dueAllDay = false
        #expect(DatabaseDateText.friendly(item: timed, due: day(1), now: now, calendar: calendar)
            .hasPrefix("Tomorrow, "))
    }

    /// The plain Table view follows the List view's sort; its own sort rules still win.
    /// A calendar view placed by a date property shows each item on the day
    /// that property holds, skips items without one, and never touches the
    /// item's own date or repeat.
    @Test func calendarViewPlacesItemsByTheChosenDateProperty() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let shoot = DatabaseField(name: "Shoot day", kind: .date)
        let shootDay = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 15)))
        let due = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 14)))
        var placed = Item(type: .event, title: "Placed", listId: "l")
        placed.due = due; placed.dueAllDay = false; placed.end = due.addingTimeInterval(3600)
        placed.reminder = Reminder(enabled: true)
        placed.triggers = Triggers(alarm: TriggerToggle(enabled: true))
        #expect(DatabaseSchema.set(ISO8601.string(from: shootDay), field: shoot, in: &placed))
        let unplaced = Item(type: .task, title: "No shoot", listId: "l")

        let projected = DatabaseQuery.calendarProjection([placed, unplaced], dateField: shoot, calendar: calendar)
        #expect(projected.map(\.title) == ["Placed"])
        let copy = try #require(projected.first)
        #expect(copy.id == placed.id)
        #expect(copy.due == calendar.startOfDay(for: shootDay))
        #expect(copy.dueAllDay == true && copy.end == nil && copy.recurrence == nil)
        #expect(placed.due == due && placed.end != nil)
        #expect(copy.reminder == nil && copy.triggers == nil && copy.recurrenceOccurrences.isEmpty)
        let entry = try #require(CalendarProjection.currentEntry(for: copy, calendar: calendar))
        #expect(!entry.alarmEnabled && !entry.reminderEnabled)
        #expect(entry.clipboardItem(from: placed, dateProperty: shoot) == placed)
        #expect(entry.clipboardItem(from: placed, dateProperty: nil).due == copy.due)
        #expect(DatabaseQuery.calendarProjection([placed], dateField: DatabaseField(name: "Notes"), calendar: calendar).isEmpty)

        var view = DatabaseView(); view.layout = "calendar"; view.calendarDate = shoot.key
        view.newItemType = "note"
        let decoded = try YAMLDecoder().decode(DatabaseView.self, from: YAMLEncoder().encode(view))
        #expect(decoded.calendarDate == shoot.key && decoded.newItemType == "note")
        // Views saved before this setting existed still load.
        var legacy = try YAMLEncoder().encode(DatabaseView())
        legacy = legacy.split(separator: "\n").filter { !$0.hasPrefix("calendarDate") }.joined(separator: "\n")
        let old = try YAMLDecoder().decode(DatabaseView.self, from: legacy)
        #expect(old.calendarDate == nil && old.newItemType == nil)
    }
    @Test func tableFollowsListOrderUnlessTheViewSorts() {
        let list = ItemList.makeInbox()
        var a = Item(type: .task, title: "B", listId: list.id); a.sortIndex = 0
        var b = Item(type: .task, title: "A", listId: list.id); b.sortIndex = 1
        var view = DatabaseView()
        let listOrder = [b.id: 0, a.id: 1]
        #expect(DatabaseQuery.rows(items: [a, b], view: view, list: list, fields: []).map(\.id) == [a.id, b.id])
        #expect(DatabaseQuery.rows(items: [a, b], view: view, list: list, fields: [], fallbackOrder: listOrder).map(\.id) == [b.id, a.id])
        view.sorts = [.init(field: "title", ascending: false)]
        #expect(DatabaseQuery.rows(items: [a, b], view: view, list: list, fields: [], fallbackOrder: listOrder).map(\.id) == [a.id, b.id])
    }
    @Test func filtersRetainAncestorContextAndNumericSortUsesDeclaredTypes() {
        let list = ItemList.makeInbox()
        let field = DatabaseField(name: "Estimate", kind: .number)
        var parent = Item(type: .task, title: "Project", listId: list.id)
        var child = Item(type: .task, title: "Matching", listId: list.id, parentId: parent.id)
        var other = Item(type: .task, title: "Other", listId: list.id)
        #expect(DatabaseSchema.set("100", field: field, in: &parent))
        #expect(DatabaseSchema.set("2", field: field, in: &child))
        #expect(DatabaseSchema.set("10", field: field, in: &other))
        var view = DatabaseView()
        view.filters = [.init(field: "title", operation: "contains", value: "Matching")]
        let rows = DatabaseQuery.rows(items: [other, child, parent], view: view, list: list, fields: [field], collapsed: [parent.id])
        #expect(rows.map(\.id) == [parent.id, child.id])
        #expect(rows.map(\.depth) == [0, 1])
        #expect(rows.map(\.isContext) == [true, false])
        view.filters = []; view.sorts = [.init(field: field.key, ascending: true)]
        #expect(DatabaseQuery.sorted([parent, other, child], view: view, list: list, fields: [field]).map(\.id) == [child.id, other.id, parent.id])
        view.filters = [.init(field: field.key, operation: "greater", value: "9")]
        #expect(DatabaseQuery.matches(other, view: view, list: list, fields: [field]))
        #expect(!DatabaseQuery.matches(child, view: view, list: list, fields: [field]))
        view.filters = [.init(field: field.key, operation: "equals", value: "2.0")]
        #expect(DatabaseQuery.matches(child, view: view, list: list, fields: [field]))
        var removed = parent; removed.deletedAt = .now
        #expect(!DatabaseQuery.rows(items: [removed], view: view, list: list, fields: [field]).contains { $0.id == removed.id })
    }
}

@MainActor struct DatabasePersistenceTests {
    @Test func schemaViewsLegacyRenameMoveAndColdReloadPreserveValues() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Database-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileStore(root: root); try await files.ensureRoot(); try await files.writeList(.makeInbox())
        let destination = ItemList(id: "other", name: "Other", icon: "folder", color: .blue, createdAt: .now, modifiedAt: .now, position: 1)
        try await files.writeList(destination)
        let store = ItemStore(store: files); try await store.bootstrap()
        var item = Item(type: .note, title: "Legacy", listId: ItemList.inboxId)
        item.customProperties = [.init(name: "Owner", value: "Alex")]
        let bytes = Data("original,file,bytes\n1,2,3\n".utf8)
        let attachment = try await store.importAttachment(data: bytes, originalFileName: "original.csv")
        item.body = "[Plan](../\(attachment.relativePath))"
        try await store.add(item)
        var fields = store.databaseFields(in: .makeInbox())
        let oldPropertyID = item.customProperties[0].id
        fields[0].name = "Assignee"
        let option = DatabaseOption(name: "Doing")
        let status = DatabaseField(name: "Status", kind: .select, options: [option])
        fields.append(status)
        try await store.saveDatabaseFields(fields, in: ItemList.inboxId)
        var updated = try #require(store.item(item.id))
        #expect(DatabaseSchema.property(fields[0], in: updated)?.value == "Alex")
        #expect(updated.customProperties[0].id == oldPropertyID)
        #expect(DatabaseSchema.set(option.id.uuidString, field: status, in: &updated))
        try await store.update(updated)
        var list = try #require(store.lists.first { $0.id == ItemList.inboxId })
        var view = DatabaseView(); view.name = "Doing"; view.groupBy = status.key
        view.columns += [fields[0].key, status.key]
        view.filters = [.init(field: status.key, operation: "equals", value: option.id.uuidString)]
        list.databaseViews = [view]; try await store.updateList(list)
        #expect(store.applyMoveSync(itemId: item.id, toListId: destination.id, parentId: nil))
        try await store.flushPendingWrites()
        let reload = ItemStore(store: FileStore(root: root)); try await reload.bootstrap()
        let moved = try #require(reload.item(item.id))
        #expect(moved.listId == destination.id)
        let movedFields = reload.databaseFields(in: destination)
        #expect(movedFields.contains { $0.id == status.id && $0.kind == .select && $0.options == [option] })
        #expect(DatabaseSchema.property(status, in: moved)?.value == option.id.uuidString)
        #expect(try Data(contentsOf: await reload.attachmentURL(for: attachment.relativePath)) == bytes)
        #expect(LibrarySearch.results(query: "Doing", items: reload.items, lists: reload.lists, files: []).contains { $0.id == "item." + item.id.uuidString })
        let archive = try await reload.exportLibrary()
        defer { try? FileManager.default.removeItem(at: archive) }
        let exported = String(decoding: try Data(contentsOf: archive), as: UTF8.self)
        #expect(exported.contains("database_fields"))
        #expect(exported.contains("original,file,bytes"))
        let loadedList = try #require(reload.lists.first { $0.id == ItemList.inboxId })
        #expect(loadedList.databaseViews == [view])
        #expect(loadedList.databaseFields == fields)
    }
    @Test func savedViewSelectionIsLocalAndDoesNotChangeOtherLists() {
        let name = "DatabaseSelection-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = ListViewPreferences(defaults: defaults), id = UUID()
        prefs.selectSavedView(id, for: "work")
        #expect(ListViewPreferences(defaults: defaults).savedViewID(for: "work") == id)
        #expect(prefs.savedViewID(for: "other") == nil)
        prefs.selectSavedView(nil, for: "work")
        #expect(prefs.savedViewID(for: "work") == nil)
    }
}
