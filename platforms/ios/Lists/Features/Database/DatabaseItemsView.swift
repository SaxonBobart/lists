import SwiftUI

/// Saved views are projections of existing items. They never manufacture a
/// second collection or change hierarchy just because a filter/group changes.
struct DatabaseItemsView: View {
    let store: ItemStore
    let list: ItemList
    let view: DatabaseView
    let onOpen: (Item) -> Void
    let onMove: (Item) -> Void
    let onAdd: () -> Void
    /// Mirrors the list's own "Show Completed Items" / "Show Past Events"
    /// switches so changing the view never brings hidden items back.
    var showCompleted = true
    var showPastEvents = true
    /// The list's own sort, used when the view has no sort rules.
    var fallbackOrder: [UUID: Int]? = nil
    /// The list's default new-item type, used by the inline "New Item" line.
    var newItemType: Item.ItemType = .task
    var body: some View {
        DatabaseItemsContent(store: store, list: list, view: view, onOpen: onOpen, onMove: onMove, onAdd: onAdd,
            showCompleted: showCompleted, showPastEvents: showPastEvents, fallbackOrder: fallbackOrder,
            newItemType: newItemType,
            fields: store.databaseFields(in: list),
            parents: Set(store.items.filter { $0.listId == list.id && $0.deletedAt == nil }.compactMap(\.parentId)))
    }
}

enum DatabaseBoardLayout {
    /// Fit a whole board when readable columns will fit. A dense board
    /// keeps its scroll and the next column peeks in at the trailing edge.
    static func columnWidth(available width: CGFloat, columns: Int, size: DynamicTypeSize) -> CGFloat {
        let standard: CGFloat = size.isAccessibilitySize ? 408 : 300
        let single = min(standard, max(180, width - 32))
        guard columns > 1, !size.isAccessibilitySize else { return single }
        let minimum: CGFloat = size > .large ? 294 : 248
        let capacity = floor((width - 32 + 12) / (minimum + 12))
        guard capacity >= 2 else { return single }
        let visible = min(CGFloat(columns), capacity)
        let peek: CGFloat = CGFloat(columns) > visible ? 20 : 0
        let fit = floor((width - 32 - (visible - 1) * 12 - peek) / visible)
        return min(352, max(minimum, fit))
    }
}

private struct DatabaseItemsContent: View {
    let store: ItemStore
    let list: ItemList
    let view: DatabaseView
    let onOpen: (Item) -> Void
    let onMove: (Item) -> Void
    let onAdd: () -> Void
    let showCompleted: Bool
    let showPastEvents: Bool
    let fallbackOrder: [UUID: Int]?
    let newItemType: Item.ItemType
    let fields: [DatabaseField]
    let parents: Set<UUID>
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .body) private var titleWidth = ListsDensity.usesMacControls ? 208.0 : 300.0
    @ScaledMetric(relativeTo: .body) private var valueWidth = 120.0
    @ScaledMetric(relativeTo: .body) private var rowHeight = ListsDensity.usesMacControls ? 44.0 : 52.0
    @ScaledMetric(relativeTo: .subheadline) private var headerHeight = ListsDensity.usesMacControls ? 34.0 : 44.0
    @ScaledMetric(relativeTo: .caption) private var errorHeight = 100.0
    @State private var collapsed = Set<UUID>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var leadingColumn: String?
    @State private var lingering: [UUID: UUID] = [:]
    @State private var tableFocus = DatabaseTableFocus()
    @State private var columnFocus: DatabaseColumnFocus?
    @State private var typing: (id: UUID, field: DatabaseField, initial: String)?
    @State private var entryDrafts = DatabaseEntryDrafts()
    @State private var valueDrafts = DatabaseValueDraftCache()
    @State private var editing: Cell?
    @State private var failure: String?
    private struct Cell: Identifiable { let itemID: UUID; let key: String; var id: String { itemID.uuidString + key } }
    @State private var outsideViewID: UUID?
    private var candidateItems: [Item] {
        guard !showCompleted || !showPastEvents else { return store.items }
        let now = Date.now, calendar = Calendar.current
        return store.items.filter { item in
            if lingering[item.id] != nil { return true }
            if !showCompleted && item.isComplete(at: now) { return false }
            if !showPastEvents && item.isRolledOffPastEvent(now: now, calendar: calendar) { return false }
            return true
        }
    }
    /// Valid keystrokes save immediately. Only the sort and filter use
    /// the value from the start of this edit, so the first digit can't
    /// move the focused cell offscreen or remove it from the results.
    private var rows: [DatabaseQuery.Row] {
        var candidates = candidateItems
        var current: Item?
        if let typing, let index = candidates.firstIndex(where: { $0.id == typing.id }) {
            current = candidates[index]
            _ = DatabaseSchema.set(typing.initial, field: typing.field, in: &candidates[index])
        }
        var result = DatabaseQuery.rows(items: candidates, view: view, list: list, fields: fields,
                                        collapsed: collapsed, retaining: Set(lingering.keys), fallbackOrder: fallbackOrder)
        if let current, let index = result.firstIndex(where: { $0.id == current.id }) {
            let row = result[index]
            result[index] = .init(item: current, depth: row.depth, isContext: row.isContext)
        }
        return result
    }
    private var keys: [String] { view.visibleColumns(fields: fields) }
    var body: some View {
        let displayed = rows
        let groups = DatabaseQuery.groups(rows: displayed, view: view, list: list, fields: fields)
        VStack(spacing: 0) {
            if view.layout == "columns" { board(groups) }
            else if view.layout == "list" { listContent(groups) }
            else { table(groups) }
            HStack {
                if let id = outsideViewID, let item = store.item(id), item.deletedAt == nil,
                   !displayed.contains(where: { $0.id == id }) {
                    Button {
                        outsideViewID = nil
                        openDocument(item)
                    } label: {
                        Label("Added outside this view · Open", systemImage: "arrow.up.forward.square")
                            .font(.subheadline).lineLimit(2).frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityLabel("Open \(item.title), added outside this view")
                    .accessibilityIdentifier("database.added.open")
                } else {
                    let count = displayed.lazy.filter { !$0.isContext }.count
                    if view.layout == "table" && count > 0 {
                        DatabaseTableOutputMenu(count: count, groups: groups, list: list, view: view,
                                                fields: fields, finishEditing: { readyToExport(displayed) },
                                                error: $failure)
                    } else {
                        Text(count == 1 ? "1 item" : "\(count) items")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Button { finishCellEdit(); onAdd() } label: {
                    Label("Add with Details", systemImage: "square.and.pencil")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                #if targetEnvironment(macCatalyst)
                .buttonStyle(.plain)
                .help("Add with Details")
                #endif
                .accessibilityIdentifier("database.item.add")
            }
            .padding(.leading, 16).padding(.trailing, 8)
            .background(Color(.systemBackground))
        }
        .task(id: outsideViewID) {
            guard let id = outsideViewID else { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled && id == outsideViewID { outsideViewID = nil }
        }
        .sheet(item: $editing) { cell in cellEditor(cell).presentationDetents([.medium, .large]) }
        .itemMutationErrorAlert($failure)
    }
    private func tableLines(_ groups: [DatabaseQuery.Group]) -> [DatabaseTableLine] {
        // Draft validation changes row sizing only when an error appears.
        _ = valueDrafts.sizingRevision
        return groups.flatMap { group in
            var lines: [DatabaseTableLine] = []
            if !group.title.isEmpty { lines.append(.init(id: "group." + group.id, title: group.title, row: nil)) }
            lines += group.rows.map { row in
                let hasError = fields.contains { field in
                    valueDrafts.existingDraft(for: row.id.uuidString + field.key)?.error != nil
                }
                return .init(id: row.id.uuidString, title: nil, row: row, minimumHeight: hasError ? rowHeight + errorHeight : nil,
                             childrenExpanded: parents.contains(row.id) ? !collapsed.contains(row.id) : nil)
            }
            let context = DatabaseInlineEntry.Context(type: view.newItemType.flatMap(Item.ItemType.init(rawValue:)) ?? newItemType, groupBy: view.groupBy, filters: view.filters,
                                                      matchAny: view.matchAny, showCompleted: showCompleted)
            lines.append(.init(id: "add." + group.id, title: nil, row: nil, addGroup: group.id, entryContext: context))
            return lines
        }
    }
    private func table(_ groups: [DatabaseQuery.Group]) -> some View {
        GeometryReader { geometry in
            let columns = self.keys
            let widths = columns.dropFirst().map(preferredWidth)
            let metrics = DatabaseTableMetrics(viewport: geometry.size.width, preferredTitle: titleWidth,
                                               preferredValues: widths, accessibility: dynamicTypeSize.isAccessibilitySize,
                                               hierarchical: !parents.isEmpty)
            BoundedDatabaseTable(lines: tableLines(groups), keys: columns, fields: fields, metrics: metrics, reveal: columnFocus, focus: tableFocus,
                                 rowHeight: rowHeight, headerHeight: headerHeight,
                                 dynamicTypeSize: dynamicTypeSize, colorScheme: colorScheme) { part in
                HStack(spacing: 0) {
                    if part == .title {
                        columnHeading("title", width: metrics.titleWidth)
                    } else {
                        ForEach(Array(columns.dropFirst().enumerated()), id: \.element) { index, key in
                            columnHeading(key, width: metrics.valueWidths[index])
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground))
                .overlay(alignment: .trailing) { if part == .title && metrics.pinsTitle { columnSeparator } }
            } rowContent: { line, part in
                if let row = line.row {
                    HStack(spacing: 0) {
                        if part == .title {
                            cell(row, key: "title").frame(width: metrics.titleWidth, alignment: .leading).clipped()
                        } else {
                            ForEach(Array(columns.dropFirst().enumerated()), id: \.element) { index, key in
                                cell(row, key: key)
                                    .frame(width: metrics.valueWidths[index], alignment: .leading).clipped()
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .opacity(row.isContext ? 0.65 : 1)
                    .background(Color(.systemBackground))
                    .overlay(alignment: .trailing) { if part == .title && metrics.pinsTitle { columnSeparator } }
                    .overlay(alignment: .bottom) { Divider() }
                    .contentShape(.contextMenuPreview, Rectangle())
                    .modifier(ItemActionsModifier(item: row.item, store: store, onOpen: { openDocument(row.item) },
                        onMove: { finishCellEdit(); onMove(row.item) }, onToggle: { toggleCompletion(row) }))
                } else if let group = line.addGroup {
                    DatabaseInlineAddRow(groupID: group, draft: entryDrafts.draft(field: view.groupBy, group: group)) { title in
                        try await addInline(title, group: group)
                    }
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(Color(.systemBackground))
                        .overlay(alignment: .bottom) { Divider() }
                } else {
                    Group {
                        if let group = groups.first(where: { "group." + $0.id == line.id }) {
                            groupLabel(group)
                        } else {
                            Text(line.title ?? "")
                        }
                    }
                    .font(.headline).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).background(Color(.secondarySystemBackground))
                }
            }
        }
    }

    private var columnSeparator: some View {
        Color(.separator).frame(width: 1 / max(displayScale, 1)).allowsHitTesting(false)
    }

    private func preferredWidth(_ key: String) -> CGFloat {
        let label = DatabaseSchema.label(key, fields: fields)
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let labelWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width * 1.08)
        let kind = fields.first { $0.key == key }?.kind
        let compact = kind == .number || kind == .checkbox || ["type", "done", "flag"].contains(key)
        let wide = key == "date" || kind == .date || kind == .select || kind == .multiSelect || kind == .url
        let minimum = valueWidth * (compact ? 0.76 : wide ? 1.3 : 1)
        return max(minimum, min(valueWidth * 2.2, labelWidth + valueWidth * 0.36))
    }

    private func columnHeading(_ key: String, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: DatabaseField.symbol(for: key, fields: fields)).font(.caption.weight(.semibold))
                .foregroundStyle(.secondary).accessibilityHidden(true)
            Text(DatabaseSchema.label(key, fields: fields))
                .font(.subheadline.weight(.semibold)).lineLimit(2)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: headerHeight, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("database.header." + key.lowercased())
    }

    private func listContent(_ groups: [DatabaseQuery.Group]) -> some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        itemRow(row)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                } header: { if !group.title.isEmpty { groupLabel(group) } }
            }
        }.listStyle(.plain)
        .accessibilityIdentifier("database.list")
    }
    private func board(_ groups: [DatabaseQuery.Group]) -> some View {
        GeometryReader { geometry in
            let columnWidth = DatabaseBoardLayout.columnWidth(available: geometry.size.width, columns: groups.count,
                                                             size: dynamicTypeSize)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .firstTextBaseline) {
                                groupLabel(group).font(.headline).accessibilityAddTraits(.isHeader)
                                Spacer(minLength: 6)
                                Text("\(group.rows.lazy.filter { !$0.isContext }.count)")
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            Divider()
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(group.rows) { row in
                                        boardRow(row, in: group.id, groups: groups)
                                        Divider().padding(.leading, 46)
                                    }
                                    DatabaseInlineAddRow(groupID: group.id, draft: entryDrafts.draft(field: view.groupBy, group: group.id)) { title in
                                        try await addInline(title, group: group.id)
                                    }
                                    .padding(.horizontal, 10)
                                }
                                .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
                            }
                            #if !os(visionOS)
                            .scrollDismissesKeyboard(.interactively)
                            #endif
                        }
                        .frame(width: columnWidth).frame(maxHeight: .infinity)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                        .dropDestination(for: String.self, isEnabled: view.groupBy != nil) { values, _ in
                            _ = move(values.first, to: group.id)
                        }
                        .accessibilityIdentifier("database.group.\(group.id.isEmpty ? "none" : group.id.lowercased())")
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $leadingColumn, anchor: .leading)
            .accessibilityIdentifier("database.columns")
        }
    }

    @ViewBuilder
    private func boardRow(_ row: DatabaseQuery.Row, in current: String, groups: [DatabaseQuery.Group]) -> some View {
        let id = row.id.uuidString
        let canMove = row.item.parentId == nil && view.groupBy != nil &&
            (view.groupBy != "done" || row.item.type == .task || (row.item.type == .event && row.item.completable))
        let destinations = canMove ? groups.filter { $0.id != current } : []
        let moves = destinations.map { group in
            let key = group.id
            return ItemActions.Action(id: "column." + (key.isEmpty ? "none" : key.lowercased()),
                                      title: group.title, symbol: "") {
                guard move(id, to: key) else {
                    failure = "This item couldn’t be moved to that column."
                    return
                }
                // Land on the destination, even when the old card was the
                // last in its column. Preserve each column's vertical scroll.
                withAnimation(reduceMotion ? nil : .snappy) { leadingColumn = key }
            }
        }
        // Swiping anywhere on the board pages between columns. Keep the
        // ordinary row menu available without installing its swipe actions.
        let card = itemRow(row)
            .modifier(ItemActionsModifier(item: row.item, store: store, onOpen: { openDocument(row.item) },
                onMove: { finishCellEdit(); onMove(row.item) }, onToggle: { toggleCompletion(row) }, columnMoves: moves))
        if canMove {
            card.draggable(id)
                .accessibilityActions {
                    ForEach(moves) { action in
                        Button("Move to \(action.title)", action: action.run)
                            .accessibilityIdentifier("database.move.\(id.lowercased()).\(action.id)")
                    }
                }
        } else { card }
    }

    private func itemRow(_ row: DatabaseQuery.Row) -> some View {
        let board = view.layout == "columns"
        return ItemRow(item: row.item, isOverdue: row.item.isOverdue(), store: store,
            onToggle: { toggleCompletion(row) },
            onMutationFailure: { failure = $0 },
            indent: min(row.depth, board ? 2 : 4),
            showSubItemIndicator: false,
            propertyLines: propertyLines(for: row.item),
            showCollapseControl: view.filters.isEmpty,
            isExpanded: !collapsed.contains(row.id),
            onToggleCollapse: { toggleChildren(row.id) },
            leadingPadding: board ? 10 : 0, trailingPadding: board ? 12 : 0,
            verticalPadding: board ? 12 : 5,
            onShowDetail: onOpen, onMoveItem: { finishCellEdit(); onMove(row.item) },
            enablesSwipeActions: !board, enablesHierarchySwipeActions: false)
            .opacity(row.isContext ? 0.65 : 1)
            .accessibilityIdentifier("database.item.\(row.id.uuidString.lowercased())")
    }

    private func readyToExport(_ displayed: [DatabaseQuery.Row]) -> Bool {
        let reordering = typing != nil
        finishCellEdit()
        // A field can still be holding a row in its previous position
        // while its live value no longer belongs to this filter.
        guard !reordering, lingering.isEmpty else { return false }
        let columns = keys
        for row in displayed where !row.isContext {
            for key in columns {
                if let value = valueDrafts.existingDraft(for: row.id.uuidString + key),
                   !value.readyForExport { return false }
            }
        }
        return true
    }

    private func finishCellEdit() {
        tableFocus.finish()
        typing = nil
    }

    private func openDocument(_ item: Item) {
        finishCellEdit()
        onOpen(store.item(item.id) ?? item)
    }

    private func toggleChildren(_ id: UUID) {
        if !collapsed.insert(id).inserted { collapsed.remove(id) }
    }

    @ViewBuilder private func groupLabel(_ group: DatabaseQuery.Group) -> some View {
        if let field = fields.first(where: { $0.key == view.groupBy }),
           !group.id.isEmpty, field.kind == .select || field.kind == .checkbox {
            HStack(spacing: 6) {
                DatabaseValueLabel(field: field, raw: group.id)
                if field.kind == .checkbox { Text(field.name) }
            }
            .textCase(nil)
        } else {
            Text(group.title.isEmpty ? list.name : group.title)
        }
    }

    private func propertyLines(for item: Item) -> [ItemRow.PropertyLine] {
        var visible = keys
        if let group = view.groupBy, !visible.contains(group),
           fields.contains(where: { $0.key == group && [.checkbox, .select].contains($0.kind) }) {
            visible.insert(group, at: 0)
        }
        return visible.compactMap { key in
            let field = fields.first { $0.key == key }
            let editable = field?.kind == .checkbox || field?.kind == .select || field?.kind == .multiSelect
            guard key != "title", key != view.groupBy || editable else { return nil }
            let raw = DatabaseSchema.raw(key, item: item, list: list, fields: fields)
            guard !raw.isEmpty || (editable && item.parentId == nil) else { return nil }
            return .init(id: key, label: DatabaseSchema.label(key, fields: fields),
                         value: display(key, item: item), overdue: key == "date" && item.isOverdue(),
                         field: field, raw: raw)
        }
    }

    @ViewBuilder private func cell(_ row: DatabaseQuery.Row, key: String) -> some View {
        if key == "title" {
            ItemTitleAction(item: row.item, store: store, open: openDocument) { tap in
                HStack(spacing: 8) {
                    ItemRowLeadingControl(item: row.item, onToggle: { toggleCompletion(row) }, onShowDetail: { openDocument(row.item) },
                        onEditEventTime: { finishCellEdit(); editing = Cell(itemID: row.id, key: "date") })
                    Button(action: tap) {
                        Text(row.item.title.isEmpty ? "Untitled" : row.item.title).lineLimit(2).fixedSize(horizontal: false, vertical: true).foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("database.open.\(row.id.uuidString.lowercased())")
                    if parents.contains(row.id) && view.filters.isEmpty {
                        Button {
                            toggleChildren(row.id)
                        } label: { Image(systemName: collapsed.contains(row.id) ? "chevron.right" : "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 28, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(collapsed.contains(row.id) ? "Expand subitems" : "Collapse subitems")
                        .accessibilityIdentifier("database.expand.\(row.id.uuidString.lowercased())")
                    }
                }.padding(.leading, 4 + CGFloat(min(row.depth, 4)) * 8)
            }
            .id(row.id)
            .padding(.horizontal, 8)
        } else if let field = fields.first(where: { $0.key == key }) {
            DatabasePropertyValue(field: field, value: DatabaseSchema.property(field, in: row.item)?.value ?? "",
                identifier: "database.cell." + row.id.uuidString.lowercased() + "." + key,
                draft: valueDrafts.draft(for: row.id.uuidString + key, value: DatabaseSchema.property(field, in: row.item)?.value ?? ""),
                onSave: { raw in try await store.updateDatabaseValue(raw, field: field, itemID: row.id) },
                onEdit: { raw in store.applyDatabaseValueSync(raw, field: field, itemID: row.id) },
                onSaveDefinition: { updated in
                    guard let current = store.lists.first(where: { $0.id == list.id }) else { throw DatabaseValueError.invalidValue }
                    var definitions = store.databaseFields(in: current)
                    if let index = definitions.firstIndex(where: { $0.id == updated.id }) { definitions[index] = updated }
                    try await store.saveDatabaseFields(definitions, in: list.id)
                }, onBeginEditing: {
                    if field.kind == .text || field.kind == .number || field.kind == .url {
                        columnFocus = DatabaseColumnFocus(key: key)
                        if view.filters.contains(where: { $0.field == key }) || view.sorts.contains(where: { $0.field == key }) {
                            typing = (row.id, field, DatabaseSchema.property(field, in: row.item)?.value ?? "")
                        }
                    }
                }, onEndEditing: {
                    if typing?.id == row.id && typing?.field.id == field.id { typing = nil }
                })
                .padding(.horizontal, 12)
                .disabled(row.item.hasCustomPropertyStorageConflict)
        } else if key == "flag" || key == "done" {
            Button {
                if key == "done" { toggleCompletion(row); return }
                Task {
                    do {
                        if let latest = store.item(row.id) { var updated = latest; updated.flagged.toggle(); try await store.update(updated) }
                    } catch { failure = error.localizedDescription }
                }
            } label: {
                Image(systemName: key == "flag" ? (row.item.flagged ? "flag.fill" : "flag") : (row.item.isComplete ? "checkmark.square.fill" : "square"))
                    .foregroundStyle(key == "flag" && row.item.flagged ? Color.orange : Color.secondary)
                    .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.buttonStyle(.plain).disabled(key == "done" && !(row.item.type == .task || (row.item.type == .event && row.item.completable)))
                .accessibilityLabel(key == "flag" ? "Flag" : "Completion")
                .accessibilityIdentifier("database.cell." + row.id.uuidString.lowercased() + "." + key)
        } else {
            Button { finishCellEdit(); editing = Cell(itemID: row.id, key: key) } label: {
                Text(display(key, item: row.item)).lineLimit(2)
                    .foregroundStyle(key == "date" && row.item.isOverdue() ? Color.red : Color.secondary)
                    .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("database.cell.\(row.id.uuidString.lowercased()).\(key)")
        }
    }
    private func toggleCompletion(_ row: DatabaseQuery.Row) {
        let token = UUID()
        if !row.item.isComplete { lingering[row.id] = token }
        else { lingering.removeValue(forKey: row.id) }
        Task {
            do {
                try await store.toggleDone(row.id)
                try? await Task.sleep(for: .seconds(1.5))
            } catch { failure = error.localizedDescription }
            if lingering[row.id] == token { lingering.removeValue(forKey: row.id) }
        }
    }

    private func display(_ key: String, item: Item) -> String {
        let raw = DatabaseSchema.raw(key, item: item, list: list, fields: fields)
        if raw.isEmpty { return "—" }
        if let field = fields.first(where: { $0.key == key }) { return field.displayValue(raw) }
        if key == "date", let due = item.due { return DatabaseDateText.friendly(item: item, due: due) }
        if key == "done" || key == "flag" { return raw == "true" ? "Yes" : "No" }
        if key == "section" || key == "tags" { return raw }
        return raw.capitalized
    }
    @ViewBuilder private func cellEditor(_ cell: Cell) -> some View {
        if let item = store.item(cell.itemID), let field = fields.first(where: { $0.key == cell.key }) {
            DatabaseValueEditor(field: field, raw: DatabaseSchema.property(field, in: item)?.value ?? "") { raw in
                guard var latest = store.item(cell.itemID), latest.deletedAt == nil,
                      DatabaseSchema.set(raw, field: field, in: &latest) else { throw DatabaseValueError.invalidValue }
                try await store.update(latest)
            }
        } else if let item = store.item(cell.itemID), cell.key == "date" {
            InlineDateTimePopover(item: item, store: store)
        } else if let item = store.item(cell.itemID) {
            DatabaseBuiltinEditor(store: store, item: item, key: cell.key, onOpen: onOpen)
        }
    }
    /// Reminders-style quick entry: the typed title becomes an item that
    /// already belongs to the group it was typed under.
    private func addInline(_ title: String, group: String) async throws {
        let item = DatabaseInlineEntry.makeItem(title: title, defaultType: newItemType, group: group,
                                                view: view, list: list, fields: fields, items: store.items)
        try await store.add(item)
        let hidden = (!showCompleted && item.isComplete) || !DatabaseQuery.matches(item, view: view, list: list, fields: fields)
        outsideViewID = hidden ? item.id : nil
    }

    private func move(_ rawID: String?, to group: String) -> Bool {
        guard let rawID, let id = UUID(uuidString: rawID), let item = store.item(id), item.listId == list.id,
              item.deletedAt == nil, item.parentId == nil,
              let groupBy = view.groupBy else { return false }
        if groupBy == "section" {
            return store.applyMoveSync(itemId: id, toListId: list.id, parentId: nil, sectionOverride: .some(group.isEmpty ? nil : group))
        }
        var updated = item
        if groupBy == "type", let type = Item.ItemType(rawValue: group) {
            ItemTypeTransition.apply(type, to: &updated); return store.applyUpdateSync(updated)
        }
        if groupBy == "priority", let priority = Item.Priority(rawValue: group) {
            updated.priority = priority; return store.applyUpdateSync(updated)
        }
        if groupBy == "flag" { updated.flagged = group == "true"; return store.applyUpdateSync(updated) }
        if groupBy == "done", !group.isEmpty {
            guard item.type == .task || (item.type == .event && item.completable) else { return false }
            if item.isComplete != (group == "true") {
                Task { do { try await store.toggleDone(id) } catch { failure = error.localizedDescription } }
            }
            return true
        }
        guard let field = fields.first(where: { $0.key == groupBy }), field.supportsGrouping(in: view) else { return false }
        var latest = item
        guard DatabaseSchema.set(group, field: field, in: &latest) else { return false }
        return store.applyUpdateSync(latest)
    }
}

private struct DatabaseBuiltinEditor: View {
    let store: ItemStore
    let item: Item
    let key: String
    let onOpen: (Item) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var tags: [String]
    init(store: ItemStore, item: Item, key: String, onOpen: @escaping (Item) -> Void) {
        self.store = store; self.item = item; self.key = key; self.onOpen = onOpen
        _tags = State(initialValue: item.tags)
    }
    var body: some View {
        NavigationStack {
            Form {
                if key == "tags" {
                    TagInputView(tags: $tags).accessibilityIdentifier("database.builtin.tags")
                    Button("Save Tags") { update { $0.tags = tags } }.accessibilityIdentifier("database.builtin.tags.save")
                } else if key == "section", item.parentId == nil {
                    Button("No Section") { moveToSection(nil) }.accessibilityIdentifier("database.builtin.section.none")
                    ForEach(store.lists.first(where: { $0.id == item.listId })?.sections ?? []) { section in
                        Button(section.name) { moveToSection(section.id.uuidString) }
                            .accessibilityIdentifier("database.builtin.section.\(section.id.uuidString.lowercased())")
                    }
                } else if key == "type" {
                    ForEach(Item.ItemType.compactMenuOrder, id: \.self) { type in
                        Button(type.documentDisplayName) { update { ItemTypeTransition.apply(type, to: &$0) } }
                            .accessibilityIdentifier("database.builtin.type.\(type.rawValue)")
                    }
                } else if key == "done" || key == "flag" {
                    Button(key == "done" ? "Toggle Completion" : "Toggle Flag") {
                        if key == "flag" { update { $0.flagged.toggle() } }
                        else { Task { do { try await store.toggleDone(item.id); dismiss() } catch { self.error = error.localizedDescription } } }
                    }.accessibilityIdentifier("database.builtin.toggle")
                } else if key == "priority" {
                    ForEach(Item.Priority.allCases, id: \.self) { priority in
                        Button(priority.displayName) { update { $0.priority = priority } }
                            .accessibilityIdentifier("database.builtin.priority.\(priority.rawValue)")
                    }
                } else {
                    Button("Edit in Document") { dismiss(); onOpen(store.item(item.id) ?? item) }
                        .accessibilityIdentifier("database.builtin.document")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(key.capitalized).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).accessibilityIdentifier("database.builtin.cancel")
            } }
        }
    }
    private func moveToSection(_ section: String?) {
        if store.applyMoveSync(itemId: item.id, toListId: item.listId, parentId: nil, sectionOverride: .some(section)) { dismiss() }
    }
    private func update(_ transform: (inout Item) -> Void) {
        guard var latest = store.item(item.id), latest.deletedAt == nil else { return }
        transform(&latest)
        let updated = latest
        Task { do { try await store.update(updated); dismiss() } catch { self.error = error.localizedDescription } }
    }
}

/// Reminders-style date wording for table cells: "Today", "Tomorrow",
/// "Yesterday", a weekday within the coming/past week, otherwise a short
/// date — plus the (start) time when the item has one.
enum DatabaseDateText {
    static func friendly(item: Item, due: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let day = dayText(due, now: now, calendar: calendar)
        guard !item.dueAllDay else { return day }
        // Start time only: a range doesn't fit a table column.
        return "\(day), \(due.formatted(date: .omitted, time: .shortened))"
    }

    static func dayText(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case -6...6: return date.formatted(.dateTime.weekday(.abbreviated))
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return sameYear ? date.formatted(.dateTime.day().month(.abbreviated))
                            : date.formatted(.dateTime.day().month(.abbreviated).year())
        }
    }
}
