import SwiftUI

/// Full-screen detail router for existing items.
///
/// Tasks, notes, and events open as a document page (`ItemDocumentView`) with
/// breadcrumb navigation registered at the stack root.
struct ItemDetailSheet: View {
    let originalItem: Item
    let store: ItemStore
    let initialHeading: String?
    let initialEditorFocus: DocumentEditorFocusTarget?
    let onBeginMove: ((Item) -> Void)?
    let onBeginDocumentLink: ((DocumentLinkSource) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    init(
        item: Item,
        store: ItemStore,
        initialHeading: String? = nil,
        initialEditorFocus: DocumentEditorFocusTarget? = nil,
        onBeginMove: ((Item) -> Void)? = nil,
        onBeginDocumentLink: ((DocumentLinkSource) -> Void)? = nil
    ) {
        self.originalItem = item
        self.store = store
        self.initialHeading = initialHeading
        self.initialEditorFocus = initialEditorFocus
        self.onBeginMove = onBeginMove
        self.onBeginDocumentLink = onBeginDocumentLink
    }

    var body: some View { documentStack }

    private var documentStack: some View {
        NavigationStack(path: $path) {
            ItemDocumentView(
                item: originalItem,
                store: store,
                path: $path,
                initialHeading: initialHeading,
                initialEditorFocus: initialEditorFocus,
                onBeginMove: moveHandler,
                onBeginDocumentLink: linkHandler
            )
            // Single registration at the stack root so breadcrumb jumps work
            // from any depth. A per-page destination would collide by type.
            .navigationDestination(for: BreadcrumbDestination.self) { destination in
                if let item = store.items.first(where: { $0.id == destination.id && $0.deletedAt == nil }) {
                    ItemDocumentView(
                        item: item,
                        store: store,
                        path: $path,
                        trail: destination.trail,
                        initialHeading: destination.heading,
                        onBeginMove: moveHandler,
                        onBeginDocumentLink: linkHandler
                    )
                }
            }
            .navigationDestination(for: DocumentListDestination.self) { destination in
                if let list = destination.resolve(in: store.lists) {
                    collection(.list(list, destination))
                } else {
                    ContentUnavailableView("View Unavailable", systemImage: "list.bullet")
                }
            }
            .navigationDestination(for: LibraryPage.self) { page in
                collection(.page(page))
            }
        }
    }

    private func collection(_ destination: LinkedCollectionPage.Destination) -> some View {
        LinkedCollectionPage(store: store, destination: destination,
                             beginMove: moveHandler, beginLink: linkHandler, leave: { dismiss() })
            .modifier(LibraryRequestReceiver(store: store, enabled: true, openDocument: { id, heading in
                guard let item = store.item(id), item.deletedAt == nil else { return }
                path.append(BreadcrumbDestination(id: id, heading: heading))
            }, openPage: { path.append($0) }))
    }

    private var moveHandler: ((Item) -> Void)? {
        onBeginMove.map { begin in
            { item in
                dismiss()
                begin(item)
            }
        }
    }

    private var linkHandler: ((DocumentLinkSource) -> Void)? {
        onBeginDocumentLink.map { begin in
            { source in
                dismiss()
                begin(source)
            }
        }
    }
}

/// Keep the real list and its pull-down browser inside this document's
/// navigation stack. Library-wide moves and link picking belong to the same
/// outer session that presented the document.
private struct LinkedCollectionPage: View {
    enum Destination {
        case list(ItemList, DocumentListDestination)
        case page(LibraryPage)
    }

    let store: ItemStore
    let destination: Destination
    let beginMove: ((Item) -> Void)?
    let beginLink: ((DocumentLinkSource) -> Void)?
    let leave: () -> Void

    @Environment(\.attachmentMoveSession) private var outerMoveSession
    @State private var preferences = AutoListPreferences()
    @Environment(CalendarPreferences.self) private var libraryCalendar: CalendarPreferences?
    @State private var fallbackCalendar = CalendarPreferences()
    private var calendar: CalendarPreferences { libraryCalendar ?? fallbackCalendar }
    @State private var hierarchy = ListHierarchyRevealSession()
    @State private var moves = ItemMoveSession()
    @State private var links = DocumentLinkSession()

    var body: some View {
        ListHierarchyRevealHost(session: hierarchy, store: store) {
            switch destination {
            case .list(let list, let opening):
                ListDetailView(store: store, list: list, autoListPrefs: preferences,
                               calendarPreferences: calendar, moveSession: moves,
                               documentLinkSession: links, openingView: opening)
            case .page(let page):
                LibraryPageView(page: page, store: store, defaultNewItemType: preferences.defaultNewItemType,
                                calendarPreferences: calendar, moveSession: moves, documentLinkSession: links)
            }
        }
        .onChange(of: moves.isActive) {
            guard moves.isActive else { return }
            if let item = moves.movingItem(in: store), let beginMove {
                moves.cancel()
                beginMove(item)
            } else if let file = moves.movingFile(in: store), let outerMoveSession {
                moves.cancel()
                outerMoveSession.begin(file: file)
                leave()
            }
        }
        .onChange(of: links.isActive) {
            if let source = links.source, let beginLink { beginLink(source) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if moves.isActive { MoveShelfView(session: moves, store: store) }
            if links.isActive && beginLink == nil { DocumentLinkShelfView(session: links, store: store) }
        }
    }
}
