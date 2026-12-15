import SwiftUI
import UIKit

/// Defer a request while another surface owns the window. In particular an
/// alert tap must not replace a draft, a document picker or a pending move.
struct LibraryPresentation: ViewModifier {
    let store: ItemStore
    let choosingDestination: Bool
    let beginMove: (Item) -> Void
    let beginLink: (DocumentLinkSource) -> Void
    let openPage: (LibraryPage) -> Void

    @Environment(LibraryOpenings.self) private var openings: LibraryOpenings?
    @Environment(\.scenePhase) private var phase
    @State private var notice: LibraryOpenings.Notice?
    @State private var document: Document?

    private struct Document: Identifiable {
        let item: Item
        let heading: String?
        var id: UUID { item.id }
    }

    func body(content: Content) -> some View {
        content
            .modifier(LibraryRequestReceiver(
                store: store,
                enabled: !choosingDestination && document == nil && notice == nil && openings?.notice == nil,
                openDocument: present, openPage: openPage))
            .background {
                if let openings, phase == .active, !choosingDestination, document == nil,
                   notice == nil, let warning = openings.notice {
                    WhenFrontmost {
                        guard openings.notice == warning else { return }
                        notice = warning
                    }.id(warning)
                }
            }
            .fullScreenCover(item: $document) { page in
                ItemDetailSheet(item: page.item, store: store, initialHeading: page.heading,
                                onBeginMove: { document = nil; beginMove($0) },
                                onBeginDocumentLink: { document = nil; beginLink($0) })
            }
            .alert(notice?.title ?? "Item Unavailable", isPresented: Binding(
                get: { notice != nil },
                set: { shown in
                    if !shown {
                        if openings?.notice == notice { openings?.clearNotice() }
                        notice = nil
                    }
                }
            ), presenting: notice) { issue in
                if let id = issue.itemID, let current = store.item(id), current.deletedAt == nil {
                    Button("Open Current Item") { openings?.request(.document(id, heading: nil)) }
                        .accessibilityIdentifier("library.notice.open")
                }
                Button("OK", role: .cancel) {}
                    .accessibilityIdentifier("library.notice.dismiss")
            } message: { issue in
                Text(issue.message)
            }
    }

    private func present(_ id: UUID, heading: String?) {
        guard let item = store.item(id), item.deletedAt == nil,
              store.lists.contains(where: { $0.id == item.listId && $0.deletedAt == nil }) else {
            notice = .unavailable
            return
        }
        document = Document(item: item, heading: heading)
    }
}

/// The root and a presented document can both accept a shortcut. Only the
/// frontmost page takes it. Another sheet or a move keeps the request queued.
struct LibraryRequestReceiver: ViewModifier {
    let store: ItemStore
    let enabled: Bool
    let openDocument: (UUID, String?) -> Void
    let openPage: (LibraryPage) -> Void

    @Environment(LibraryOpenings.self) private var openings: LibraryOpenings?
    @Environment(\.scenePhase) private var phase
    @Environment(\.preferredCaptureList) private var preferredCaptureList
    @State private var draft: Capture?

    private struct Capture: Identifiable {
        let id = UUID()
        let listID: String
        let kind: Item.ItemType
    }

    func body(content: Content) -> some View {
        content
            .background {
                if enabled, phase == .active, draft == nil, let openings, let request = openings.pending {
                    WhenFrontmost {
                        guard let destination = openings.take(request.id) else { return }
                        switch destination {
                        case .document(let id, let heading): openDocument(id, heading)
                        case .page(let page): openPage(page)
                        case .capture(let kind):
                            guard let id = preferredCaptureList ?? store.defaultCaptureListId else {
                                openings.warn(.noLists)
                                return
                            }
                            draft = Capture(listID: id, kind: kind)
                        }
                    }.id(request.id)
                }
            }
            .sheet(item: $draft) { capture in
                QuickCaptureSheet(store: store, defaultListId: capture.listID, defaultNewItemType: capture.kind,
                                  onOpenCreatedItem: { openings?.request(.document($0.id, heading: nil)) })
            }
    }
}

extension EnvironmentValues {
    @Entry var preferredCaptureList: String?
}

/// This zero-content observer exists only for an outstanding request. It
/// checks the actual window it was mounted in, including on an external
/// screen. Waiting ends as soon as the request changes or the view leaves.
struct WhenFrontmost: UIViewRepresentable {
    var waitForTextInput = false
    var perform: @MainActor () -> Void
    func makeUIView(context: Context) -> Observer {
        let view = Observer()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Observer, context: Context) {
        view.waitForTextInput = waitForTextInput
        view.perform = perform
    }
    static func dismantleUIView(_ view: Observer, coordinator: ()) { view.cancel() }

    final class Observer: UIView {
        var waitForTextInput = false
        var perform: (@MainActor () -> Void)?
        private var delivery: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            cancel()
            guard window != nil else { return }
            delivery = Task { @MainActor [weak self] in
                await Task.yield()
                while let self, !Task.isCancelled, self.window != nil {
                    if self.isFrontmost {
                        self.perform?()
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
            }
        }

        private var isFrontmost: Bool {
            guard var top = window?.rootViewController else { return false }
            while let presented = top.presentedViewController { top = presented }
            guard !top.isBeingPresented, !top.isBeingDismissed, top.transitionCoordinator == nil,
                  let visible = top.viewIfLoaded else { return false }
            return isDescendant(of: visible) && (!waitForTextInput || !hasTextInput(visible))
        }

        private func hasTextInput(_ view: UIView) -> Bool {
            if view.isFirstResponder, view is UITextInput { return true }
            return view.subviews.contains { hasTextInput($0) }
        }

        func cancel() { delivery?.cancel(); delivery = nil }
    }
}
