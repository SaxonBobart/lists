import SwiftUI
import EventKit
import UIKit

private struct SidebarContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Home is the phone's navigation root and the iPad's persistent sidebar.
///
/// Layout:
/// 1. **Auto-Lists** — full-width colored tiles: Today / Scheduled / Flagged /
///    Alarms / Completed / All. Colors match Apple Reminders.
/// 2. **My Lists** — user-created lists rendered as a collapsible tree with
///    circular icons (a `SidebarListsCollectionView`), then Recently Deleted
///    pinned at the bottom of the same card.
///
/// Sidebar gestures (always available — no edit mode):
/// - Tap row → navigate
/// - Long-press → drag to reorder / nest (drag right to indent, drop onto a
///   row to nest under it), or dwell for the context menu (New Sub-List Here /
///   Move to… / Edit / Delete) — the same long-press drag as items in a list.
/// - Swipe trailing → Delete + Edit
/// - Tap chevron → expand/collapse sub-list group
/// - Top ••• → Edit Pinned Lists / Settings.
///
/// Search opens a top Liquid Glass field over the current home screen. The
/// separate trailing button is + while browsing and an X while search
/// is active.
struct SidebarView: View {
    let store: ItemStore
    let calendarPreferences: CalendarPreferences

    #if targetEnvironment(macCatalyst)
    @State private var menuRequest = MacMenuRequest()
    #endif
    @State private var operationError: String?
    @State private var path = NavigationPath()
    @State private var hierarchyReveal = ListHierarchyRevealSession()
    @State private var showingNewList = false
    @State private var newSubListParent: ItemList?
    @State private var showingSettings = false
    @State private var importingTable = false
    @State private var importedTable: ItemList?
    @State private var choosingMarkdownFile = false
    @State private var choosingMarkdownFolder = false
    @State private var editingList: ItemList?
    @State private var movingList: ItemList?
    @State private var captureTarget: CaptureTarget?
    @State private var detailItem: Item?
    @State private var searchText: String = ""
    @State private var searchScope: ItemSearch.Scope?
    @State private var showingCalendarConnections = false
    @State private var moveShelfHeight: CGFloat = 0
    @State private var isSearchActive = false
    @State private var listsBridge = SidebarListsBridge()
    @State private var sidebarListsHeight: CGFloat = 0
    @State private var sidebarContentHeight: CGFloat = 0
    @State private var sidebarViewportHeight: CGFloat = 0
    @State private var hoveredListId: String?
    @State private var fabIsInteracting = false
    @State private var autoListPrefs = AutoListPreferences()
    @State private var listViewPrefs = ListViewPreferences()
    @State private var showingEditLists = false
    @State private var moveSession = ItemMoveSession()
    @State private var documentLinkSession = DocumentLinkSession()
    @State private var returnedLinkDocument: DocumentLinkSession.ReturnRequest?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Ids of expandable lists whose children are currently *hidden*. Lists
    /// default to expanded; collapsed state persists across launches via
    /// UserDefaults.
    @State private var collapsed: Set<String> = Self.loadCollapsed()
    @FocusState private var searchFieldFocused: Bool

    private static let collapsedDefaultsKey = "sidebar.collapsed.v1"
    private static let bottomControlsScrollClearance: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    // Keep the split container alive at compact widths so resizing an
    // iPad window never replaces the active editor with a different stack.
    @State private var splitSelection: SidebarSelection?
    @State private var pageVisit = UUID()
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var splitVisibility: NavigationSplitViewVisibility = .all
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var usesSplitView: Bool {
        #if targetEnvironment(macCatalyst) || os(visionOS)
        true
        #else
        UIDevice.current.userInterfaceIdiom == .pad
        #endif
    }

    private var splitDestination: SidebarSelection {
        SidebarSelection.resolved(splitSelection, in: store.lists, defaultList: defaultCaptureList,
                                  visible: autoListPrefs.visible, choosingDestination: isDestinationModeActive)
    }

    private var highlightedRow: SidebarSelection? {
        guard usesSplitView && sizeClass == .regular else { return nil }
        switch splitDestination {
        case .page(.today): return .smart(.today)
        case .page(.calendar): return .smart(.scheduled)
        default: return splitDestination
        }
    }

    var body: some View {
        ListHierarchyRevealHost(session: hierarchyReveal, store: store) {
            navigation
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if moveSession.isActive {
                MoveShelfView(session: moveSession, store: store)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { moveShelfHeight = $0 }
            } else if documentLinkSession.isActive {
                DocumentLinkShelfView(session: documentLinkSession, store: store)
            }
        }
        .onChange(of: documentLinkSession.returnRequest) { _, request in
            guard request != nil, let request = documentLinkSession.consumeReturnRequest(),
                  let item = store.item(request.itemId), item.deletedAt == nil else { return }
            returnedLinkDocument = request
        }
        .fullScreenCover(item: $returnedLinkDocument) { request in
            if let item = store.item(request.itemId) {
                ItemDetailSheet(item: item, store: store, initialEditorFocus: request.focus,
                                onBeginMove: { item in
                                    returnedLinkDocument = nil
                                    beginMove(item)
                                }, onBeginDocumentLink: { source in
                                    returnedLinkDocument = nil
                                    beginDocumentLink(source)
                                })
            }
        }
        .modifier(LibraryPresentation(store: store, choosingDestination: isDestinationModeActive,
                                      beginMove: beginMove, beginLink: beginDocumentLink,
                                      openPage: { select(.page($0)) }))
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .modifier(TelevisionPresentation(store: store, enabled: !isDestinationModeActive))
        #endif
        #if targetEnvironment(macCatalyst)
        .environment(menuRequest)
        .focusedSceneValue(\.libraryMenuActions, isDestinationModeActive ? nil : menuRequest)
        .onChange(of: menuRequest.selection) { _, request in
            guard let request else { return }
            menuRequest.selection = nil
            guard !isDestinationModeActive else { return }
            switch request {
            case .newList: showingNewList = true
            case .importTable: importingTable = true
            case .importMarkdown: choosingMarkdownFile = true
            case .openMarkdownFolder: choosingMarkdownFolder = true
            case .settings: showingSettings = true
            case .find:
                splitVisibility = .all
                compactColumn = .sidebar
                activateSearch()
            case .show(let list):
                cancelSearch()
                select(.unpinned(list))
            }
        }
        #endif
        .environment(\.preferredCaptureList, defaultCaptureList?.id)
        .environment(calendarPreferences)
        .environment(\.attachmentMoveSession, moveSession)
        .environment(\.moveShelfHeight, moveSession.isActive ? moveShelfHeight : 0)
        #if !targetEnvironment(macCatalyst)
        .tint(ListsTokens.neutralControlTint)
        #endif
        .itemMutationErrorAlert($operationError, title: "Couldn’t Update List")
    }

    @ViewBuilder
    private var navigation: some View {
        if usesSplitView {
            let destination = splitDestination
            NavigationSplitView(columnVisibility: $splitVisibility, preferredCompactColumn: $compactColumn) {
                home
                    #if targetEnvironment(macCatalyst)
                    .navigationSplitViewColumnWidth(min: 232, ideal: 264, max: 380)
                    #else
                    .navigationSplitViewColumnWidth(min: 306, ideal: 348, max: 432)
                    #endif
            } detail: {
                NavigationStack {
                    switch destination {
                    case .smart(let smartList), .unpinned(let smartList):
                        smartPage(smartList)
                    case .page(let page):
                        libraryPage(page).id(pageVisit)
                    case .list(let id):
                        if let list = store.lists.first(where: { $0.id == id && $0.deletedAt == nil }) {
                            listPage(list)
                        }
                    case .recentlyDeleted:
                        RecentlyDeletedView(store: store)
                    }
                }
                .id(destination)
            }
            .navigationSplitViewStyle(.balanced)
            .onChange(of: destination, initial: true) { _, current in
                if splitSelection != current { splitSelection = current }
            }
        } else {
            NavigationStack(path: $path) {
                home
                    .navigationDestination(for: SmartList.self, destination: smartPage)
                    .navigationDestination(for: LibraryPage.self, destination: libraryPage)
                    .navigationDestination(for: ItemList.self, destination: listPage)
                    .navigationDestination(for: SystemDestination.self) { destination in
                        switch destination {
                        case .tags: smartPage(.tags)
                        case .recentlyDeleted: RecentlyDeletedView(store: store)
                        }
                    }
            }
        }
    }

    private func openImportedTable() {
        defer { importedTable = nil }
        guard let list = importedTable, let view = list.databaseViews.first,
              store.lists.contains(where: { $0.id == list.id && $0.deletedAt == nil }) else { return }
        listViewPrefs.selectSavedView(view.id, for: list.id)
        select(.list(list.id))
    }

    private func select(_ destination: SidebarSelection) {
        if usesSplitView {
            #if targetEnvironment(macCatalyst)
            if isSearchActive { cancelSearch() }
            #else
            searchFieldFocused = false
            #endif
            // A repeated Calendar request must leave a temporary List view
            // and return to the current day, even in an already open pane.
            if case .page = destination { pageVisit = UUID() }
            splitSelection = destination
            compactColumn = .detail
        } else {
            switch destination {
            case .smart(let smartList), .unpinned(let smartList): path.append(smartList)
            case .page(let page): path.append(page)
            case .list(let id):
                if let list = store.lists.first(where: { $0.id == id && $0.deletedAt == nil }) {
                    path.append(list)
                }
            case .recentlyDeleted: path.append(SystemDestination.recentlyDeleted)
            }
        }
    }

    private func libraryPage(_ page: LibraryPage) -> some View {
        LibraryPageView(page: page, store: store, defaultNewItemType: effectiveDefaultNewItemType,
                        calendarPreferences: calendarPreferences, moveSession: moveSession,
                        documentLinkSession: documentLinkSession)
    }

    @ViewBuilder private func smartPage(_ smartList: SmartList) -> some View {
        switch smartList {
        case .today:
            libraryPage(.today)
        case .tags:
            TagsOverviewView(store: store, calendarPreferences: calendarPreferences,
                             moveSession: moveSession, documentLinkSession: documentLinkSession)
        default:
            SmartListScreen(store: store, smartList: smartList, defaultNewItemType: effectiveDefaultNewItemType,
                            calendarPreferences: calendarPreferences, moveSession: moveSession,
                            documentLinkSession: documentLinkSession)
        }
    }

    private func listPage(_ list: ItemList) -> some View {
        ListDetailView(store: store, list: list, autoListPrefs: autoListPrefs,
                       calendarPreferences: calendarPreferences, moveSession: moveSession,
                       documentLinkSession: documentLinkSession)
    }

    private var searchCoversLists: Bool {
        isSearchActive && (!ListsDensity.usesMacControls || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var home: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color(.systemGroupedBackground).ignoresSafeArea()

                sidebarList
                    .allowsHitTesting(!searchCoversLists)
                    .accessibilityHidden(searchCoversLists)

                if isSearchActive && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SearchResultsView(
                        store: store,
                        query: searchText,
                        scope: searchScope,
                        calendarPreferences: calendarPreferences,
                        moveSession: moveSession,
                        documentLinkSession: documentLinkSession,
                        onMoveStarted: {
                            cancelSearch()
                        },
                        onDocumentLinkStarted: {
                            cancelSearch()
                        },
                        onOpenItem: { searchFieldFocused = false },
                        onOpenList: usesSplitView ? { select(.list($0.id)) } : nil
                    )
                        .background(Color(.systemBackground))
                }
            }
        }
        .sheet(isPresented: $showingCalendarConnections) { CalendarConnectionSheet(store: store) }
        .task { await CalendarConnections.shared.refresh(store: store) }
        .task {
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged) {
                try? await Task.sleep(for: .seconds(1))
                await CalendarConnections.shared.refresh(store: store)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await CalendarConnections.shared.refresh(store: store) } }
        }
        #if targetEnvironment(macCatalyst)
        .searchable(text: searchTextBinding, isPresented: $isSearchActive, placement: .sidebar, prompt: "Search Lists")
        .searchFocused($searchFieldFocused)
        #else
        .modifier(LibrarySearchPresentation(text: searchTextBinding, isPresented: $isSearchActive, focused: $searchFieldFocused))
        #endif
        .onChange(of: isSearchActive) { _, active in
            if !active { cancelSearch() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isDestinationModeActive && !isSearchActive {
                BottomControlRow(aboveKeyboard: searchFieldFocused) { bottomSearchControls }
            }
        }
        .navigationTitle(!isSearchActive && dynamicTypeSize.isAccessibilitySize ? "Lists" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !ListsDensity.usesMacControls && !isSearchActive && !dynamicTypeSize.isAccessibilitySize {
                ToolbarItem(placement: .topBarLeading) {
                    Text("Lists")
                        .font(.title2.bold())
                        .fixedSize()
                }
                #if !os(visionOS)
                .sharedBackgroundVisibility(.hidden)
                #endif
            }
            if !isSearchActive && !isDestinationModeActive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Calendar", systemImage: "calendar") { select(.page(.calendar)) }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("sidebar.calendar")
                }
            }
            if !isSearchActive && !documentLinkSession.isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if !autoListPrefs.unpinned.isEmpty && !isDestinationModeActive {
                            Section {
                                if autoListPrefs.unpinned.count <= 3 {
                                    unpinnedDestinations
                                } else {
                                    Menu("More Lists", systemImage: "list.bullet") { unpinnedDestinations }
                                        .accessibilityIdentifier("sidebar.menu.morelists")
                                }
                            }
                        }
                        Menu("Files", systemImage: "folder") {
                            Button("Open Folder…", systemImage: "folder") { choosingMarkdownFolder = true }
                                .accessibilityIdentifier("sidebar.markdown.folder")
                            Button("Import Markdown…", systemImage: "square.and.arrow.down") { choosingMarkdownFile = true }
                                .accessibilityIdentifier("sidebar.import.markdown")
                            Button("New List from Table…", systemImage: "tablecells") { importingTable = true }
                                .accessibilityIdentifier("sidebar.import.table")
                        }
                        .disabled(moveSession.isActive)
                        .accessibilityIdentifier("sidebar.files")
                        Button("Connect Calendar", systemImage: "calendar.badge.plus") { showingCalendarConnections = true }
                            .disabled(moveSession.isActive)
                            .accessibilityIdentifier("sidebar.calendarconnection")
                        ClipboardUndoButton()
                        Button {
                            showingEditLists = true
                        } label: {
                            Label("Edit Pinned Lists", systemImage: "pin.fill")
                        }
                        .accessibilityIdentifier("sidebar.menu.editPinned")
                        .disabled(moveSession.isActive)
                        Button {
                            showingSettings = true
                        } label: {
                            Label("Settings", systemImage: "gear")
                        }
                        .accessibilityIdentifier("sidebar.menu.settings")
                    } label: {
                        Image(systemName: "ellipsis")
                            .accessibilityLabel("More")
                    }
                    .accessibilityIdentifier("sidebar.menu")
                }
            }
        }
        .sheet(isPresented: $showingNewList) { ListEditSheet(store: store) }
        .sheet(item: $editingList) { list in
            ListEditSheet(existing: list, store: store)
        }
        .sheet(item: $newSubListParent) { parent in
            ListEditSheet(store: store, initialParentId: parent.id)
        }
        // Full-screen because moving a list can involve navigating the
        // nested list tree.
        .fullScreenCover(item: $movingList) { list in
            ParentPickerSheet(
                store: store,
                movingListId: list.id,
                initialSelection: list.parentId
            ) { newParent in
                Task { do { try await store.moveList(list.id, toParent: newParent) } catch { operationError = error.localizedDescription } }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(
                store: store,
                autoListPrefs: autoListPrefs,
                listViewPrefs: listViewPrefs,
                calendarPreferences: calendarPreferences
            )
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showingEditLists) {
            EditListsSheet(store: store, autoListPrefs: autoListPrefs)
        }
        .sheet(isPresented: $importingTable, onDismiss: openImportedTable) {
            DatabaseTableImportSheet(store: store) { importedTable = $0 }
        }
        .modifier(MarkdownFileImporter(selecting: $choosingMarkdownFile, store: store) { detailItem = $0 })
        .modifier(MarkdownFolderPicker(selecting: $choosingMarkdownFolder, store: store) { detailItem = $0 })
        .sheet(item: $captureTarget) { target in
            QuickCaptureSheet(
                store: store,
                defaultListId: target.listId,
                defaultSection: target.section,
                defaultNewItemType: effectiveDefaultNewItemType,
                onOpenCreatedItem: { detailItem = $0 }
            )
        }
        .itemDetailCover(
            item: $detailItem,
            store: store,
            onBeginMove: beginMove,
            onBeginDocumentLink: beginDocumentLink
        )
    }

    // MARK: - Bottom search controls

    private var showsSidebarControls: Bool { usesSplitView && sizeClass == .regular }
    private var sidebarControlSize: CGFloat {
        if ListsDensity.usesSpatialControls { return 60 }
        return ListsDensity.usesMacControls ? 32 : (showsSidebarControls ? 52 : 64)
    }

    private var bottomSearchControls: some View {
        HStack(spacing: 12) {
            #if targetEnvironment(macCatalyst)
            Button("New List", systemImage: "folder.badge.plus") { showingNewList = true }
                .buttonStyle(.plain)
                .lineLimit(1)
                .accessibilityIdentifier("sidebar.footer.new")
            Spacer(minLength: 0)
            #else
            if !isSearchActive {
                Button("Search", systemImage: "magnifyingglass", action: activateSearch)
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    #if os(visionOS)
                    .buttonStyle(.plain)
                    #endif
                    .frame(width: sidebarControlSize, height: sidebarControlSize)
                    .floatingSurface(in: Circle(), interactive: true)
                    .accessibilityIdentifier("sidebar.search.open")
                Spacer(minLength: 0)
            }
            #endif
            bottomSearchAccessory
        }
    }

    @ViewBuilder
    private var bottomSearchAccessory: some View {
        if isSearchActive {
            Button(action: cancelSearch) {
                Image(systemName: "xmark")
                    .font(.body)
            }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Search")
                .frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize)
                .floatingSurface(in: Circle())
                .accessibilityIdentifier("sidebar.search.close")
        } else {
            FloatingAddButton(
                tint: hoveredListTint ?? defaultCaptureListColor,
                accessibilityLabel: showsSidebarControls ? "Quick Add to \(defaultCaptureList?.name ?? "Inbox")" : "New Item",
                size: sidebarControlSize,
                isSidebarShortcut: showsSidebarControls,
                action: startDefaultCapture,
                onDragChanged: { location in
                    let id = listsBridge.highlightListUnderFAB(globalPoint: location)
                    if hoveredListId != id { hoveredListId = id }
                },
                onDragEnded: { location in
                    if let listId = listsBridge.listIdUnderFAB(globalPoint: location) {
                        captureTarget = CaptureTarget(listId: listId, section: nil)
                    }
                    listsBridge.cancelFABDragCue()
                    hoveredListId = nil
                },
                onDragCancelled: {
                    listsBridge.cancelFABDragCue()
                    hoveredListId = nil
                },
                isInteracting: $fabIsInteracting
            )
                .opacity(defaultCaptureList == nil ? 0.4 : 1)
                .allowsHitTesting(defaultCaptureList != nil)
        }
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { searchText },
            set: { newValue in
                searchText = newValue
                searchScope = nil
            }
        )
    }

    private func activateSearch() {
        isSearchActive = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            searchFieldFocused = true
        }
    }

    private func cancelSearch() {
        searchFieldFocused = false
        searchText = ""
        searchScope = nil
        isSearchActive = false
    }

    private func startDefaultCapture() {
        if let id = defaultCaptureList?.id {
            captureTarget = CaptureTarget(listId: id, section: nil)
        }
    }

    private var isDestinationModeActive: Bool {
        moveSession.isActive || documentLinkSession.isActive
    }

    private func beginMove(_ item: Item) {
        documentLinkSession.cancel()
        moveSession.begin(item: item)
    }

    private func beginDocumentLink(_ source: DocumentLinkSource) {
        moveSession.cancel()
        cancelSearch()
        documentLinkSession.begin(source: source)
    }

    // MARK: - List body

    private var sidebarList: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    pinnedTilesStack
                        .padding(.horizontal, ListsDensity.sidebarInset)
                        .padding(.top, 8)
                        .padding(.bottom, 16)

                    myListsHeader
                        .padding(.horizontal, ListsDensity.sidebarInset * 2)
                        .padding(.bottom, 6)

                    SidebarListsCollectionView(
                        store: store,
                        lists: store.lists,
                        collapsed: collapsed,
                        deletedCount: deletedCount,
                        isMoveMode: isDestinationModeActive,
                        selectedDestination: highlightedRow,
                        bridge: listsBridge,
                        measuredHeight: $sidebarListsHeight,
                        onTapList: { select(.list($0.id)) },
                        onToggleCollapse: { toggleCollapsed($0) },
                        onTapRecentlyDeleted: { select(.recentlyDeleted) },
                        onNewSubList: { newSubListParent = $0 },
                        onMoveTo: { movingList = $0 },
                        onEditList: { editingList = $0 },
                        onDeleteList: { id in Task { do { try await store.softDeleteList(id) } catch { operationError = error.localizedDescription } } }
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ListsDensity.sidebarInset)
                }
                .background {
                    GeometryReader { contentProxy in
                        Color.clear.preference(
                            key: SidebarContentHeightKey.self,
                            value: contentProxy.size.height
                        )
                    }
                }
                .padding(.bottom, sidebarBottomScrollPadding)
            }
            .onAppear { sidebarViewportHeight = proxy.size.height }
            .onChange(of: proxy.size.height) { _, newValue in
                sidebarViewportHeight = newValue
            }
            .onPreferenceChange(SidebarContentHeightKey.self) { height in
                sidebarContentHeight = height
            }
            .scrollDisabled(fabIsInteracting)
        }
    }

    private var sidebarBottomScrollPadding: CGFloat {
        if isDestinationModeActive { return 16 }
        return sidebarContentHeight > sidebarViewportHeight ? Self.bottomControlsScrollClearance : 0
    }

    /// "My Lists" section header — title + add button. The old pencil reorder
    /// toggle is gone: lists now reorder via long-press drag, like items, so
    /// there's no edit mode to enter.
    private var myListsHeader: some View {
        HStack(spacing: 12) {
            Text("My Lists")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            if !ListsDensity.usesMacControls && !isDestinationModeActive {
                Button { showingNewList = true } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(.label), Color(.systemFill))
                        .accessibilityLabel("New List")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sidebar.list.new")
            }
        }
    }

    private func toggleCollapsed(_ id: String) {
        if collapsed.contains(id) {
            collapsed.remove(id)
        } else {
            collapsed.insert(id)
        }
        Self.saveCollapsed(collapsed)
    }

    /// Auto-list tiles + Tags pseudo-tile — rendered as a freestanding VStack
    /// of colored tiles, NOT wrapped in a List section. This avoids the
    /// insetGrouped section's corner mask creating "black cuts" at the
    /// top/bottom edges of the tile block.
    @ViewBuilder
    private var unpinnedDestinations: some View {
        ForEach(autoListPrefs.unpinned) { smartList in
            Button(smartList.displayName, systemImage: smartList.iconName) {
                select(.unpinned(smartList))
            }
            .accessibilityIdentifier("sidebar.unpinned.\(smartList.rawValue)")
        }
    }

    private var pinnedTilesStack: some View {
        LazyVGrid(
            columns: pinnedTileColumns,
            spacing: 8
        ) {
            ForEach(autoListPrefs.visible) { smartList in
                pinnedTileButton(smartList)
            }

        }
    }

    private var pinnedTileColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            [GridItem(.flexible())]
        } else {
            [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ]
        }
    }

    @ViewBuilder
    private func pinnedTileButton(_ smartList: SmartList) -> some View {
        let selected = highlightedRow == .smart(smartList)
        let button = Button {
            select(.smart(smartList))
        } label: {
            SmartListTile(
                smartList: smartList,
                count: autoListPrefs.showTileCounts && smartList != .completed ? tileCount(for: smartList) : 0,
                isSelected: selected
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sidebar.smartlist.\(smartList.rawValue)")

        if isDestinationModeActive {
            button
        } else {
            button.contextMenu {
                Button {
                    autoListPrefs.setHidden(smartList, true)
                } label: {
                    Label("Unpin", systemImage: "pin.slash")
                }
                .accessibilityIdentifier("sidebar.unpin.\(smartList.rawValue)")
            }
        }
    }

    // MARK: - Collapse persistence

    private static func loadCollapsed() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: collapsedDefaultsKey) ?? [])
    }

    private static func saveCollapsed(_ value: Set<String>) {
        UserDefaults.standard.set(Array(value).sorted(), forKey: collapsedDefaultsKey)
    }

    // MARK: - Helpers

    /// Count shown on a pinned tile, following the same visibility preferences
    /// as the screen the tile opens.
    private func tileCount(for smartList: SmartList) -> Int {
        let prefsKey = "smart:\(smartList.rawValue)"
        return SmartListTileCount.count(
            for: smartList,
            lists: store.lists,
            items: store.items,
            showCompleted: listViewPrefs.showCompleted(for: prefsKey),
            showOverdue: listViewPrefs.showOverdue(for: prefsKey),
            showPastEvents: listViewPrefs.showPastEvents(for: prefsKey),
            sortMode: listViewPrefs.sort(for: prefsKey),
            sortDirection: listViewPrefs.sortDirection(for: prefsKey)
        )
    }

    private var deletedCount: Int {
        store.recentlyDeletedItemRoots.count + store.recentlyDeletedListRoots.count + store.recentlyDeletedFiles.count
    }

    /// Tint passed to the FAB. `nil` = neutral Liquid Glass (default on
    /// the sidebar). When the user drags the FAB over a list row, the
    /// list's color is returned so the glass picks it up live.
    private var hoveredListTint: Color? {
        guard
            let listId = hoveredListId,
            let list = store.lists.first(where: { $0.id == listId })
        else { return nil }
        return ListsTokens.listColor(list.color)
    }

    private var defaultCaptureList: ItemList? {
        autoListPrefs.resolvedDefaultCaptureList(in: store.lists)
    }

    private var defaultCaptureListColor: Color? {
        defaultCaptureList.map { ListsTokens.listColor($0.color) }
    }

    private var effectiveDefaultNewItemType: Item.ItemType {
        autoListPrefs.defaultNewItemType
    }

    private var availableItems: [Item] {
        store.items
    }

}


/// System search owns the symbols, clear/cancel controls, spacing and dictation.
struct LibrarySearchPresentation: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    @FocusState.Binding var focused: Bool
    var prompt: LocalizedStringKey = "Search"

    func body(content: Content) -> some View {
        // Gate only the navigation search preference. The list stays mounted,
        // retaining its scroll, hierarchy and capture state on open/close.
        content.overlay {
            if isPresented {
                Color.clear.frame(height: 0)
                    .searchable(text: $text, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
                    .searchFocused($focused)
                    .searchDictationBehavior(.inline(activation: .onSelect))
                    #if !os(visionOS)
                    .background { LibrarySearchNavigationPlacement().frame(width: 0, height: 0) }
                    #endif
            }
        }
    }
}

#if !os(visionOS)
/// Keep native search in the current navigation bar when the software keyboard opens.
/// SwiftUI's drawer placement alone still allows UIKit toolbar integration.
private struct LibrarySearchNavigationPlacement: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.configure() }
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) { controller.restore() }

    final class Controller: UIViewController {
        private weak var item: UINavigationItem?
        private var previous: (UINavigationItem.SearchBarPlacement, Bool)?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); configure() }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); configure() }

        func configure() {
            guard let owner = navigationController?.topViewController,
                  let ownerView = owner.viewIfLoaded, view.isDescendant(of: ownerView),
                  owner.navigationItem.searchController != nil else { return }
            let next = owner.navigationItem
            if item !== next {
                restore()
                item = next
                previous = (next.preferredSearchBarPlacement, next.searchBarPlacementAllowsToolbarIntegration)
            }
            if next.searchBarPlacementAllowsToolbarIntegration { next.searchBarPlacementAllowsToolbarIntegration = false }
            if next.preferredSearchBarPlacement != .stacked { next.preferredSearchBarPlacement = .stacked }
        }
        func restore() {
            if let item, let previous {
                item.preferredSearchBarPlacement = previous.0
                item.searchBarPlacementAllowsToolbarIntegration = previous.1
            }
            item = nil; previous = nil
        }
    }
}
#endif
