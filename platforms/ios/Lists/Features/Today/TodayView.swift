import SwiftUI

struct TodayView: View {
    let store: ItemStore
    let defaultNewItemType: Item.ItemType
    let moveSession: ItemMoveSession
    let documentLinkSession: DocumentLinkSession

    @Environment(\.preferredCaptureList) private var preferredCaptureList
    private var captureListID: String? { preferredCaptureList ?? store.defaultCaptureListId }

    @State private var captureTarget: CaptureTarget?
    @State private var fabIsInteracting = false
    @State private var lingeringIds: Set<UUID> = []
    @State private var prefs = ListViewPreferences()
    @State private var detailItem: Item?
    @State private var rowMutationError: String?

    private let smartList: SmartList = .today
    private var prefsKey: String { "smart:\(smartList.rawValue)" }
    private var tint: Color { ListsTokens.smartColor(smartList) }
    @Environment(\.scenePhase) private var phase
    @State private var date = Date.now

    var body: some View {
        let groups = snapshotGroups
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if groups.isEmpty {
                TodayEmptyView()
            } else {
                SmartListCollectionView(
                    store: store,
                    moveSession: moveSession,
                    documentLinkSession: documentLinkSession,
                    prefs: prefs,
                    groups: groups,
                    showsTodaySource: true,
                    onToggleItem: { toggleAndLinger($0) },
                    onSoftDeleteItem: { id in
                        Task {
                            do {
                                try await store.softDelete(id)
                            } catch {
                                rowMutationError = error.localizedDescription
                            }
                        }
                    },
                    onMutationFailure: { rowMutationError = $0 },
                    onShowItemDetail: openOrLink
                )
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if !isDestinationModeActive {
                FloatingAddButton(
                    tint: tint,
                    action: {
                        if let id = captureListID {
                            captureTarget = CaptureTarget(listId: id, section: nil)
                        }
                    },
                    isInteracting: $fabIsInteracting
                )
                .opacity(captureListID == nil ? 0.4 : 1)
                .allowsHitTesting(captureListID != nil)
                .bottomControlPlacement()
            }
        }
        #if os(visionOS)
        .navigationTitle("Today · \(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
        #else
        .navigationTitle("Today")
        .navigationSubtitle(Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide))))
        #endif
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            date = .now
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { date = .now }
        }
        .navigationBarTitleDisplayMode(.large)
        .navigationBarTitleColor(tint)
        .tint(tint)
        .toolbar {
            if !documentLinkSession.isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    todayMenu
                }
            }
        }
        .sheet(item: $captureTarget) { target in
            QuickCaptureSheet(
                store: store,
                defaultListId: target.listId,
                defaultSection: target.section,
                defaultNewItemType: defaultNewItemType,
                initialSmartList: .today,
                onOpenCreatedItem: { detailItem = $0 }
            )
        }
        .itemDetailCover(
            item: $detailItem,
            store: store,
            onBeginMove: beginMove,
            onBeginDocumentLink: beginDocumentLink
        )
        .itemMutationErrorAlert($rowMutationError)
    }

    // MARK: - Snapshot

    private var snapshotGroups: [SmartListGroup] {
        let visible = store.items(for: smartList, showCompleted: prefs.showCompleted(for: prefsKey),
                                  lingering: lingeringIds)
            .sortedBy(prefs.sort(for: prefsKey), direction: prefs.sortDirection(for: prefsKey))
        return Self.groups(for: TodaySmartListSections.split(visible, lingering: lingeringIds),
                           showingOverdue: prefs.showOverdue(for: prefsKey))
    }

    static func groups(for sections: TodaySmartListSections, showingOverdue: Bool) -> [SmartListGroup] {
        var groups: [SmartListGroup] = []
        if showingOverdue && !sections.overdue.isEmpty {
            var rows: [SmartListRow] = [.sectionTitle(id: "today.overdue", text: "Overdue", isOverdue: true)]
            rows.append(contentsOf: sections.overdue.map { .item(id: $0.id, indent: 0) })
            groups.append(SmartListGroup(id: "today.overdue", rows: rows))
        }
        if !sections.today.isEmpty {
            var rows: [SmartListRow] = []
            if !groups.isEmpty { rows.append(.sectionTitle(id: "today.today", text: "Today", isOverdue: false)) }
            rows.append(contentsOf: sections.today.map { .item(id: $0.id, indent: 0) })
            groups.append(SmartListGroup(id: "today.today", rows: rows))
        }
        return groups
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

    private func beginMove(_ item: Item) {
        documentLinkSession.cancel()
        moveSession.begin(item: item)
    }

    private func beginDocumentLink(_ source: DocumentLinkSource) {
        moveSession.cancel()
        documentLinkSession.begin(source: source)
    }

    @ViewBuilder
    private var todayMenu: some View {
        Menu {
            ClipboardUndoButton()
            Button {
                showCompletedBinding.wrappedValue.toggle()
            } label: {
                Label(
                    showCompletedBinding.wrappedValue ? "Hide Completed Items" : "Show Completed Items",
                    systemImage: showCompletedBinding.wrappedValue ? "eye.slash" : "eye"
                )
            }
            .accessibilityIdentifier("today.menu.showCompleted")
            Toggle(isOn: showOverdueBinding) {
                Label("Show Overdue", systemImage: "exclamationmark.triangle")
            }
            .accessibilityIdentifier("today.menu.showOverdue")
        } label: {
            Label("View Options", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        .accessibilityIdentifier("today.menu")
    }

    private var showCompletedBinding: Binding<Bool> {
        Binding(
            get: { prefs.showCompleted(for: prefsKey) },
            set: { prefs.setShowCompleted($0, for: prefsKey) }
        )
    }

    private var showOverdueBinding: Binding<Bool> {
        Binding(
            get: { prefs.showOverdue(for: prefsKey) },
            set: { prefs.setShowOverdue($0, for: prefsKey) }
        )
    }

    private func toggleAndLinger(_ item: Item) {
        ItemCompletionLinger.toggle(
            item,
            store: store,
            showCompleted: prefs.showCompleted(for: prefsKey),
            lingeringIds: $lingeringIds,
            startLinger: startLinger,
            onFailure: { rowMutationError = $0 }
        )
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
}
