import SwiftUI
import Testing
@testable import Lists

@MainActor @Suite(.serialized)
struct DatabaseRenderTests: HostedViewTests {
    private func fixture(hooks: ItemStore.MaintenanceTestHooks = .init()) async throws -> (ItemStore, ItemList, Item, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DatabaseRender-" + UUID().uuidString)
        let files = FileStore(root: root); try await files.ensureRoot()
        var list = ItemList.makeInbox(); list.name = "Project"
        let status = DatabaseField(name: "Status", kind: .select, options: [.init(name: "Planned"), .init(name: "Doing")])
        let estimate = DatabaseField(name: "Estimate", kind: .number)
        list.databaseFields = [status, estimate]; try await files.writeList(list)
        let store = ItemStore(store: files, maintenanceTestHooks: hooks); try await store.bootstrap()
        var parent = Item(type: .task, title: "Prepare the release", body: "Review the brief and collect feedback.", listId: list.id)
        #expect(DatabaseSchema.set(status.options[0].id.uuidString, field: status, in: &parent))
        #expect(DatabaseSchema.set("12", field: estimate, in: &parent))
        try await store.add(parent)
        var child = Item(type: .task, title: "Check the screenshots", listId: list.id, parentId: parent.id)
        #expect(DatabaseSchema.set("2", field: estimate, in: &child)); try await store.add(child)
        var note = Item(type: .note, title: "Design notes", body: "# A clear plan\n\nKeep the useful details together.", listId: list.id)
        #expect(DatabaseSchema.set(status.options[1].id.uuidString, field: status, in: &note)); try await store.add(note)
        return (store, list, note, root)
    }
    #if targetEnvironment(macCatalyst)
    @Test func desktopCalendarFitsNarrowAndWideColumns() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "CalendarColumns-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = CalendarPreferences(defaults: defaults)
        preferences.setOpeningView(.month, for: "sample")
        let tint = ListsTokens.smartColor(.scheduled)
        for width in [320, 486, 888] {
            let controls = CalendarBottomControls(viewKind: .constant(.month), yearLabel: "2027", tint: tint,
                overdueCount: 28, onToday: {}, onOverdue: {}, onAdd: {}, onStep: { _ in })
            let toolbar = UIHostingController(rootView: controls)
            let required = toolbar.sizeThatFits(in: CGSize(width: CGFloat(width), height: 180))
            #expect(required.width <= CGFloat(width))
            #expect(required.height <= (width == 320 ? 100 : 60))
            let view = CalendarPlannerView(store: store, items: store.items, preferences: preferences,
                                           surfaceKey: "sample", tint: tint, defaultListId: list.id,
                                           defaultSection: nil, defaultNewItemType: .task)
                .frame(width: CGFloat(width))
                .tint(tint)
            try await render(view, name: "mac-calendar-\(width)", width: CGFloat(width)) { host in
                host.view.layoutIfNeeded()
                #expect(host.view.bounds.width >= CGFloat(width))
                #expect(preferences.viewKind(for: "sample", default: .year) == .month)
            }
        }
    }
    #endif

    @Test func reviewExternalPropertyAndTextChangesBeforeWriting() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let live = try #require(store.item(note.id))
        let options = list.databaseFields[0].options
        let data = try PortableMarkdown.export(live, as: .document)
        let edited = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "Design notes", with: "Design decisions")
            .replacingOccurrences(of: "Keep the useful details together.", with: "- [x] Choose colours\n- [ ] Check text size")
            .replacingOccurrences(of: "value: " + options[1].id.uuidString, with: "value: " + options[0].id.uuidString)
        let file = try PortableMarkdown.read(Data(edited.utf8), named: "Design notes.md")
        let match = try await PortableMarkdown.compareInBackground(file, to: live, fields: list.databaseFields)
        let request = MarkdownImportReview.Request(file: file, match: match)
        #expect(request.update?.changes == ["Title", "Text", "Status"])
        let view = MarkdownImportReview(request: request, store: store) { _ in Issue.record("Review must not save automatically") }
        try await render(view, name: "markdown-review", scheme: .light)
        try await render(view, name: "markdown-review-accessible", width: 375, size: .accessibility1)
        var changed = live
        changed.body = "Edited elsewhere"
        let stale = try PortableMarkdown.compare(file, to: changed, fields: list.databaseFields)
        let copy = MarkdownImportReview.Request(file: file, match: stale)
        #expect(copy.update == nil)
        try await render(MarkdownImportReview(request: copy, store: store) { _ in }, name: "markdown-conflict")
        #expect(store.item(note.id) == live)
    }

    @Test func captureFromSavedViewsShowsOnlySuggestedValues() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let status = list.databaseFields[0]
        let date = DatabaseField(name: "Registration", kind: .date)
        var updated = list
        updated.databaseFields.append(date)
        try await store.updateList(updated)
        var view = DatabaseView()
        view.newItemType = "note"
        view.filters = [.init(field: status.key, operation: "equals", value: "Doing")]
        try await render(QuickCaptureSheet(store: store, defaultListId: list.id, initialView: view),
                         name: "capture-filtered", scheme: .light)
        view.layout = "calendar"
        view.calendarDate = date.key
        let day = try #require(ISO8601.date(from: "2026-04-16T10:00:00.000Z"))
        try await render(QuickCaptureSheet(store: store, defaultListId: list.id,
            initialSchedule: CalendarCaptureSchedule(start: day, isAllDay: false), initialView: view),
            name: "capture-property-day", scheme: .dark)
    }

    @Test func coloredPropertiesAcrossViews() async throws {
        let (store, original, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var status = original.databaseFields[0]
        status.options[0].color = "green"
        status.options[1].color = "orange"
        let tags = DatabaseField(name: "Teams", kind: .multiSelect, options: [
            .init(name: "Design", color: "purple"), .init(name: "Web", color: "teal")
        ])
        let approved = DatabaseField(name: "Approved", kind: .checkbox)
        try await store.saveDatabaseFields([status, tags, approved], in: original.id)
        let list = try #require(store.lists.first { $0.id == original.id })
        for var item in store.items where item.parentId == nil {
            let raw = String(decoding: try JSONEncoder().encode(tags.options.map(\.id)), as: UTF8.self)
            #expect(DatabaseSchema.set(raw, field: tags, in: &item))
            #expect(DatabaseSchema.set(item.type == .note ? "false" : "true", field: approved, in: &item))
            try await store.update(item)
        }
        for layout in ["list", "columns"] {
            var view = DatabaseView()
            view.layout = layout
            view.columns = ["title", status.key, tags.key, approved.key]
            if layout == "columns" { view.groupBy = status.key }
            try await render(DatabaseItemsView(store: store, list: list, view: view,
                onOpen: { _ in }, onMove: { _ in }, onAdd: {}),
                name: "options-" + layout, scheme: layout == "columns" ? .dark : .light)
        }
        try await render(DatabaseFieldEditor(field: status, existingFields: list.databaseFields,
                                             onSave: { _ in }), name: "options-editor", scheme: .light)
        try await store.reloadFromDisk()
        let loaded = try #require(store.lists.first { $0.id == original.id })
        #expect(loaded.databaseFields.first?.options == status.options)
    }

    @Test func savedViewSettingsWorkInLightDarkAndLargeText() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let status = list.databaseFields[0], estimate = list.databaseFields[1]
        var view = DatabaseView()
        view.name = "Project"
        view.filters = [.init(field: status.key, operation: "equals", value: "Doing")]
        view.sorts = [.init(field: estimate.key)]
        view.columns = ["title", status.key, estimate.key]
        for layout in ["table", "calendar", "columns"] {
            view.layout = layout
            try await render(DatabaseViewEditor(view: view, fields: list.databaseFields, list: list, items: store.items,
                                                onSave: { _ in }), name: "database-settings-" + layout,
                             width: layout == "columns" ? 320 : 393,
                             size: layout == "columns" ? .accessibility1 : .large,
                             scheme: layout == "table" ? .light : .dark)
        }
        try await render(NavigationStack {
            DatabaseFilterEditor(view: .constant(view), fields: list.databaseFields, list: list, items: store.items)
        }, name: "database-filters", scheme: .light)
        try await render(NavigationStack {
            DatabaseColumnEditor(view: .constant(view), fields: list.databaseFields)
        }, name: "database-properties", scheme: .light)
        try await render(NavigationStack {
            DatabaseSortEditor(sorts: .constant(view.sorts), fields: list.databaseFields)
        }, name: "database-sorts", scheme: .light)
    }

    @Test func phoneViewsAndSamplesSurviveReload() async throws {
        let (store, original, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let baseID = UUID()
        var edited = original.includingListView(id: baseID)
        #expect(original.databaseViews.isEmpty)
        #expect(edited.databaseViews.map(\.layout) == ["list"])
        var filtered = edited.databaseViews[0].duplicate(in: edited.databaseViews)
        filtered.filters = [DatabaseFilter(field: "title", operation: "contains", value: "Design")]
        filtered.sorts = [DatabaseSort(field: "title")]
        filtered.groupBy = "type"
        edited.databaseViews.insert(filtered, at: 0)
        edited.defaultViewID = filtered.id
        try await store.updateList(edited)
        try await SampleData.addWeekendSamples(to: store)
        try await store.flushPendingWrites()
        let reopened = ItemStore(store: FileStore(root: root))
        try await reopened.bootstrap()
        let restored = try #require(reopened.lists.first { $0.id == original.id })
        #expect(restored.defaultViewID == filtered.id)
        #expect(restored.includingListView(id: UUID()).databaseViews == edited.databaseViews)
        #expect(reopened.item(note.id)?.title == note.title)
        let trip = try #require(reopened.lists.first { $0.name == "Weekend away" })
        #expect(trip.databaseViews.map(\.layout) == ["list", "columns", "table", "calendar"])
        #expect(reopened.items.filter { $0.listId == trip.id }.count == 6)
        #expect(reopened.lists.contains { $0.name == "Packing list" && $0.databaseViews.isEmpty })
    }

    @Test func ordinaryListsBeginWithTheirItemsAndSavedListsKeepTheirTabs() async throws {
        let (store, _, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var list = ItemList(id: UUID().uuidString, name: "Research", icon: "folder", color: .orange,
                            createdAt: .now, modifiedAt: .now, position: 1)
        try await store.addList(list)
        try await store.add(Item(type: .note, title: "Buying a car", listId: list.id))
        try await store.add(Item(type: .task, title: "Book an inspection", listId: list.id))
        var view = DatabaseView()
        view.name = "Compare"
        for saved in [false, true] {
            if saved {
                list.databaseViews = [view]
                try await store.updateList(list)
            }
            try await render(NavigationStack {
                ListDetailView(store: store, list: list, autoListPrefs: AutoListPreferences(),
                               calendarPreferences: CalendarPreferences())
            }, name: saved ? "saved-list-tabs" : "ordinary-list", scheme: .light) { host in
                @MainActor func collection(in view: UIView) -> UICollectionView? {
                    if let cv = view as? UICollectionView, cv.accessibilityIdentifier == "list.collection" { return cv }
                    for child in view.subviews {
                        if let cv = collection(in: child) { return cv }
                    }
                    return nil
                }
                let cv = try #require(collection(in: host.view))
                typealias Source = UICollectionViewDiffableDataSource<ListDetailCollectionView.SectionKey, ListDetailCollectionView.RowItem>
                let source = try #require(cv.dataSource as? Source)
                #expect(source.snapshot().sectionIdentifiers.contains(.viewTabs) == saved)
                #expect(source.snapshot().itemIdentifiers.contains(.viewTabs) == saved)
            }
        }
        let requested = DocumentListDestination(id: list.id, viewID: view.id)
        let preferences = ListViewPreferences()
        #expect(preferences.savedViewID(for: list.id) == nil)
        try await render(NavigationStack {
            ListDetailView(store: store, list: list, autoListPrefs: AutoListPreferences(),
                           calendarPreferences: CalendarPreferences(), openingView: requested)
        }, name: "temporary-linked-table", scheme: .light) { host in
            @MainActor func table(in view: UIView) -> Bool {
                view.accessibilityIdentifier == "database.table.scroll" || view.subviews.contains { table(in: $0) }
            }
            #expect(table(in: host.view))
        }
        #expect(preferences.savedViewID(for: list.id) == nil)
    }

    @Test func viewNamesFitBesideTheSidebarAndScrollAtNarrowWidths() async throws {
        let views = [("Shortlist", "table"), ("Progress", "columns"), ("Registration", "calendar")].map { name, layout in
            var view = DatabaseView()
            view.name = name
            view.layout = layout
            return view
        }
        for (width, size, scrolls) in [(CGFloat(486), DynamicTypeSize.large, false), (393, .large, true),
                                      (486, .accessibility1, true), (800, .large, false)] {
            let tabs = SavedViewTabs(views: views, selectedID: views[1].id, tint: .blue, allLayout: .list,
                                     availableLayouts: [.list, .columns, .table], onSelect: { _ in },
                                     onSetAllLayout: { _ in }, onNew: {}, onEdit: { _ in }, onEditProperties: {},
                                     onDelete: { _ in })
            try await render(tabs.frame(width: width), name: "tab-space-\(Int(width))-\(size.isAccessibilitySize)",
                             width: width, size: size, scheme: .light) { host in
                @MainActor func overflowing(_ view: UIView) -> Bool {
                    if let scroll = view as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 { return true }
                    return view.subviews.contains { overflowing($0) }
                }
                #expect(overflowing(host.view) == scrolls, "width \(width), size \(size)")
            }
        }
    }

    @Test func boardFitsThreeReadableColumnsWhenTheSidebarCloses() {
        let full = DatabaseBoardLayout.columnWidth(available: 834, columns: 3, size: .large)
        #expect(full >= 248 && 32 + 24 + 3 * full <= 834)
        // A select field also has a fourth "No Status" drop target.
        let withEmptyGroup = DatabaseBoardLayout.columnWidth(available: 834, columns: 4, size: .large)
        let nextColumnX = 16 + 3 * (withEmptyGroup + 12)
        #expect(withEmptyGroup >= 248 && nextColumnX < 834 && nextColumnX + withEmptyGroup > 834)
        #expect(DatabaseBoardLayout.columnWidth(available: 486, columns: 3, size: .large) == 300)
        #expect(DatabaseBoardLayout.columnWidth(available: 393, columns: 3, size: .large) == 300)
        #expect(DatabaseBoardLayout.columnWidth(available: 834, columns: 3, size: .accessibility1) == 408)
        #expect(DatabaseBoardLayout.columnWidth(available: 834, columns: 0, size: .large) == 300)
        #expect(DatabaseBoardLayout.columnWidth(available: 320, columns: 1, size: .large) == 288)
    }

    @Test func openingALivePreviewReachesItsSavedTableInsideTheDocumentStack() async throws {
        let (store, _, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var list = ItemList(id: UUID().uuidString, name: "Models", icon: "folder", color: .blue,
                            createdAt: .now, modifiedAt: .now, position: 1)
        var view = DatabaseView()
        view.name = "Shortlist"
        list.databaseViews = [view]
        try await store.addList(list)
        try await store.add(Item(type: .note, title: "2019 hatchback", listId: list.id))
        var note = Item(type: .note, title: "Research", listId: ItemList.inboxId)
        let target = DocumentPreviewTarget.list(.init(id: list.id, viewID: view.id))
        note.body = try #require(target.markdown(from: note, items: store.items, lists: store.lists))
        try await store.add(note)

        try await render(ItemDetailSheet(item: note, store: store), name: "linked-table-route", scheme: .light) { host in
            @MainActor func preview(in view: UIView) -> MarkdownDocumentPreview? {
                if view.accessibilityIdentifier?.hasPrefix("markdown.preview.overlay.") == true {
                    var responder = view.next
                    while let current = responder {
                        if let card = current as? UIHostingController<MarkdownDocumentPreview> { return card.rootView }
                        responder = current.next
                    }
                }
                for child in view.subviews {
                    if let found = preview(in: child) { return found }
                }
                return nil
            }
            @MainActor func visibleTable(in view: UIView) -> UIView? {
                guard !view.isHidden else { return nil }
                if view.accessibilityIdentifier == "database.table.scroll" { return view }
                for child in view.subviews {
                    if let table = visibleTable(in: child) { return table }
                }
                return nil
            }
            let card = try #require(preview(in: host.view))
            #expect(card.block.target == target)
            #expect(visibleTable(in: host.view) == nil)
            card.perform(.open(card.block.target))
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(50))
                if visibleTable(in: host.view) != nil { break }
            }
            // Wait for the push to finish. The arriving view is already in
            // the hierarchy when most of it is still beyond the right edge.
            try await Task.sleep(for: .milliseconds(600))
            let table = try #require(visibleTable(in: host.view))
            let point = table.convert(CGPoint(x: table.bounds.midX, y: table.bounds.midY), to: host.view)
            let hit = try #require(host.view.hitTest(point, with: nil))
            #expect(hit === table || hit.isDescendant(of: table))
        }
        #expect(ListViewPreferences().savedViewID(for: list.id) == nil)
    }

    @Test func tableBoardAndDocumentRenderAndTitleHasNoDuplicateAccessory() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for layout in ["table", "columns", "list"] {
            var view = DatabaseView(); view.layout = layout; view.columns += list.databaseFields.map(\.key)
            if layout == "columns" { view.groupBy = list.databaseFields[0].key }
            try await render(NavigationStack {
                DatabaseItemsView(store: store, list: list, view: view, onOpen: { _ in }, onMove: { _ in }, onAdd: {})
                    .navigationTitle("Project").navigationBarTitleDisplayMode(.inline)
            }, name: "database-" + layout)
        }
        var narrow = DatabaseView(); narrow.columns += list.databaseFields.map(\.key)
        try await render(DatabaseItemsView(store: store, list: list, view: narrow, onOpen: { _ in }, onMove: { _ in }, onAdd: {}),
                         name: "database-narrow-light", width: 320, size: .accessibility2, scheme: .light)
        try await render(ItemDocumentView(item: note, store: store, onBeginMove: { _ in }),
                         name: "document-narrow-light", width: 320, size: .accessibility2, scheme: .light)
        try await render(ItemDocumentView(item: note, store: store, onBeginMove: { _ in }), name: "document-properties") { host in
            @MainActor func textViews(_ view: UIView) -> [UITextView] {
                if let text = view as? UITextView { return [text] }
                return view.subviews.flatMap(textViews)
            }
            let views = textViews(host.view)
            let title = try #require(views.first { $0.accessibilityIdentifier == "document.title" })
            #expect(title.accessibilityLabel == String(localized: "Title"))
            #expect((title as? ListsEditingTextView)?.editingBar == nil)
            let body = try #require(views.first { $0.accessibilityIdentifier == "document.body" })
            #expect(body.accessibilityLabel == String(localized: "Notes"))
            #expect((body as? ListsEditingTextView)?.editingBar is MarkdownReminderToolbar)
        }
    }
    @Test func monthAndDayFitWideAndShortWindows() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = .current
        let date = try #require(DateComponents(calendar: calendar, year: 2027, month: 5, day: 17, hour: 9).date)
        let items = [
            Item(type: .event, title: "Inspection", listId: "work", due: date, end: date.addingTimeInterval(3600)),
            Item(type: .task, title: "Call the seller", listId: "home", due: date.addingTimeInterval(7200)),
            Item(type: .event, title: "Lunch by the river", listId: "home",
                 due: date.addingTimeInterval(12600), end: date.addingTimeInterval(15300)),
            Item(type: .task, title: "Send the paperwork", listId: "work", due: date.addingTimeInterval(21600)),
            Item(type: .event, title: "Leave", listId: "home", due: date.addingTimeInterval(8 * 86400),
                 end: date.addingTimeInterval(10 * 86400))
        ]
        let prefs = CalendarProjectionPreferences(recurrenceVisibility: .visibleRange, showTasks: true, showEvents: true,
            showNotes: true, showCompletedItems: true, showCompletedHistory: false, showMissedHistory: false, hiddenListIds: [])
        let interval = CalendarDateMath.monthGridInterval(containing: date, calendar: calendar)
        let entries = CalendarProjection.entries(items: items, in: interval, preferences: prefs, now: date, calendar: calendar)
        let index = CalendarEntryIndex(entries: entries, interval: interval, calendar: calendar)
        #expect(index.entries(on: date).count == 4)
        #expect(CalendarDateMath.days(in: interval, calendar: calendar).count == 42)
        let cases: [(CGFloat, CGFloat, CalendarNavigationState.MonthLayout, DynamicTypeSize)] = [
            (900, 620, .list, .large), (756, 308, .list, .large), (880, 672, .list, .accessibility1),
            (393, 652, .details, .large), (393, 743, .list, .large),
            (393, 743, .stacked, .large), (320, 580, .stacked, .accessibility2)
        ]
        for (width, height, layout, size) in cases {
            let header = Text("May").font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 8)
            let month = CalendarMonthView(anchor: date, selectedDate: .constant(date), density: .details,
                showWeekends: true, showWeekNumbers: true, calendar: calendar, tint: .red, index: index,
                colorForEntry: { $0.listId == "home" ? .orange : .indigo },
                canToggle: { _ in true }, onToggle: { _ in }, onOpen: { _ in }, layout: layout, navigationHeader: AnyView(header))
            try await render(month.frame(width: width, height: height).clipped(),
                             name: "planner-\(layout.rawValue)-\(Int(width))", width: width,
                             height: height, size: size, scheme: width == 900 ? .dark : .light)
        }
    }

    @Test func compactAndDetailsMonthRenderFromSharedProjection() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = DateComponents(calendar: calendar, year: 2026, month: 10, day: 16, hour: 9).date!
        let event = Item(type: .event, title: "Review meeting", listId: list.id, due: date, end: date.addingTimeInterval(3600))
        try await store.add(event)
        let prefs = CalendarProjectionPreferences(recurrenceVisibility: .visibleRange, showTasks: true, showEvents: true,
            showNotes: true, showCompletedItems: true, showCompletedHistory: false, showMissedHistory: false, hiddenListIds: [])
        let interval = CalendarDateMath.monthGridInterval(containing: date, calendar: calendar)
        let entries = CalendarProjection.entries(items: store.items, in: interval, preferences: prefs, now: date, calendar: calendar)
        let index = CalendarEntryIndex(entries: entries, interval: interval, calendar: calendar)
        for layout in [CalendarNavigationState.MonthLayout.compact, .details, .list] {
            try await render(CalendarMonthView(anchor: date, selectedDate: .constant(date), density: .compact,
                showWeekends: true, showWeekNumbers: false, calendar: calendar, tint: .pink, index: index,
                colorForEntry: { _ in .pink }, canToggle: { _ in true }, onToggle: { _ in }, onOpen: { _ in },
                layout: layout, navigationHeader: AnyView(Text("October").font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading).padding(16))), name: "month-" + layout.rawValue)
        }
    }
    @Test func independentCellWritesPreserveEachOtherAndDocumentText() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let status = list.databaseFields[0], estimate = list.databaseFields[1]
        async let first: Void = store.updateDatabaseValue("27", field: estimate, itemID: note.id)
        async let second: Void = store.updateDatabaseValue(status.options[0].id.uuidString, field: status, itemID: note.id)
        #expect(store.applyDocumentTextSync(note.id, title: nil, body: "Concurrent document text"))
        _ = try await (first, second)
        try await store.flushPendingWrites()
        let cold = ItemStore(store: FileStore(root: root)); try await cold.bootstrap()
        let saved = try #require(cold.item(note.id))
        #expect(DatabaseSchema.property(estimate, in: saved)?.value == "27")
        #expect(DatabaseSchema.property(status, in: saved)?.value == status.options[0].id.uuidString)
        #expect(saved.body.trimmingCharacters(in: .newlines) == "Concurrent document text")
    }

    @Test func rejectedPropertyValuesDoNotBlockMaintenance() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let number = list.databaseFields[1]
        #expect(!store.applyDatabaseValueSync("invalid number", field: number, itemID: note.id))
        await #expect(throws: DatabaseValueError.self) { try await store.updateDatabaseValue("invalid number", field: number, itemID: note.id) }
        await #expect(throws: DatabaseValueError.self) { try await store.updateDatabaseValue("2", field: number, itemID: UUID()) }
        try await store.reloadFromDisk()
        #expect(DatabaseSchema.property(number, in: try #require(store.item(note.id))) == nil)
    }

    @Test func inlineEditsRemainDurableWithoutAFieldBlurOrDraftLifetime() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let number = list.databaseFields[1]
        do {
            let draft = DatabaseValueDraft(raw: "")
            for value in ["1", "12", "123"] {
                draft.edit(value, field: number) { store.applyDatabaseValueSync($0, field: number, itemID: note.id) }
            }
            #expect(DatabaseSchema.property(number, in: try #require(store.item(note.id)))?.value == "123")
        }
        // No focus-change/save callback runs before this maintenance boundary.
        try await store.reloadFromDisk()
        let cold = ItemStore(store: FileStore(root: root)); try await cold.bootstrap()
        #expect(DatabaseSchema.property(number, in: try #require(cold.item(note.id)))?.value == "123")
    }

    @Test func inlineTextAndQueuedSelectionPreserveOtherFieldsAcrossMaintenance() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = DatabaseField(name: "Notes", kind: .text)
        try await store.saveDatabaseFields(list.databaseFields + [text], in: list.id)
        let status = list.databaseFields[0]
        async let selection: Void = store.updateDatabaseValue(status.options[0].id.uuidString, field: status, itemID: note.id)
        for raw in ["Draft", "Draft\nwith two lines"] {
            #expect(store.applyDatabaseValueSync(raw, field: text, itemID: note.id))
        }
        #expect(store.applyDocumentTextSync(note.id, body: "Independent document edit"))
        try await selection
        try await store.reloadFromDisk()
        let saved = try #require(store.item(note.id))
        #expect(DatabaseSchema.property(text, in: saved)?.value == "Draft\nwith two lines")
        #expect(DatabaseSchema.property(status, in: saved)?.value == status.options[0].id.uuidString)
        #expect(saved.body.trimmingCharacters(in: .newlines) == "Independent document edit")
    }

    @Test func inlineEditPreservesASelectionAcceptedWhileItsSaveIsSuspended() async throws {
        let gate = PropertyAcceptanceGate()
        var hooks = ItemStore.MaintenanceTestHooks()
        hooks.databaseValueAccepted = { await gate.pause() }
        let (store, list, note, root) = try await fixture(hooks: hooks)
        defer { try? FileManager.default.removeItem(at: root); gate.open() }
        let status = list.databaseFields[0], number = list.databaseFields[1]
        let selected = status.options[0].id.uuidString
        gate.enabled = true
        let selection = Task { try await store.updateDatabaseValue(selected, field: status, itemID: note.id) }
        for await _ in gate.reached.stream { break }
        #expect(DatabaseSchema.property(status, in: try #require(store.item(note.id)))?.value == selected)
        #expect(store.applyDatabaseValueSync("42", field: number, itemID: note.id))
        gate.open()
        try await selection.value
        try await store.reloadFromDisk()
        let saved = try #require(store.item(note.id))
        #expect(DatabaseSchema.property(status, in: saved)?.value == selected)
        #expect(DatabaseSchema.property(number, in: saved)?.value == "42")
    }

    @Test func changingARowKeepsReviewChoicesOnlyForTheSamePastedColumns() throws {
        let first = try DatabaseTableInput(source: "Model,Cost,Year\nMetro,18K,2020")
        let draft = TableImportDraft(table: first)
        draft.selection.name = "Shortlist"
        draft.selection.title = 2
        draft.selection.columns = [nil, .number, .text]
        let corrected = try DatabaseTableInput(source: "Model,Cost,Year\nMetro,18000,2020")
        let next = TableImportDraft(table: corrected, revising: draft)
        #expect(next.selection == draft.selection)
        #expect(next.table.rows[0][1] == "18000")
        let reordered = try DatabaseTableInput(source: "Cost,Model,Year\n18000,Metro,2020")
        #expect(TableImportDraft(table: reordered, revising: draft).selection == reordered.selection())
        let file = TableImportDraft(table: corrected, fileName: "Inventory", revising: draft)
        #expect(file.selection == corrected.selection(named: "Inventory"))
        #expect(TableImportDraft(table: corrected, revising: file).selection == corrected.selection())
        let tsv = try DatabaseTableInput(source: "Model\tCost\tYear\nMetro\t18000\t2020")
        #expect(TableImportDraft(table: tsv, revising: draft).selection == tsv.selection())
    }

    @Test func tableImportSheetKeepsRawCharactersAndReviewIsReadOnly() async throws {
        let (store, _, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let originalItems = store.items
        let originalLists = store.lists
        let source = "Model,Year,Status,Price\nYaris,2018,Shortlist,12000\nFocus,2017,Viewed,9600\nSwift,2016,New,11000"
        var created: ItemList?
        let sheet = DatabaseTableImportSheet(store: store) { created = $0 }
        try await render(sheet, name: "table-import-empty", scheme: .light)
        try await render(sheet, name: "table-import-filled") { host in
            @MainActor func find(_ view: UIView) -> UITextView? {
                if let input = view as? UITextView, input.accessibilityIdentifier == "table.import.source" { return input }
                for child in view.subviews { if let input = find(child) { return input } }
                return nil
            }
            let input = try #require(find(host.view))
            #expect(input.isEditable && input.text.isEmpty)
            #expect(input.smartQuotesType == .no && input.smartDashesType == .no && input.autocorrectionType == .no)
            #expect(input.becomeFirstResponder())
            input.insertText(source)
            input.resignFirstResponder()
            try await Task.sleep(for: .milliseconds(250))
            #expect(input.text == source)
        }
        let table = try DatabaseTableInput(source: source)
        let review = NavigationStack {
            DatabaseTableReview(store: store, draft: TableImportDraft(table: table, fileName: "Cars")) { created = $0 }
        }
        try await render(review, name: "table-import-review", scheme: .light)
        try await render(review, name: "table-import-review-large", width: 375, height: 724, size: .accessibility2)
        #expect(created == nil)
        #expect(store.items == originalItems && store.lists == originalLists)
    }

    @Test func liveValueDraftValidatesRetainsFailuresAndSavesRapidChangesInOrder() async {
        let field = DatabaseField(name: "Estimate", kind: .number)
        let draft = DatabaseValueDraft(raw: "")
        var writes: [String] = []
        #expect(draft.readyForExport)
        draft.edit("-", field: field, using: { writes.append($0); return true })
        draft.receive("15", editing: false)
        #expect(draft.raw == "-" && draft.error == nil && !draft.readyForExport)
        draft.edit("", field: field, using: { $0.isEmpty })
        #expect(draft.readyForExport && writes.isEmpty)
        draft.save("not a number", field: field, using: { writes.append($0) })
        #expect(draft.error != nil && writes.isEmpty)
        for value in ["1", "2", "1"] {
            draft.save(value, field: field, using: { value in await Task.yield(); writes.append(value) })
        }
        await draft.finishSaving()
        #expect(writes == ["1", "2", "1"] && draft.readyForExport)
        #expect(draft.raw == "1" && draft.error == nil && draft.pendingSaves == 0)
        draft.save("3", field: field, using: { _ in throw DatabaseValueError.invalidValue })
        await draft.finishSaving()
        draft.receive("1", editing: false)
        #expect(draft.raw == "3" && draft.error != nil && !draft.readyForExport)
        draft.save(draft.raw, field: field, using: { writes.append($0) })
        await draft.finishSaving()
        #expect(draft.raw == "3" && draft.error == nil && draft.readyForExport)
    }

    @Test func boundedTableHasOneScrollSurfaceAndPinnedHeaders() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<20 {
            try await store.add(Item(type: .task, title: "Table row \(index)", listId: list.id))
        }
        var view = DatabaseView(); view.columns += list.databaseFields.map(\.key)
        try await render(DatabaseItemsView(store: store, list: list, view: view, onOpen: { _ in }, onMove: { _ in }, onAdd: {}), name: "database-bounded") { host in
            @MainActor func collections(_ view: UIView) -> [UICollectionView] {
                (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(collections)
            }
            let tables = collections(host.view)
            #expect(tables.count == 1)
            let table = try #require(tables.first)
            #expect(!table.bounces && !table.alwaysBounceHorizontal && !table.alwaysBounceVertical)
            #expect(table.contentSize.width > table.bounds.width)
            #expect(table.contentSize.height > table.bounds.height)
            table.setContentOffset(CGPoint(x: 100, y: 160), animated: false)
            table.layoutIfNeeded()
            let header = try #require(table.collectionViewLayout.layoutAttributesForSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0)))
            #expect(header.frame.minY == table.contentOffset.y)
            let corner = try #require(table.collectionViewLayout.layoutAttributesForSupplementaryView(
                ofKind: DatabaseTableLayout.titleHeader, at: IndexPath(item: 0, section: 0)))
            #expect(corner.frame.origin == table.contentOffset)
            #expect(corner.frame.width <= table.bounds.width * 0.46)
            #expect(corner.zIndex > header.zIndex)
            let left = try #require(table.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 8, section: 0)))
            let right = try #require(table.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 9, section: 0)))
            #expect(left.frame.minX == table.contentOffset.x)
            #expect(left.frame.width == corner.frame.width)
            #expect(left.frame.minY == right.frame.minY)
            #expect(left.zIndex > right.zIndex && header.zIndex > left.zIndex)
            #expect(right.frame.minX == header.frame.minX && right.frame.minX < left.frame.maxX)
            // A property scrolled under a title must never receive the title's tap.
            let title = try #require(table.cellForItem(at: left.indexPath))
            let hit = try #require(table.hitTest(CGPoint(x: left.frame.maxX - 24, y: left.frame.midY), with: nil))
            #expect(hit.isDescendant(of: title))
            let add = try #require(table.collectionViewLayout.layoutAttributesForItem(
                at: IndexPath(item: table.numberOfItems(inSection: 0) - 1, section: 0)))
            #expect(add.frame.minX == table.contentOffset.x)
            #expect(add.frame.width == table.bounds.width)
        }
    }

    @Test func titleOnlyAndEmptyViewsKeepOneUsableAddLine() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var view = DatabaseView()
        view.columns = ["title", "title", "unknown"]
        for empty in [false, true] {
            if empty { view.filters = [.init(field: "title", operation: "equals", value: "Does not exist")] }
            try await render(DatabaseItemsView(store: store, list: list, view: view, onOpen: { _ in }, onMove: { _ in }, onAdd: {}),
                             name: empty ? "database-empty" : "database-titles") { host in
                @MainActor func tableIn(_ view: UIView) -> UICollectionView? {
                    if let table = view as? UICollectionView, table.accessibilityIdentifier == "database.table.scroll" { return table }
                    for child in view.subviews {
                        if let table = tableIn(child) { return table }
                    }
                    return nil
                }
                let table = try #require(tableIn(host.view))
                #expect(table.numberOfItems(inSection: 0) == (empty ? 1 : 4))
                #expect(abs(table.contentSize.width - table.bounds.width) < 0.5)
                let corner = try #require(table.collectionViewLayout.layoutAttributesForSupplementaryView(
                    ofKind: DatabaseTableLayout.titleHeader, at: IndexPath(item: 0, section: 0)))
                #expect(corner.frame.width == table.bounds.width)
                #expect(table.collectionViewLayout.layoutAttributesForSupplementaryView(
                    ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0)) == nil)
            }
        }
    }

    @Test func unfinishedEntriesAreScopedToEachColumnAndGrouping() {
        let drafts = DatabaseEntryDrafts()
        drafts.draft(field: "status", group: "pending").title = "Overnight bag"
        drafts.draft(field: "flag", group: "true").title = "Top up"
        #expect(drafts.draft(field: "status", group: "pending").title == "Overnight bag")
        #expect(drafts.draft(field: "status", group: "passed").title.isEmpty)
        #expect(drafts.draft(field: "done", group: "true").title.isEmpty)
        #expect(drafts.draft(field: "flag", group: "true").title == "Top up")
    }

    @Test func markedCandidateRemainsLocalUntilConfirmed() async throws {
        let draft = DatabaseEntryDrafts.Draft()
        var saved: [String] = []
        let row = DatabaseInlineAddRow(groupID: "", draft: draft) { saved.append($0) }
        try await render(row, name: "database-composition", scheme: .light) { host in
            @MainActor func find(_ view: UIView) -> UITextView? {
                if let input = view as? UITextView { return input }
                return view.subviews.lazy.compactMap { find($0) }.first
            }
            let input = try #require(find(host.view))
            #expect(input.becomeFirstResponder())
            try await Task.sleep(for: .milliseconds(120))
            input.insertText("Test ")
            input.setMarkedText("ka", selectedRange: NSRange(location: 2, length: 0))
            #expect(input.markedTextRange != nil)
            try await Task.sleep(for: .milliseconds(80))
            #expect(draft.title == "Test ")
            input.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
            input.unmarkText()
            try await Task.sleep(for: .milliseconds(80))
            #expect(draft.title == "Test かな")
            input.insertText("\n")
            try await Task.sleep(for: .milliseconds(100))
            #expect(saved == ["Test かな"])
            #expect(input.text.isEmpty && draft.title.isEmpty)
            #expect(input.isFirstResponder)
        }
    }

    @Test func inlineReturnCreatesExactlyOneMatchingItemAndKeepsFocus() async throws {
        let (store, list, _, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let status = list.databaseFields[0]
        var view = DatabaseView()
        view.filters = [.init(field: status.key, operation: "equals", value: "Doing")]
        let title = "2018 Focus"
        try await render(DatabaseItemsView(store: store, list: list, view: view, onOpen: { _ in }, onMove: { _ in }, onAdd: {}),
                         name: "database-inline-return", scheme: .light) { host in
            @MainActor func textViews(_ view: UIView) -> [UITextView] {
                (view as? UITextView).map { [$0] } ?? view.subviews.flatMap(textViews)
            }
            let input = try #require(textViews(host.view).first { $0.isEditable && $0.text.isEmpty })
            let prompt = try #require(input.subviews.compactMap { $0 as? UILabel }.first { $0.text == "New Item" })
            #expect(prompt.textColor == .secondaryLabel && !prompt.isHidden)
            #expect(input.becomeFirstResponder())
            try await Task.sleep(for: .milliseconds(200))
            #expect(input.inlinePredictionType == .no)
            #expect(input.autocorrectionType == .no)
            input.insertText(title)
            try await Task.sleep(for: .milliseconds(100))
            input.insertText("\n")
            try await Task.sleep(for: .milliseconds(450))
            let added = store.items.filter { $0.title == title }
            #expect(added.count == 1)
            let saved = try #require(added.first)
            #expect(DatabaseQuery.matches(saved, view: view, list: list, fields: list.databaseFields))
            let active = try #require(textViews(host.view).first { $0.isFirstResponder })
            #expect(active.text.isEmpty)
            active.resignFirstResponder()
        }
        try await store.flushPendingWrites()
        let cold = ItemStore(store: FileStore(root: root))
        try await cold.bootstrap()
        #expect(cold.items.filter { $0.title == title }.count == 1)
    }

    @Test func noteShowsAvailablePhoneFieldsAndClearingOneKeepsItsEditor() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let field = list.databaseFields[1]
        @MainActor func inputs(_ view: UIView) -> [UITextField] {
            (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(inputs)
        }
        try await render(ItemDocumentView(item: note, store: store), name: "note-filled-only", scheme: .light) { host in
            // iPhone exposes unfilled fields inline because it has no Show Details button.
            let hasEstimate = inputs(host.view).contains { $0.keyboardType == .numbersAndPunctuation }
            #expect(hasEstimate == (UIDevice.current.userInterfaceIdiom == .phone))
        }
        try await store.updateDatabaseValue("", field: list.databaseFields[0], itemID: note.id)
        try await store.updateDatabaseValue("500", field: field, itemID: note.id)
        let current = try #require(store.item(note.id))
        try await render(ItemDocumentView(item: current, store: store), name: "note-edit-filled", scheme: .light) { host in
            let input = try #require(inputs(host.view).first { $0.text == "500" })
            #expect(input.becomeFirstResponder())
            try await Task.sleep(for: .milliseconds(200))
            input.selectedTextRange = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)
            input.deleteBackward()
            try await Task.sleep(for: .milliseconds(200))
            #expect(input.text == "" && input.isFirstResponder)
            #expect(store.item(note.id)?.customProperties.isEmpty == true)
            input.insertText("61500")
            try await Task.sleep(for: .milliseconds(200))
            #expect(input.text == "61500" && input.isFirstResponder)
            input.resignFirstResponder()
        }
        try await store.flushPendingWrites()
        let reopened = ItemStore(store: FileStore(root: root))
        try await reopened.bootstrap()
        let saved = try #require(reopened.item(note.id))
        #expect(DatabaseSchema.property(field, in: saved)?.value == "61500")
        #expect(saved.body.trimmingCharacters(in: .newlines) == note.body)
    }

    @Test func editsCanCrossSortPositionsWithoutLosingTheRestOfTheNumber() async throws {
        let (store, list, note, root) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let estimate = list.databaseFields[1]
        try await store.updateDatabaseValue("500", field: estimate, itemID: note.id)
        var view = DatabaseView()
        view.columns = ["title", estimate.key]
        view.sorts = [.init(field: estimate.key)]
        // The first digit fails this filter. The user must still be able
        // to type the other three digits before the row is repositioned.
        view.filters = [.init(field: estimate.key, operation: "greater", value: "10")]
        try await render(DatabaseItemsView(store: store, list: list, view: view, onOpen: { _ in }, onMove: { _ in }, onAdd: {}),
                         name: "database-edited-sort", scheme: .light) { host in
            @MainActor func textFields(_ view: UIView) -> [UITextField] {
                (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(textFields)
            }
            let input = try #require(textFields(host.view).first { $0.text == "500" })
            #expect(input.becomeFirstResponder())
            try await Task.sleep(for: .milliseconds(200))
            input.selectedTextRange = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)
            for digit in ["1", "5", "0", "0"] {
                input.insertText(digit)
                try await Task.sleep(for: .milliseconds(120))
                #expect(input.isFirstResponder)
            }
            let edited = try #require(store.item(note.id))
            #expect(DatabaseSchema.property(estimate, in: edited)?.value == "1500")
            #expect(input.text == "1500")
            input.resignFirstResponder()
            try await Task.sleep(for: .milliseconds(200))
        }
        try await store.flushPendingWrites()
        let cold = ItemStore(store: FileStore(root: root))
        try await cold.bootstrap()
        let saved = try #require(cold.item(note.id))
        #expect(DatabaseSchema.property(estimate, in: saved)?.value == "1500")
        #expect(saved.body.trimmingCharacters(in: .newlines) == note.body)
    }

    @Test func groupingOnlyChangesHowCanonicalWholeNumbersLook() {
        let locale = Locale(identifier: "en_AU")
        #expect(DatabaseNumberText.grouped("54000", locale: locale) == "54,000")
        #expect(DatabaseNumberText.grouped("-12950", locale: locale) == "-12,950")
        for raw in ["", "0", "20", "00003456", ".02", "1.", "10001.035", "12e5", "98765432101234567890"] {
            #expect(DatabaseNumberText.grouped(raw, locale: locale) == nil)
        }
    }

    @Test func titlePinningLeavesRoomForOneEditableProperty() {
        let phone = DatabaseTableMetrics(viewport: 393, preferredTitle: 300, preferredValues: [140, 310], accessibility: false)
        #expect(phone.pinsTitle && phone.titleWidth == 180)
        #expect(phone.valueWidths == [140, 213])
        #expect(phone.offset(revealingValue: 0, viewport: 393, current: 100) == 0)
        #expect(phone.offset(revealingValue: 1, viewport: 393, current: 0) == 140)
        let comparison = DatabaseTableMetrics(viewport: 393, preferredTitle: 300, preferredValues: [156, 92, 180], accessibility: false)
        #expect(comparison.titleWidth >= 150 && comparison.valueWidths[1] > 82)
        #expect(comparison.titleWidth + comparison.valueWidths.prefix(2).reduce(0, +) == 393)
        let nested = DatabaseTableMetrics(viewport: 393, preferredTitle: 300, preferredValues: [92, 156],
                                          accessibility: false, hierarchical: true)
        #expect(nested.titleWidth == 180)
        let pad = DatabaseTableMetrics(viewport: 900, preferredTitle: 300, preferredValues: [120, 120], accessibility: false)
        #expect(pad.pinsTitle && pad.contentWidth == 900 && pad.titleWidth == 300)
        let single = DatabaseTableMetrics(viewport: 320, preferredTitle: 400, preferredValues: [], accessibility: true)
        #expect(!single.pinsTitle && single.contentWidth == 320 && single.titleWidth == 320)
        let large = DatabaseTableMetrics(viewport: 320, preferredTitle: 490, preferredValues: [350, 240], accessibility: true)
        #expect(!large.pinsTitle && large.valueWidths == [320, 240])
        #expect(large.offset(revealingValue: 0, viewport: 320, current: 0) == 320)
        #expect(large.offset(revealingValue: 1, viewport: 320, current: 320) == 560)
        let compact = DatabaseTableMetrics(viewport: 260, preferredTitle: 300, preferredValues: [120], accessibility: false)
        #expect(!compact.pinsTitle && compact.titleWidth == 260)
    }

}

@MainActor protocol HostedViewTests {}

extension HostedViewTests {
    func render<V: View>(_ view: V, name: String, width: CGFloat = 393, height: CGFloat = 852, size: DynamicTypeSize = .large, scheme: ColorScheme = .dark, inspect: (@MainActor (UIHostingController<AnyView>) async throws -> Void)? = nil) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size).preferredColorScheme(scheme)))
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        host.view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(500)); host.view.layoutIfNeeded()
        try await inspect?(host)
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
        try #require(image.pngData()).write(to: TestStore.renderingDirectory.appendingPathComponent("lists-audit-" + name + ".png"))
    }
}

@MainActor private final class PropertyAcceptanceGate {
    var enabled = false
    let reached = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let resumed = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    func pause() async {
        guard enabled else { return }
        reached.continuation.yield(())
        for await _ in resumed.stream { return }
    }
    func open() { resumed.continuation.yield(()); resumed.continuation.finish() }
}
