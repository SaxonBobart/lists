import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The draft owns the editor selection and temporary media. Changing type
/// or scrolling the title section off screen must not discard either one.
@MainActor @Observable
final class CaptureEditingSession {
    let id = UUID()
    let attachments = CaptureAttachmentDraft()
    var selection: DocumentLinkEditorSelection?
    var restoreFocus: DocumentEditorFocusTarget?
    var showingLinks = false
    var showingPhotos = false
    var showingFiles = false
    var showingSources = false
    var transfer: Transfer?
    var failure: String?

    struct Transfer: Identifiable {
        enum Content {
            case image(Data)
            case files([URL])
            case photos([PhotosPickerItem])
        }
        let id = UUID()
        let content: Content
    }

    func requestLink(_ selected: DocumentLinkEditorSelection) {
        selection = selected
        restoreFocus = selected.focusTarget
        showingLinks = true
    }

    func requestAttachment(_ selected: DocumentLinkEditorSelection, image: Data?) {
        selection = selected
        restoreFocus = selected.focusTarget
        if let image { transfer = Transfer(content: .image(image)) }
        else { showingSources = true }
    }

    func attachmentMenu(bridge: DocumentFocusBridge) -> UIMenu {
        func action(_ title: String, _ symbol: String, id: String, photos: Bool) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol),
                     identifier: UIAction.Identifier(id)) { [weak self, weak bridge] _ in
                guard let self, let bridge, let editor = bridge.bodyView else { return }
                let source = editor.textStorage.string
                let range = DocumentMarkdownLinkBuilder.validSelection(editor.selectedRange, in: source)
                selection = DocumentLinkEditorSelection(range: range, selectedText: (source as NSString).substring(with: range))
                restoreFocus = selection?.focusTarget
                bridge.endEditing()
                if photos { showingPhotos = true } else { showingFiles = true }
            }
        }
        return UIMenu(children: [
            action("Photos and Videos", "photo.on.rectangle", id: "quickcapture.attachment.photos", photos: true),
            action("Attach Files", "folder", id: "quickcapture.attachment.files", photos: false)
        ])
    }

    func restore(_ bridge: DocumentFocusBridge) {
        guard let target = restoreFocus else { return }
        selection = nil
        restoreFocus = nil
        bridge.focusEditor(target)
    }
}

struct CaptureEditingTools: ViewModifier {
    @Binding var draft: QuickCaptureDraft
    @Bindable var session: CaptureEditingSession
    let bridge: DocumentFocusBridge
    let store: ItemStore
    @State private var photos: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .onAppear { configureAttachmentMenu() }
            .onChange(of: session.id) { configureAttachmentMenu() }
            .onDisappear { bridge.attachmentMenu = nil }
            .sheet(isPresented: $session.showingLinks, onDismiss: { session.restore(bridge) }) {
                if let selection = session.selection {
                    DocumentLinkPickerSheet(
                        selection: selection, currentItemId: session.id, items: store.items,
                        lists: store.lists,
                        onPreview: { target, selection in
                            guard let link = target.markdown(from: draft.makeItem(), items: store.items,
                                                             lists: store.lists, fileNames: store.documentFileNamesById) else {
                                session.showingLinks = false
                                session.failure = "This preview is no longer available."
                                return
                            }
                            insert(DocumentMarkdownLinkBuilder.blockReplacement(selection, in: draft.notes, markdown: link))
                        },
                        onCancel: { session.showingLinks = false },
                        onDocument: { target, heading, selection in
                            let destination = DocumentMarkdownIndex.portableDestination(
                                from: draft.makeItem(), to: target, heading: heading?.anchor,
                                lists: store.lists, documentFileNames: store.documentFileNamesById)
                            let label = selection.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
                                .nilIfEmpty ?? heading?.title ?? target.title.nilIfEmpty ?? "Untitled"
                            let link = DocumentMarkdownLinkBuilder.markdownLink(label: label, destination: destination)
                            insert(DocumentMarkdownLinkBuilder.replacement(selection, in: draft.notes, insertedMarkdown: link))
                        },
                        onURL: { label, url, selection in
                            insert(DocumentMarkdownLinkBuilder.replacement(selection, in: draft.notes, label: label, url: url))
                        })
                }
            }
            .confirmationDialog("Add Attachment", isPresented: $session.showingSources) {
                Button("Photos and Videos") { session.showingPhotos = true }
                    .accessibilityIdentifier("quickcapture.attachment.photos")
                Button("Attach Files") { session.showingFiles = true }
                    .accessibilityIdentifier("quickcapture.attachment.files")
                Button("Cancel", role: .cancel) { session.restore(bridge) }
                    .accessibilityIdentifier("quickcapture.attachment.cancel")
            }
            .photosPicker(isPresented: $session.showingPhotos, selection: $photos,
                          matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .onChange(of: photos) {
                guard !photos.isEmpty else { return }
                session.transfer = .init(content: .photos(photos))
                photos = []
            }
            .onChange(of: session.showingPhotos) {
                if !session.showingPhotos && photos.isEmpty && session.transfer == nil { session.restore(bridge) }
            }
            .fileImporter(isPresented: $session.showingFiles, allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): session.transfer = .init(content: .files(urls))
                case .failure(let error):
                    session.failure = error.localizedDescription
                    session.restore(bridge)
                }
            } onCancellation: { session.restore(bridge) }
            .task(id: session.transfer?.id) {
                if let transfer = session.transfer { await stage(transfer) }
            }
            .overlay {
                if session.transfer != nil {
                    ProgressView("Adding attachments…")
                        .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
            .alert("Couldn’t Add Attachment", isPresented: Binding(
                get: { session.failure != nil }, set: { if !$0 { session.failure = nil } }
            )) {
                Button("OK", role: .cancel) { session.failure = nil }
                    .accessibilityIdentifier("quickcapture.attachment.error.dismiss")
            } message: { Text(session.failure ?? "") }
    }

    private func configureAttachmentMenu() {
        bridge.attachmentMenu = { [weak session, weak bridge] in
            guard let session, let bridge else { return UIMenu(children: []) }
            return session.attachmentMenu(bridge: bridge)
        }
    }

    private func insert(_ replacement: DocumentMarkdownLinkBuilder.Replacement) {
        bridge.replaceBody(replacement.body)
        draft.notes = replacement.body
        session.restoreFocus = replacement.focusTarget
        session.showingLinks = false
    }

    private func stage(_ transfer: CaptureEditingSession.Transfer) async {
        defer { session.transfer = nil }
        guard let selection = session.selection else { return }
        let attachments = session.attachments
        let item = draft.makeItem()
        let lists = store.lists
        var inserted: [String] = []
        var failures: [String] = []
        switch transfer.content {
        case .files(let urls):
            for url in urls {
                guard !Task.isCancelled else { return }
                do { inserted.append(try await attachments.stage(file: url, item: item, lists: lists)) }
                catch { failures.append(error.localizedDescription) }
            }
        case .image(let data):
            do { inserted.append(try await attachments.stage(image: data, item: item, lists: lists)) }
            catch { failures.append(error.localizedDescription) }
        case .photos(let items):
            for photo in items {
                guard !Task.isCancelled else { return }
                do {
                    guard let file = try await photo.loadTransferable(type: MarkdownPickedFile.self) else {
                        throw AttachmentStorageError.emptyData
                    }
                    defer { try? FileManager.default.removeItem(at: file.url) }
                    let label = photo.supportedContentTypes.contains { $0.conforms(to: .image) } ? "Photo" : "Video"
                    inserted.append(try await attachments.stage(file: file.url, label: label, item: item, lists: lists))
                } catch { failures.append(error.localizedDescription) }
            }
        }
        guard !Task.isCancelled else { return }
        if !inserted.isEmpty {
            insert(DocumentMarkdownLinkBuilder.blockReplacement(
                selection, in: draft.notes, markdown: inserted.joined(separator: "\n\n")))
        }
        if !failures.isEmpty { session.failure = failures.joined(separator: "\n") }
        session.restore(bridge)
    }
}
