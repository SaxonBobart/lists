import SwiftUI
import UniformTypeIdentifiers

/// Single user-list view. Items are grouped by section when sections exist,
/// otherwise flat. The body is a UIKit collection/list bridge so rows can
/// support inline editing, reorder, hierarchy, swipe actions, and drag targets.
///
/// Top-trailing toolbar exposes a `•••` overflow menu with:
/// - Sort By (Manual / Due Date / Title / Date Added / Priority)
/// - Show Completed toggle
/// - Edit List → ListEditSheet
/// - Delete List → confirm → softDeleteList + pop nav
///
/// FloatingAddButton at bottom-right: tap → inline item, drag → positioned
/// inline item, long-press → Quick Capture for this list.
struct ListDetailView: View {
    let store: ItemStore
    /// The list value the navigation was created with — used only as a
    /// stable seed for the `listId` lookup and as a fallback if the list
    /// later vanishes from the store. **Never read inside the view body**;
    /// always go through the computed `list` accessor so SwiftUI re-reads
    /// the current value out of the observable store on every render.
    private let initialList: ItemList
    /// Shared global UI prefs (owned by the Sidebar). Read here for the
    /// default item type; passed down to sub-lists so the
    /// choice is consistent at every depth.
    let autoListPrefs: AutoListPreferences
    let calendarPreferences: CalendarPreferences
    let moveSession: ItemMoveSession
    let documentLinkSession: DocumentLinkSession

    init(
        store: ItemStore,
        list: ItemList,
        autoListPrefs: AutoListPreferences,
        calendarPreferences: CalendarPreferences,
        moveSession: ItemMoveSession = ItemMoveSession(),
        documentLinkSession: DocumentLinkSession = DocumentLinkSession(),
        openingView: DocumentListDestination? = nil
    ) {
        self.store = store
        self.initialList = list
        self.autoListPrefs = autoListPrefs
        self.calendarPreferences = calendarPreferences
        self.moveSession = moveSession
        self.documentLinkSession = documentLinkSession
        _openingView = State(initialValue: openingView)
    }

    // Following a saved view from a document is a temporary selection. A
    // deliberate tab or layout change resumes the usual list preference.
    @State private var openingView: DocumentListDestination?
    @State private var showingDatabaseManager = false
    /// A saved view being created or edited from the view tabs.
    @State private var editingSavedView: DatabaseView?
    @State private var showingFileImporter = false
    @State private var isImportingFiles = false
    @State private var filePreview: ManagedFilePreview?

    /// Always read the freshest value out of the store. This keeps section
    /// renames, reorders, additions, and other mutations reflecting in
    /// real time — without this, the view would snapshot at navigation
    /// time and edits would only appear after leaving + re-entering.
    private var list: ItemList {
        store.lists.first(where: { $0.id == initialList.id }) ?? initialList
    }

    private func openManagedFile(_ file: StandaloneFile) {
        Task {
            do { filePreview = ManagedFilePreview(url: try await store.standaloneFileURL(file), title: file.fileName) }
            catch { rowMutationError = "\(file.fileName): \(error.localizedDescription)" }
        }
    }

    @State private var captureTarget: CaptureTarget?
    @State private var fabIsInteracting = false
    /// Bridge to the collection-view coordinator for FAB-drag inline create.
    @State private var cvBridge = ListDetailBridge()
    @State private var prefs = ListViewPreferences()
    @State private var showingEdit = false
    @State private var showingDeleteConfirm = false
    @State private var showingNewSubList = false
    @State private var showingEditSections = false
    @State private var pendingDeleteSectionId: UUID?
    @State private var pendingDeleteSectionName: String = ""
    @State private var pendingDeleteSectionCount: Int = 0
    /// Item presented from row taps or swipe actions. The parent owns the
    /// detail route so a move started from detail can dismiss and continue in
    /// the shared bottom shelf.
    @State private var detailItem: Item?
    /// Pending sub-list navigation. Set by tapping a sub-list row in the
    /// collection view; presented via `navigationDestination(item:)` so we
    /// can route the tap manually (no NavigationLink in the cell) and keep
    /// the chevron aligned with the Sub-Lists header.
    @State private var navigatingSubList: ItemList?
    @Environment(\.listHierarchyRevealSession) private var hierarchyReveal
    /// Multi-select mode — shows a trailing selection circle and the
    /// system drag handles on every row, swaps the row tap from "open
    /// detail" to "toggle selection", and replaces the `•••` toolbar with
    /// a Done button.
    @State private var inSelectMode = false
    @State private var selection: Set<UUID> = []
    /// Id of the row being edited inline (title + notes in place). Set by
    /// tapping a row's text; cleared when inline editing ends.
    @State private var editingItemId: UUID?
    /// Section key whose header is being renamed inline. Set by "New Section"
    /// (so you name it in place); cleared when the rename finishes.
    @State private var localListViewID = UUID()
    @State private var phoneSelection: UUID?
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var viewList: ItemList { phone ? list.includingListView(id: localListViewID) : list }

    @State private var editingSectionKey: String?
    /// IDs of just-completed items kept visible during the linger window so
    /// the row can fade out instead of vanishing instantly. Cleared when the
    /// linger Task wakes up after ~1.5s, or immediately if the item is
    /// un-completed.
    @State private var lingeringIds: Set<UUID> = []
    @State private var rowMutationError: String?
    @Environment(\.dismiss) private var dismiss

    // Only the collection view participates in UIKit's collapsing title.
    // Keep the title with the tabs on surfaces that own their own scrolling.
    private var usesViewHeader: Bool {
        phone && editingItemId == nil && (showsSavedViewTabs || effectiveViewMode != .list || selectedDatabaseView != nil)
    }

    var body: some View {
        calendarScopedContent
            .safeAreaInset(edge: .top, spacing: 0) {
                if !embedsCalendarHeader && (effectiveViewMode != .list || selectedDatabaseView != nil) { viewHeader }
            }
            .modifier(CalendarMenuScope())
    }

    // The year grid scrolls to an anchored year and can draw through a
    // safe-area inset. Give the planner its own viewport below the tabs.
    private var embedsCalendarHeader: Bool {
        phone && effectiveViewMode == .calendar &&
            (selectedDatabaseView?.calendarDate == nil || calendarDateField != nil)
    }

    private var viewHeader: some View {
        // The ordinary UIKit list hosts the tabs as its first row.
        // Named List views use the database's own SwiftUI surface.
        VStack(alignment: .leading, spacing: 0) {
            if usesViewHeader {
                Text(list.name)
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color(uiColor: NavigationTitleColor.adaptive(UIColor(ListsTokens.listColor(list.color)), large: true)))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            }
            if showsSavedViewTabs { savedViewTabs }
        }
    }

    private func expandLargeTitle(attempt: Int) {
        guard let collection = cvBridge.coordinator?.collectionView, collection.window != nil else {
            if attempt < 5 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { expandLargeTitle(attempt: attempt + 1) } }
            return
        }
        var responder: UIResponder? = collection
        while let next = responder, !(next is UINavigationController) { responder = next.next }
        guard let bar = (responder as? UINavigationController)?.navigationBar else { return }
        // A collapsed bar only re-expands when its scroll view is pulled past
        // the top, so overshoot by the large-title height and let UIKit settle.
        let collapsedHeight = bar.frame.height
        bar.sizeToFit()
        collection.layoutIfNeeded()
        let overshoot = max(0, 96 - collapsedHeight) + 52
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top - overshoot), animated: false)
        collection.layoutIfNeeded()
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
    }

    private func revealHierarchy() {
        cvBridge.coordinator?.collectionView?.endEditing(true)
        guard let hierarchyReveal else { return }
        if hierarchyReveal.isRevealed && hierarchyReveal.ownerID == list.id { hierarchyReveal.close() }
        else { hierarchyReveal.reveal(list: list) { navigatingSubList = $0 } }
    }

    private var calendarScopedContent: some View {
        ZStack(alignment: .bottomTrailing) {
                Color(.systemBackground).ignoresSafeArea()

                if !isDestinationModeActive && (selectedDatabaseView != nil || effectiveViewMode == .table), effectiveViewMode != .calendar {
                    DatabaseItemsView(store: store, list: list, view: databaseView,
                        onOpen: openOrLink, onMove: beginMove,
                        onAdd: { captureTarget = CaptureTarget(listId: list.id, section: nil) },
                        showCompleted: prefs.showCompleted(for: list.id),
                        showPastEvents: prefs.showPastEvents(for: list.id),
                        fallbackOrder: listSortOrder,
                        newItemType: effectiveDefaultNewItemType)
                    // Each tab starts at its own top instead of inheriting
                    // the previous view's scroll position.
                    .id(selectedDatabaseView?.id)
                } else if effectiveViewMode == .calendar, let saved = selectedDatabaseView,
                          saved.calendarDate != nil, calendarDateField == nil {
                    ContentUnavailableView {
                        Label("Date Property Unavailable", systemImage: "calendar.badge.exclamationmark")
                    } description: {
                        Text("Choose another date property for this view.")
                    } actions: {
                        Button("Edit View") { editingSavedView = saved }
                            .accessibilityIdentifier("database.calendar.edit")
                    }
                } else if effectiveViewMode == .calendar {
                    VStack(spacing: 0) {
                        if embedsCalendarHeader { viewHeader }
                        CalendarPlannerView(
                            store: store,
                            items: selectedDatabaseView.map { view in
                                let fields = store.databaseFields(in: list)
                                let matching = calendarItems.filter { DatabaseQuery.matches($0, view: view, list: list, fields: fields) }
                                guard let field = calendarDateField else { return matching }
                                return DatabaseQuery.calendarProjection(matching, dateField: field)
                            } ?? calendarItems,
                            preferences: calendarPreferences,
                            surfaceKey: "list:\(list.id)",
                            tint: ListsTokens.listColor(list.color),
                            defaultListId: list.id,
                            defaultSection: nil,
                            defaultNewItemType: effectiveDefaultNewItemType,
                            moveSession: moveSession,
                            documentLinkSession: documentLinkSession,
                            dateProperty: calendarDateField,
                            captureView: selectedDatabaseView
                        )
                        .clipped()
                    }
                } else {
                    // Keep the collection view mounted even when the list is
                    // empty and overlay the empty state, rather than swapping
                    // the two. Swapping loses UIKit's large-title scroll link.
                    ListDetailCollectionView(
                        store: store,
                        listId: list.id,
                        prefs: prefs,
                        listColor: ListsTokens.listColor(list.color),
                        presentation: effectiveViewMode == .columns ? .columns : .list,
                        bridge: cvBridge,
                        inSelectMode: $inSelectMode,
                        selection: $selection,
                        editingItemId: $editingItemId,
                        editingSectionKey: $editingSectionKey,
                        lingeringIds: lingeringIds,
                        defaultNewItemType: effectiveDefaultNewItemType,
                        moveSession: moveSession,
                        documentLinkSession: documentLinkSession,
                        onToggleItem: { toggleAndLinger($0) },
                        onSelectToggle: { toggleSelection($0) },
                        onPromptDeleteSection: { promptDeleteSection($0, name: $1) },
                        onSoftDeleteSubList: { id in
                            Task { do { try await store.softDeleteList(id) } catch { rowMutationError = error.localizedDescription } }
                        },
                        onSoftDeleteItem: { id in
                            Task { do { try await store.softDelete(id) } catch { rowMutationError = error.localizedDescription } }
                        },
                        onPromoteOthers: { name in
                            Task { do { try await store.promoteOthersToSection(in: list.id, name: name) } catch { rowMutationError = error.localizedDescription } }
                        },
                        onRenameSection: { uuid, name in
                            Task { do { try await store.renameSection(uuid, in: list.id, to: name) } catch { rowMutationError = error.localizedDescription } }
                        },
                        onShowItemDetail: openOrLink,
                        onOpenSubList: { navigatingSubList = $0 },
                        onBrowseSubLists: { revealHierarchy() },
                        onPullToReveal: { if hierarchyReveal?.isRevealed != true { revealHierarchy() } },
                        onBeginInlineEdit: { id in
                            guard store.item(id) != nil else { return }
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                editingItemId = id
                            }
                        },
                        onBeginMove: { beginMove($0) },
                        onEndInlineEdit: { endedId in
                            if editingItemId == endedId { editingItemId = nil }
                        },
                        onEndEditSection: { editingSectionKey = nil },
                        onOpenFile: openManagedFile,
                        topAccessory: showsSavedViewTabs ? AnyView(viewHeader) : nil,
                        rowFields: phone ? listRowFields : []
                    )
                    .id(effectiveViewMode)
                    .ignoresSafeArea()
                    .overlay {
                        if shouldShowEmptyState {
                            emptyState
                        }
                    }
                }

                if !documentLinkSession.isActive && effectiveViewMode != .calendar && effectiveViewMode != .table && selectedDatabaseView == nil {
                    ListDetailBottomChrome(
                        store: store,
                        listId: list.id,
                        listColor: ListsTokens.listColor(list.color),
                        defaultNewItemType: effectiveDefaultNewItemType,
                        cvBridge: cvBridge,
                        moveSession: moveSession,
                        inSelectMode: $inSelectMode,
                        selection: $selection,
                        editingItemId: $editingItemId,
                        fabIsInteracting: $fabIsInteracting,
                        onOpenQuickCapture: {
                            captureTarget = CaptureTarget(
                                listId: list.id,
                                section: cvBridge.preferredSectionForCapture()
                            )
                        }
                    )
                }
            }
        .navigationDestination(item: $navigatingSubList) { child in
            ListDetailView(
                store: store,
                list: child,
                autoListPrefs: autoListPrefs,
                calendarPreferences: calendarPreferences,
                moveSession: moveSession,
                documentLinkSession: documentLinkSession
            )
        }
        .environment(\.attachmentMoveSession, moveSession)
        .navigationTitle(usesViewHeader ? "" : list.name)
        // A focused UIKit editor causes the large-title navigation bar to lose
        // its title/back chrome on iOS 27 while retaining the expanded inset.
        // Inline mode keeps navigation visible and returns vertical room to the
        // editor. Keep the same title above every iPhone view tab otherwise.
        .navigationBarTitleDisplayMode(editingItemId == nil && !usesViewHeader && effectiveViewMode == .list ? .large : .inline)
        .navigationBarTitleColor(ListsTokens.listColor(list.color))
        .toolbar {
            // List options are unrelated to the active field edit. Hiding the
            // menu during that edit leaves enough compact-bar space for the
            // system Back button, inline list title, and commit tick.
            if !documentLinkSession.isActive && (inSelectMode || editingItemId == nil) {
                if !inSelectMode && effectiveViewMode != .calendar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add Files", systemImage: "doc.badge.plus") { showingFileImporter = true }
                            .labelStyle(.iconOnly)
                            .help("Add Files")
                            .disabled(moveSession.isActive || isImportingFiles)
                            .accessibilityIdentifier("list.files.import")
                        .tint(ListsTokens.neutralControlTint)
                    }
                }
                if !inSelectMode && !childLists.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { revealHierarchy() } label: {
                            Image(systemName: hierarchyReveal?.isRevealed == true ? "chevron.up" : "chevron.down")
                                .foregroundStyle(.primary)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Browse sub-lists")
                        .accessibilityValue(hierarchyReveal?.isRevealed == true ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("list.sublists.browse")
                        .tint(ListsTokens.neutralControlTint)
                        .accessibilityHint("Pull down at the top to reveal sub-lists")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if inSelectMode {
                        Button("Done") {
                            inSelectMode = false
                            selection.removeAll()
                        }
                        .accessibilityIdentifier("list.selectMode.done")
                    } else {
                        ListDetailToolbarMenu(
                            listId: list.id,
                            hasSections: list.sections.isEmpty == false,
                            prefs: prefs,
                            isMoving: moveSession.isActive,
                            onNewSection: createSectionAndRename,
                            onEditSections: { showingEditSections = true },
                            onNewSublist: { showingNewSubList = true },
                            onSelectItems: { inSelectMode = true },
                            onEditList: { showingEdit = true },
                            onDeleteList: { showingDeleteConfirm = true },
                            viewMode: effectiveViewMode,
                            hasEvents: store.items.contains { $0.listId == list.id && $0.deletedAt == nil && $0.type == .event },
                            viewActions: !showsSavedViewTabs ? ListViewActions(
                                setLayout: chooseAllLayout, newView: newSavedView,
                                editProperties: { showingDatabaseManager = true },
                                edit: phone ? { editingSavedView = preferredDatabaseView } : nil,
                                duplicate: {
                                    editingSavedView = preferredDatabaseView?.duplicate(in: viewList.databaseViews)
                                }) : nil,
                            selectsInList: selectedDatabaseView != nil || effectiveViewMode == .calendar || effectiveViewMode == .table,
                            onPaste: {
                                Task {
                                    do { try await ItemClipboard.shared.paste(into: .init(listId: list.id), store: store) }
                                    catch { rowMutationError = error.localizedDescription }
                                }
                            }
                        )
                        .tint(ListsTokens.neutralControlTint)
                    }
                }
            }
            // Separate trailing button (its own glass circle) — the blue ✓ that
            // commits the inline edit. The spacer breaks iOS 26's shared-glass
            // grouping so the ✓ sits apart from the ⋯ pill, not inside it.
            if editingItemId != nil && !inSelectMode && !isDestinationModeActive {
                #if !targetEnvironment(macCatalyst) && !os(visionOS)
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                #endif
                ToolbarItem(placement: .topBarTrailing) {
                    inlineDoneTick
                }
            }
        }
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { rowMutationError = error.localizedDescription }
            case .success(let urls):
                isImportingFiles = true
                Task {
                    defer { isImportingFiles = false }
                    var failures: [String] = []
                    for url in urls {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        do { _ = try await store.importStandaloneFile(fileURL: url, into: list.id) }
                        catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                    }
                    if !failures.isEmpty { rowMutationError = failures.joined(separator: "\n") }
                }
            }
        }
        .onChange(of: store.standaloneFiles) { _, _ in cvBridge.coordinator?.applySnapshot(animated: true) }
        .sheet(item: $captureTarget) { target in
            QuickCaptureSheet(
                store: store,
                defaultListId: target.listId,
                defaultSection: target.section,
                defaultNewItemType: effectiveDefaultNewItemType,
                initialView: selectedDatabaseView,
                onOpenCreatedItem: { detailItem = $0 }
            )
        }
        .itemDetailCover(
            item: $detailItem,
            store: store,
            onBeginMove: beginMove,
            onBeginDocumentLink: beginDocumentLink
        )
        .localFilePreview($filePreview)
        .sheet(isPresented: $showingDatabaseManager) {
            DatabaseViewManager(store: store, listID: list.id, showsViews: false) { selectSavedView($0) }
        }
        .sheet(item: $editingSavedView) { view in
            DatabaseViewEditor(view: view, fields: store.databaseFields(in: list), list: viewList, items: store.items,
                               isNew: !viewList.databaseViews.contains { $0.id == view.id }) { updated in
                guard var latest = store.lists.first(where: { $0.id == list.id }) else { throw CocoaError(.fileNoSuchFile) }
                if phone { latest = latest.includingListView(id: localListViewID) }
                if let index = latest.databaseViews.firstIndex(where: { $0.id == updated.id }) { latest.databaseViews[index] = updated }
                else { latest.databaseViews.append(updated) }
                try await store.updateList(latest)
                selectSavedView(updated)
            }
        }
        .sheet(isPresented: $showingEdit) {
            ListEditSheet(existing: list, store: store)
        }
        .sheet(isPresented: $showingNewSubList) {
            ListEditSheet(store: store, initialParentId: list.id)
        }
        .sheet(isPresented: $showingEditSections) {
            EditSectionsSheet(store: store, list: list)
        }
        .onChange(of: moveSession.isActive) { _, _ in
            if moveSession.isActive { clearTransientModesForMove() }
            cvBridge.coordinator?.applySnapshot(animated: false)
        }
        .onChange(of: documentLinkSession.isActive) { _, active in
            guard active else { return }
            clearTransientModesForLinking()
        }
        .onChange(of: list.sections.isEmpty) { _, isEmpty in
            if isEmpty && prefs.viewMode(for: list.id) == .columns {
                prefs.setViewMode(.list, for: list.id)
            }
        }
        .task(id: list.id) {
            do { try await store.migrateLegacySectionsIfNeeded(listId: list.id) }
            catch { rowMutationError = error.localizedDescription }
        }
        .alert("Delete this list?", isPresented: $showingDeleteConfirm) {
            Button("Delete", role: .destructive) {
                Task {
                    do {
                        try await store.softDeleteList(list.id)
                        dismiss()
                    } catch { rowMutationError = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteListMessage)
        }
        .alert(
            "Delete \"\(pendingDeleteSectionName)\"?",
            isPresented: Binding(
                get: { pendingDeleteSectionId != nil },
                set: { if !$0 { pendingDeleteSectionId = nil } }
            )
        ) {
            Button("Delete", role: .destructive) { confirmDeleteSection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            if pendingDeleteSectionCount > 0 {
                let noun = pendingDeleteSectionCount == 1 ? "item" : "items"
                Text("This section and its \(pendingDeleteSectionCount) \(noun) will move to Recently Deleted.")
            } else {
                Text("This section will be removed.")
            }
        }
        .onChange(of: store.items) { _, _ in cvBridge.coordinator?.applySnapshot(animated: false) }
        .onChange(of: effectiveViewMode) { _, mode in
            // Coming back from Table/Columns/Calendar, UIKit keeps the bar
            // collapsed even though List asks for a large title. Re-expand it
            // once the fresh collection view is in place.
            guard mode == .list else { return }
            DispatchQueue.main.async { expandLargeTitle(attempt: 0) }
        }
        .itemMutationErrorAlert($rowMutationError, title: "Couldn’t Complete Action")
    }

    // MARK: - Toolbar

    /// Solid blue ✓ shown while editing inline. Uses the prominent button style
    /// so iOS fills the whole toolbar circle blue (rather than a glass ring
    /// around a smaller filled circle).
    private var inlineDoneTick: some View {
        Button {
            editingItemId = nil
        } label: {
            Image(systemName: "checkmark")
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .accessibilityLabel("Done editing")
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .tint(ListsTokens.accent)
        .accessibilityIdentifier("inline.editor.done")
    }

    // MARK: - Empty state inputs

    /// Direct child lists of the current list, non-deleted, sorted by
    /// position. Empty when this is a leaf list.
    private var childLists: [ItemList] {
        store.lists
            .filter { $0.parentId == list.id && $0.deletedAt == nil }
            .sorted { $0.position < $1.position }
    }

    private func promptDeleteSection(_ id: UUID, name: String) {
        let sidStr = id.uuidString
        let count = store.items.filter {
            $0.listId == list.id && $0.section == sidStr && $0.deletedAt == nil
        }.count
        pendingDeleteSectionId = id
        pendingDeleteSectionName = name
        pendingDeleteSectionCount = count
    }

    private func confirmDeleteSection() {
        guard let sid = pendingDeleteSectionId else { return }
        let listId = list.id
        Task { do { try await store.deleteSection(sid, in: listId, cascadingItems: true) } catch { rowMutationError = error.localizedDescription } }
        pendingDeleteSectionId = nil
    }

    private var deleteListMessage: String {
        if store.descendantIds(of: list.id).isEmpty {
            return "\"\(list.name)\" and its items will move to Recently Deleted."
        }
        return "\"\(list.name)\", its sub-lists, and its items will move to Recently Deleted."
    }

    private func createSectionAndRename() {
        Task {
            do {
                if let section = try await store.addSection(in: list.id, name: "New Section") {
                    editingSectionKey = section.id.uuidString
                }
            } catch { rowMutationError = error.localizedDescription }
        }
    }

    private var emptyState: some View {
        ListDetailEmptyStateView(
            icon: list.icon,
            color: ListsTokens.listColor(list.color),
            childCount: childLists.count,
            onBrowseSubLists: revealHierarchy
        )
    }

    private var showsSavedViewTabs: Bool {
        (phone ? viewList.databaseViews.count > 1 : !list.databaseViews.isEmpty) && !isDestinationModeActive && !inSelectMode
    }

    private func chooseAllLayout(_ mode: ListViewPreferences.ViewMode) {
        selectSavedView(nil)
        prefs.setViewMode(mode, for: list.id)
    }

    private func newSavedView() {
        var view = DatabaseView()
        view.name = ""
        view.columns += store.databaseFields(in: list).map(\.key)
        editingSavedView = view
    }

    private var savedViewTabs: some View {
        let manage: ((DatabaseView, SavedViewTabs.Action) -> Void)? = phone ? { manageView($0, action: $1) } : nil
        return SavedViewTabs(
            views: viewList.databaseViews,
            selectedID: preferredDatabaseView?.id,
            tint: ListsTokens.listColor(list.color),
            allLayout: allLayout,
            availableLayouts: ListViewPreferences.ViewMode.availableForUserList(hasSections: !list.sections.isEmpty),
            onSelect: selectSavedView,
            onSetAllLayout: chooseAllLayout,
            onNew: newSavedView,
            onEdit: { editingSavedView = $0 },
            onEditProperties: { showingDatabaseManager = true },
            onDelete: { view in
                Task {
                    do {
                        guard var latest = store.lists.first(where: { $0.id == list.id }) else { return }
                        if phone {
                            latest = latest.includingListView(id: localListViewID)
                            guard latest.databaseViews.count > 1 else { return }
                        }
                        let wasSelected = preferredDatabaseView?.id == view.id
                        latest.databaseViews.removeAll { $0.id == view.id }
                        if latest.defaultViewID == view.id { latest.defaultViewID = latest.databaseViews.first?.id }
                        try await store.updateList(latest)
                        if wasSelected { selectSavedView(nil) }
                    } catch { rowMutationError = error.localizedDescription }
                }
            },
            defaultID: viewList.defaultViewID,
            onManage: manage,
            fields: store.databaseFields(in: list),
            sortMenu: phone ? ListSortMenu(listId: list.id, prefs: prefs) : nil,
            onGroup: { view, key in
                Task {
                    guard var latest = store.lists.first(where: { $0.id == list.id }),
                          let index = latest.databaseViews.firstIndex(where: { $0.id == view.id }),
                          latest.databaseViews[index].layout == "columns",
                          latest.databaseViews[index].groupBy != key else { return }
                    latest.databaseViews[index].groupBy = key
                    do { try await store.updateList(latest) }
                    catch { rowMutationError = error.localizedDescription }
                }
            }
        )
        .background(Color(.systemBackground))
    }

    private func manageView(_ view: DatabaseView, action: SavedViewTabs.Action) {
        Task {
            guard let current = store.lists.first(where: { $0.id == list.id }) else { return }
            var latest = current.includingListView(id: localListViewID)
            guard let index = latest.databaseViews.firstIndex(where: { $0.id == view.id }) else { return }
            switch action {
            case .makeDefault:
                latest.defaultViewID = view.id
            case .moveLeft, .moveRight:
                let target = index + (action == .moveLeft ? -1 : 1)
                guard latest.databaseViews.indices.contains(target) else { return }
                latest.databaseViews.swapAt(index, target)
            }
            do { try await store.updateList(latest) }
            catch { rowMutationError = error.localizedDescription }
        }
    }

    private func selectSavedView(_ view: DatabaseView?) {
        openingView = nil
        if phone { phoneSelection = view?.id }
        else { prefs.selectSavedView(view?.id, for: list.id) }
    }

    /// The custom date property a saved Calendar view places items by.
    private var calendarDateField: DatabaseField? {
        guard let key = selectedDatabaseView?.calendarDate else { return nil }
        return store.databaseFields(in: list).first { $0.key == key && $0.kind == .date }
    }

    private var listRowFields: [DatabaseField] {
        let fields = store.databaseFields(in: list)
        guard let view = preferredDatabaseView, view.columns != DatabaseView().columns else { return fields }
        return view.columns.compactMap { key in fields.first { $0.key == key } }
    }

    private var selectedDatabaseView: DatabaseView? {
        guard !inSelectMode, let view = preferredDatabaseView else { return nil }
        // Keep inline editing, hierarchy and drag targets for a plain List.
        if phone, view.layout == "list", view.filters.isEmpty, view.sorts.isEmpty,
           view.groupBy == nil, view.newItemType == nil { return nil }
        return view
    }

    private var preferredDatabaseView: DatabaseView? {
        if phone {
            let model = viewList
            let linked = openingView?.id == list.id ? openingView?.viewID : nil
            let legacy = list.defaultViewID == nil ? prefs.savedViewID(for: list.id) : nil
            for id in [linked, phoneSelection, legacy, model.defaultViewID].compactMap({ $0 }) {
                if let view = model.databaseViews.first(where: { $0.id == id }) { return view }
            }
            return model.databaseViews.first
        }
        if let openingView, openingView.id == list.id {
            return list.databaseViews.first { $0.id == openingView.viewID }
        }
        guard let id = prefs.savedViewID(for: list.id) else { return nil }
        return list.databaseViews.first { $0.id == id }
    }
    private var databaseView: DatabaseView {
        selectedDatabaseView ?? {
            // The plain Table view mirrors the list: same sections, same order.
            var view = DatabaseView(); view.columns += store.databaseFields(in: list).map(\.key)
            if !list.sections.isEmpty { view.groupBy = "section" }
            return view
        }()
    }
    private var effectiveViewMode: ListViewPreferences.ViewMode {
        if inSelectMode && (preferredDatabaseView != nil || allLayout != .columns) { return .list }
        if let saved = selectedDatabaseView { return ListViewPreferences.ViewMode(rawValue: saved.layout) ?? .table }
        return allLayout
    }
    /// The layout of the "All" tab — the list's own setting.
    private var allLayout: ListViewPreferences.ViewMode {
        if phone { return .list }
        let requested = prefs.viewMode(for: list.id)
        if requested == .columns && list.sections.isEmpty {
            return .list
        }
        return requested
    }

    private var shouldShowEmptyState: Bool {
        guard !isDestinationModeActive else { return false }
        if effectiveViewMode == .columns && !list.sections.isEmpty {
            return false
        }
        return editingItemId == nil && visibleItems.isEmpty && !store.standaloneFiles.contains { $0.listID == list.id }
    }

    // MARK: - Data

    /// Top-level items in this list — filtered by "show completed" and
    /// reordered by the active sort mode. Just-completed items in
    /// `lingeringIds` stay visible for the fade window.
    private var visibleItems: [Item] {
        let showCompleted = prefs.showCompleted(for: list.id)
        let showPastEvents = prefs.showPastEvents(for: list.id)
        let now = Date.now
        let calendar = Calendar.current
        let filtered = store.items.filter { item in
            item.listId == list.id
                && item.deletedAt == nil
                && item.parentId == nil

                && (showCompleted || !item.isComplete(at: now) || lingeringIds.contains(item.id))
                && (showPastEvents || !item.isRolledOffPastEvent(now: now, calendar: calendar))
        }
        return applySort(filtered)
    }

    /// Calendar is a date projection, not the list-view filter. Include every
    /// active document in the list (including children and completed items);
    /// CalendarPreferences decides which projected entries are visible.
    private var calendarItems: [Item] {
        store.items.filter {
            $0.listId == list.id
                && $0.deletedAt == nil

        }
    }

    private var effectiveDefaultNewItemType: Item.ItemType {
        autoListPrefs.defaultNewItemType
    }

    private func toggleAndLinger(_ item: Item) {
        ItemCompletionLinger.toggle(
            item,
            store: store,
            showCompleted: prefs.showCompleted(for: list.id),
            lingeringIds: $lingeringIds,
            startLinger: startLinger,
            onFailure: { rowMutationError = $0 }
        )
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func beginMove(_ item: Item) {
        clearTransientModesForMove()
        documentLinkSession.cancel()
        moveSession.begin(item: item)
    }

    private func clearTransientModesForMove() {
        editingItemId = nil
        editingSectionKey = nil
        inSelectMode = false
        selection.removeAll()
    }

    private func beginDocumentLink(_ source: DocumentLinkSource) {
        clearTransientModesForLinking()
        moveSession.cancel()
        documentLinkSession.begin(source: source)
    }

    private func clearTransientModesForLinking() {
        editingItemId = nil
        editingSectionKey = nil
        inSelectMode = false
        selection.removeAll()
    }

    private var isDestinationModeActive: Bool {
        moveSession.isActive || documentLinkSession.isActive
    }

    private func openOrLink(_ item: Item) {
        if documentLinkSession.isActive {
            documentLinkSession.commit(to: item, store: store)
        } else {
            detailItem = item
        }
    }

    private func startLinger(for id: UUID) {
        lingeringIds.insert(id)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.easeInOut(duration: 0.4)) {
                _ = lingeringIds.remove(id)
            }
        }
    }

    /// Position of every item in this list under the List view's sort, so
    /// the Table view lists rows in the same order.
    private var listSortOrder: [UUID: Int] {
        let items = store.items.filter { $0.listId == list.id && $0.deletedAt == nil }
        return Dictionary(applySort(items).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func applySort(_ items: [Item]) -> [Item] {
        items.sortedBy(prefs.sort(for: list.id), direction: prefs.sortDirection(for: list.id))
    }

}
