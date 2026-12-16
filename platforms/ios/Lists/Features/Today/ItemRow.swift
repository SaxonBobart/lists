import SwiftUI

enum ItemRowMetrics {
    static let glyphWidth: CGFloat = 28
    static let hitWidth: CGFloat = 44
    static let hitInset: CGFloat = -8
}

extension VerticalAlignment {
    /// Anchors the row's checkbox to the title's vertical center, even when
    /// body / meta / tag content stacks below the title.
    enum ItemTitleCenterID: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            context[VerticalAlignment.center]
        }
    }
    static let itemTitleCenter = VerticalAlignment(ItemTitleCenterID.self)
}

/// One row in a list of items. See design `ListRow` in screens-mobile.jsx.
struct ItemRow: View {
    let item: Item
    let isOverdue: Bool
    let store: ItemStore
    let onToggle: () -> Void
    /// Reports persistence failures for row-owned actions such as Flag and
    /// Delete. Screen hosts route this through the shared item error alert.
    var onMutationFailure: (String) -> Void = { _ in }
    var indent: Int = 0
    /// The id of the row immediately above this one in the visible flat
    /// sequence, when that row is in the same list as `item`. Used to scope
    /// the leading-swipe Indent action — `nil` means no valid parent above
    /// and the Indent action is hidden.
    var previousSiblingId: UUID? = nil
    /// The `parentId` of the previous row, when present. When that row is
    /// itself a sub-item, indenting this row makes it a sibling at the same
    /// level (parent = previous row's parent) instead of diving one deeper.
    var previousSiblingParentId: UUID? = nil
    /// When true (the default), shows a small "has sub-items" glyph on
    /// parent rows. ListDetailView passes `false` because it renders the
    /// children inline directly beneath the parent — the indicator is for
    /// flat / date-grouped views where children might not be in the same
    /// frame as the parent.
    var showSubItemIndicator: Bool = true
    /// When false, the row shows only its title + leading control + collapse
    /// chevron without metadata. Move-destination rows use
    /// this so pick targets stay compact; rich metadata would crowd and, at
    /// deep indent, collapse into a one-character-per-line sliver.
    var showMetadata: Bool = true
    var noteSort: ListViewPreferences.SortMode? = nil
    var noteQuery = ""
    var todayListName: String?
    /// A saved list or board can choose the values underneath a title.
    /// Ordinary rows continue to show the system metadata.
    struct PropertyLine: Identifiable {
        let id: String
        let label: String
        let value: String
        var overdue = false
        var field: DatabaseField?
        var raw: String = ""
    }
    var propertyLines: [PropertyLine]? = nil
    var supplementalProperties: [PropertyLine] = []
    /// When the parent view is in multi-select mode, the row swaps
    /// its tap gesture from "open detail" to "toggle selection" and shows
    /// a trailing selection circle. Drag handles are supplied by SwiftUI
    /// via the `.editMode` environment value the parent sets.
    var inSelectMode: Bool = false
    var isSelected: Bool = false
    var onSelectToggle: () -> Void = {}
    /// When true, rows that have sub-items show a tappable trailing chevron
    /// that collapses/expands their children. Off by default; only the
    /// hierarchical list-detail view wires this up.
    var showCollapseControl: Bool = false
    /// Whether this item's sub-items are currently shown. Drives the chevron
    /// rotation. Ignored unless `showCollapseControl` is true.
    var isExpanded: Bool = true
    var onToggleCollapse: () -> Void = {}
    var leadingPadding: CGFloat = ListsDensity.rowPadX
    var trailingPadding: CGFloat = ListsDensity.rowPadX
    var verticalPadding: CGFloat = ListsDensity.rowPadY
    var minimumHeight: CGFloat?
    /// Parent-owned detail routing. Real app screens provide this so a detail
    /// surface can start shared move mode after dismissing itself. When nil
    /// (previews or isolated row usage), the row falls back to its own sheet.
    var onShowDetail: ((Item) -> Void)? = nil
    var onMoveItem: (() -> Void)? = nil
    /// List and tag hosts provide the full inline editor.
    var onBeginInlineEdit: ((UUID) -> Void)? = nil
    /// When set, the row is a read-only pick target: the whole row taps to
    /// `onPick(item)`, and the leading control's own taps plus the swipe
    /// actions are neutralized. `nil` = a normal interactive row.
    var onPick: ((Item) -> Void)? = nil
    /// UIKit collection-view hosts provide their own swipe actions. Plain
    /// SwiftUI hosts keep the row's native SwiftUI swipe actions enabled.
    var enablesSwipeActions: Bool = true
    /// Only user-list rows should mutate hierarchy from a leading swipe.
    /// Query surfaces such as Search and Tags keep trailing actions only.
    var enablesHierarchySwipeActions: Bool = true
    /// Query surfaces use this while item move mode is active. The shelf is
    /// still visible, but rows stop opening, toggling, or showing actions until
    /// the user chooses a real destination list or cancels the move.
    var isReadOnly: Bool = false

    @State private var isShowingDetail = false
    /// Drives the event time-editor sheet opened by tapping a (non-completable)
    /// event's calendar glyph.
    @State private var isEditingTime = false

    /// Opens the detail surface — via the parent-owned sheet when wired, else
    /// the row's internal sheet.
    private func showDetail() {
        guard !isReadOnly else { return }
        if let onShowDetail {
            onShowDetail(item)
        } else {
            isShowingDetail = true
        }
    }

    var body: some View {
        if let onPick {
            // Pick mode: the whole row is one tap-to-select target. The leading
            // control's own taps (toggle / open-note / open-time ) are
            // hit-disabled and swipe actions suppressed, so the row reads like
            // the real list but only ever selects.
            Button { onPick(item) } label: { rowStack }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).pick")
        } else {
            normalRow
        }
    }

    @ViewBuilder
    private var normalRow: some View {
        rowWithItemMenu
            .fullScreenCover(isPresented: $isShowingDetail) {

                    ItemDetailSheet(item: item, store: store)

            }
            .sheet(isPresented: $isEditingTime) {
                InlineDateTimePopover(item: item, store: store)
            }
    }

    @ViewBuilder
    private var rowWithItemMenu: some View {
        if enablesSwipeActions && !isReadOnly && !inSelectMode {
            rowWithOptionalSwipeActions.modifier(ItemActionsModifier(item: item, store: store, onOpen: showDetail, onMove: onMoveItem, onToggle: onToggle))
        } else { rowWithOptionalSwipeActions }
    }

    @ViewBuilder
    private var rowWithOptionalSwipeActions: some View {
        if enablesSwipeActions && !isReadOnly {
            rowStack
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        Task {
                            do {
                                try await store.softDelete(item.id)
                            } catch {
                                onMutationFailure(error.localizedDescription)
                            }
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                    .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).swipe.delete")

                    Button {
                        Task {
                            do {
                                try await store.toggleFlagged(item.id)
                            } catch {
                                onMutationFailure(error.localizedDescription)
                            }
                        }
                    } label: {
                        Label(item.flagged ? "Unflag" : "Flag",
                              systemImage: item.flagged ? "flag.slash" : "flag")
                    }
                    .tint(.orange)
                    .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).swipe.flag")

                    Button {
                        showDetail()
                    } label: {
                        Label("Open",
                              systemImage: "text.document")
                    }
                    .tint(.gray)
                    .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).swipe.details")
                }
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    if enablesHierarchySwipeActions, item.parentId != nil {
                        Button {
                            Task {
                                await MainActor.run {
                                    store.applyMoveSync(itemId: item.id, toListId: item.listId, parentId: nil)
                                }
                            }
                        } label: {
                            Label("Outdent", systemImage: "decrease.indent")
                        }
                        .tint(ListsTokens.accent)
                        .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).swipe.outdent")
                    } else if enablesHierarchySwipeActions, let prevId = previousSiblingId {
                        Button {
                            Task {
                                await MainActor.run {
                                    // When the previous row is itself a sub-item, become
                                    // its sibling at the same indent level rather than a
                                    // child of it (one indent makes it a child of the
                                    // previous row's parent; a second indent then nests
                                    // further if the user wants).
                                    store.applyMoveSync(
                                        itemId: item.id,
                                        toListId: item.listId,
                                        parentId: previousSiblingParentId ?? prevId
                                    )
                                }
                            }
                        } label: {
                            Label("Indent", systemImage: "increase.indent")
                        }
                        .tint(ListsTokens.accent)
                        .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).swipe.indent")
                    }
                }
        } else {
            rowStack
        }
    }

    /// The row's visual content — leading control + label + trailing glyphs.
    /// In pick mode the leading control is hit-disabled and the label is not its
    /// own button, so the enclosing pick Button owns every tap.
    private var rowStack: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .itemTitleCenter,
                   spacing: ListsSpacing.s3) {
                ItemRowLeadingControl(
                    item: item,
                    onToggle: onToggle,
                    onShowDetail: showDetail,
                    onEditEventTime: { isEditingTime = true }
                )
                    .allowsHitTesting(onPick == nil && !isReadOnly)
                    .accessibilityHidden(onPick != nil)
                    .alignmentGuide(.itemTitleCenter) { d in d[VerticalAlignment.center] }

                VStack(alignment: .leading, spacing: 3) {
                    if onPick == nil {
                        if isReadOnly {
                            rowContent
                                .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString)")
                        } else {
                            ItemTitleAction(
                                item: item, store: store,
                                open: { live in
                                    if let onShowDetail { onShowDetail(live) } else { showDetail() }
                                },
                                beginEditing: onBeginInlineEdit,
                                select: inSelectMode ? onSelectToggle : nil
                            ) { tap in
                                Button(action: tap) {
                                    rowContent
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString)")
                            }
                            .id(item.id)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        rowContent
                    }
                    if showMetadata {
                        ForEach(propertyLines ?? supplementalProperties) { property in
                            propertyControl(property)
                        }
                    }
                }

                if inSelectMode {
                    Button(action: onSelectToggle) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(isSelected ? ListsTokens.accent : ListsTokens.Foreground.tertiary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .alignmentGuide(.itemTitleCenter) { d in d[VerticalAlignment.center] }
                    .accessibilityLabel(isSelected ? "Selected" : "Not selected")
                    .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).select")
                }
            }

        }
        .padding(.vertical, verticalPadding)
        .padding(.leading, leadingPadding
                 + CGFloat(min(indent, ListsNesting.maxDisplayDepth)) * ListsNesting.indentStep)
        .padding(.trailing, trailingPadding)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func highlightedText(_ text: String) -> Text {
        guard let range = NotesOverview.match(noteQuery, in: text) else { return Text(text) }
        var value = AttributedString(text)
        if let match = Range(range, in: value) {
            value[match].inlinePresentationIntent = .stronglyEmphasized
            value[match].foregroundColor = .primary
        }
        return Text(value)
    }

    @ViewBuilder private var noteOrigin: some View {
        if let list = store.lists.first(where: { $0.id == item.listId }) {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .accessibilityHidden(true)
                Text(list.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("·").accessibilityHidden(true)
                let stamp = noteSort == .created ? item.createdAt : item.modifiedAt
                let fullDate = stamp.formatted(date: .abbreviated, time: .shortened)
                Text(Calendar.current.isDateInToday(stamp) || (noteSort != .alphabetical && Calendar.current.isDateInYesterday(stamp))
                     ? stamp.formatted(date: .omitted, time: .shortened)
                     : stamp.formatted(date: .abbreviated, time: .omitted))
                    .lineLimit(1)
                    .accessibilityLabel(noteSort == .created ? Text("Added \(fullDate)") : Text("Edited \(fullDate)"))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func propertyLabel(_ property: PropertyLine) -> some View {
        HStack(spacing: 8) {
            Text(property.label).foregroundStyle(.secondary)
            if let field = property.field, [.checkbox, .select, .multiSelect].contains(field.kind) {
                DatabaseValueLabel(field: field, raw: property.raw, compact: true)
            } else if property.id == "done" || property.id == "flag" {
                let active = property.raw == "true"
                Image(systemName: property.id == "flag" ? (active ? "flag.fill" : "flag")
                      : (active ? "checkmark.square.fill" : "square"))
                    .foregroundStyle(active ? Color.primary : Color.secondary)
                    .accessibilityLabel(property.value)
            } else {
                Text(property.value)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(property.overdue ? Color.red : .primary)
            }
        }
        .font(.subheadline)
        .lineLimit(2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func propertyControl(_ property: PropertyLine) -> some View {
        let id = "item.property." + item.id.uuidString.lowercased() + "." + property.id.lowercased()
        if let field = property.field, !isReadOnly, !inSelectMode, onPick == nil,
           !item.hasCustomPropertyStorageConflict, [.checkbox, .select, .multiSelect].contains(field.kind) {
            let label = propertyLabel(property).frame(minHeight: 30).contentShape(Rectangle())
            if field.kind == .checkbox {
                Button { writeProperty(property.raw == "true" ? "false" : "true", field: field) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(id)
            } else {
                Menu {
                    ForEach(field.options) { option in
                        if field.kind == .multiSelect {
                            Toggle(option.name, isOn: multiSelection(field, option: option.id))
                                .menuActionDismissBehavior(.disabled)
                                .accessibilityIdentifier(id + "." + option.id.uuidString.lowercased())
                        } else {
                            Button {
                                writeProperty(option.id.uuidString, field: field)
                            } label: {
                                if UUID(uuidString: property.raw) == option.id {
                                    Label(option.name, systemImage: "checkmark")
                                } else {
                                    Text(option.name)
                                }
                            }.accessibilityIdentifier(id + "." + option.id.uuidString.lowercased())
                        }
                    }
                    Button("Clear", systemImage: "xmark") { writeProperty("", field: field) }
                        .accessibilityIdentifier(id + ".clear")
                } label: {
                    ViewThatFits(in: .horizontal) {
                        label.fixedSize()
                        label
                    }
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .accessibilityIdentifier(id)
            }
        } else {
            propertyLabel(property)
        }
    }

    private func multiSelection(_ field: DatabaseField, option: UUID) -> Binding<Bool> {
        // Re-read the live selection for every tap while the menu stays open.
        func selectedIDs() -> [UUID]? {
            let raw = DatabaseSchema.property(field, in: store.item(item.id) ?? item)?.value ?? ""
            if raw.isEmpty { return [] }
            guard case .multiSelect(let ids) = DatabaseSchema.decode(raw, field: field) else { return nil }
            return ids
        }
        return Binding(get: { selectedIDs()?.contains(option) == true }) { selected in
            guard var ids = selectedIDs() else { return }
            if selected {
                if !ids.contains(option) { ids.append(option) }
            } else {
                ids.removeAll { $0 == option }
            }
            guard let data = try? JSONEncoder().encode(ids) else { return }
            writeProperty(ids.isEmpty ? "" : String(decoding: data, as: UTF8.self), field: field)
        }
    }

    private func writeProperty(_ raw: String, field: DatabaseField) {
        if !store.applyDatabaseValueSync(raw, field: field, itemID: item.id) {
            onMutationFailure("Couldn’t update " + field.name + ".")
        }
    }

    private var rowContent: some View {
        let references = MarkdownMediaReference.distinctReferences(in: item.body)
        let showsAttachments = onPick == nil && !isReadOnly && !inSelectMode && !references.isEmpty
        return HStack(alignment: .itemTitleCenter, spacing: ListsSpacing.s3) {
            HStack(alignment: .itemTitleCenter, spacing: ListsSpacing.s3) {
                VStack(alignment: .leading, spacing: 4) {
                    decoratedTitle
                        .font(ListsTypography.body)
                        .lineLimit(showMetadata ? 2 : 1)
                        .alignmentGuide(.itemTitleCenter) { d in d[VerticalAlignment.center] }

                    if showMetadata {
                        if propertyLines == nil {
                            ItemMetaLine(item: item, isOverdue: isOverdue, todayListName: todayListName)
                        }
                        if noteSort != nil { noteOrigin }
                    }
                }
                // Fill the row's width (up to the trailing glyphs) so the title
                // wraps across the full width instead of truncating at its ideal
                // one-line width, even on narrow screens.
                // Replaces a greedy `Spacer`, which had sized the text block
                // to the title's natural width and squeezed everything narrow.
                .frame(maxWidth: .infinity, alignment: .leading)

                if showSubItemIndicator, hasSubItems {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ListsTokens.Foreground.tertiary)
                        .alignmentGuide(.itemTitleCenter) { d in d[VerticalAlignment.center] }
                        .accessibilityHidden(true)
                }

            }
            // Reserve horizontal room while the overlay keeps the 28-point
            // paperclip hit area from adding height above a note's title.
            .padding(.trailing, showsAttachments ? 28 + ListsSpacing.s3 : 0)
            .overlay(alignment: Alignment(horizontal: .trailing, vertical: .itemTitleCenter)) {
                if showsAttachments {
                    ItemAttachmentDisclosure(references: references, itemID: item.id, store: store, compact: true)
                        .alignmentGuide(.itemTitleCenter) { $0[VerticalAlignment.center] }
                }
            }

            // The collapse control retains its existing trailing slot.
            if showCollapseControl, hasSubItems {
                Button(action: onToggleCollapse) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 28, height: 28, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .alignmentGuide(.itemTitleCenter) { d in d[VerticalAlignment.center] }
                .accessibilityLabel(isExpanded ? "Collapse sub-items" : "Expand sub-items")
                .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).collapse")
            }
        }
    }

    /// Plain row title. Priority lives in the metadata/fact strip so the title
    /// text stays stable across list, smart-list, search, and picker surfaces.
    private var decoratedTitle: Text {
        let completed = liveItem.isComplete
        let titleColor: Color = completed
            ? ListsTokens.Foreground.secondary
            : ListsTokens.Foreground.primary
        return highlightedText(item.title).foregroundStyle(titleColor)
    }

    /// True when this item has any non-deleted children — used to render
    /// the small "has sub-items" indicator on the trailing edge of the row.
    private var hasSubItems: Bool {
        store.items.contains { $0.parentId == item.id && $0.deletedAt == nil }
    }

    /// The live item resolved from the observed store, falling back to the
    /// captured snapshot. The collection-view cell only re-reads `item` when
    /// the row appears/disappears, so completion styling reads live state.
    private var liveItem: Item {
        store.item(item.id) ?? item
    }

}
