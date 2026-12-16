import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import VisionKit
import QuickLook
import ImageIO

/// A live-editing document with a compact inline property toolbar between its
/// title and Markdown body. Title/body typing is debounced and flushed on
/// close; property controls reuse the existing immediate persistence bindings.
struct ItemDocumentView: View {
    let store: ItemStore
    let onBeginMove: ((Item) -> Void)?
    let onBeginDocumentLink: ((DocumentLinkSource) -> Void)?
    private let initialHeading: String?
    private let initialEditorFocus: DocumentEditorFocusTarget?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var itemUndoManager
    @Environment(\.dynamicTypeSize) private var documentDynamicTypeSize
    @Environment(\.attachmentMoveSession) private var attachmentMoveSession
    @Environment(LibraryOpenings.self) private var openings: LibraryOpenings?
    @Environment(\.scenePhase) private var scenePhase
    @State private var itemActionError: String?

    @State private var draft: Item
    @State private var editorMode: MarkdownEditorMode = .live
    /// One route sheet at a time — breadcrumb, navigator, or link picker.
    private enum ActiveSheet: Int, Identifiable { case breadcrumb, navigator, linkPicker, help, find, properties; var id: Int { rawValue } }
    private enum CopyScope: String { case selection, document }
    @State private var activeSheet: ActiveSheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsOutlineShortcut = false
    @State private var showsContentsInspector = false
    @State private var findRequest: UUID?
    @Environment(\.horizontalSizeClass) private var documentSizeClass
    @State private var showsPropertyTools = false
    @State private var navigatorOrigin: DocumentFocusBridge.ReadingPosition?
    @State private var returnPosition: DocumentFocusBridge.ReadingPosition?
    @State private var pendingNavigation: NavigatorAction?
    private enum NavigatorAction {
        case jump(DocumentOutlineTarget)
        case document(BreadcrumbDestination)
        case relative(UUID)
        case link(DocumentLinkEntry)
        case find(DocumentFindTarget)
    }
    @State private var pendingLinkSelection: DocumentLinkEditorSelection?
    @State private var replacingPreview: DocumentPreviewBlock?
    @State private var previewOrigin: DocumentFocusBridge.ReadingPosition?
    @State private var previewUndo: ItemCompletionChange?
    @State private var previewLingering: [UUID: UUID] = [:]
    @State private var previewUpdating = Set<UUID>()
    @State private var pendingAttachmentSelection: DocumentLinkEditorSelection?
    @State private var restoresAttachmentEditorFocus = true
    @State private var showingAttachmentSources = false
    @State private var showingPhotoPicker = false
    @State private var showingFileImporter = false
    @State private var choosingMarkdownExport = false
    @State private var showingCamera = false
    @State private var showingScanner = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importTask: Task<Void, Never>?
    @State private var importProgress = ""
    @State private var showingVideoCamera = false
    @State private var isImportingAttachment = false
    @State private var showingNoteIcon = false
    @State private var showingAttachmentBrowser = false
    @State private var attachmentFailureMessage: String?
    @State private var unavailableLinkMessage: String?
    @State private var quickLookURL: URL?
    /// Restored only after the link picker has fully dismissed. Keeping this
    /// separate from `pendingLinkSelection` distinguishes Cancel from Insert.
    @State private var linkSelectionToRestore: DocumentEditorFocusTarget?
    @State private var propertyVisibility = DocumentPropertyVisibility()
    @State private var editingProperty: DocumentPropertyKind?
    @State private var scheduleStart: InlineDateTimePopover.Start?
    @State private var showingListPicker = false
    @State private var showingDatabaseProperties = false
    /// Retain a value the user clears while typing so its editor doesn't
    /// disappear between deleting the previous number and entering the next.
    @State private var touchedFields = Set<UUID>()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// True while a field on this page holds the keyboard — the hide-keyboard
    /// tick only shows then (like the inline editor's Done on the list screens).
    @State private var isEditing = false
    @State private var isTableSelectionActive = false
    @State private var hasCopySelection = false
    /// The tag field is hidden until there's a tag or the quick bar's tags
    /// button reveals it; the token focuses it when revealed.
    @State private var showTagField = false
    @State private var tagFocusToken = 0
    /// The hosting stack's path, so the breadcrumb menu can push an ancestor's
    /// own document page. Nil outside a navigation stack (previews) — the
    /// breadcrumb entry just no-ops then.
    private let path: Binding<NavigationPath>?
    private let trail: DocumentTrail
    /// First-responder plumbing between the title and body text views (both
    /// UIKit representables — SwiftUI focus state can't reach them).
    @State private var focusBridge = DocumentFocusBridge()
    @State private var formatPanelSession: MarkdownFormatPanelSession?
    @State private var showsCollapsedTitle = false
    @State private var documentWidth: CGFloat = 390
    @State private var recordingPresentationID = UUID()
    @State private var didApplyInitialHeading = false
    @State private var didApplyInitialEditorFocus = false
    @State private var needsRestoredKeyboardRefresh = false

    // Sub-sheet presentation
    @State private var showSectionPicker = false
    @State private var showingDeleteConfirm = false
    @State private var persistenceOperation: PersistenceOperation?
    @State private var persistenceFailure: PersistenceFailure?
    @State private var propertyUpdateRejected = false

    private enum PersistenceOperation: Equatable {
        case toggleDone
        case delete

        var title: String {
            switch self {
            case .toggleDone: "Couldn’t Update Item"
            case .delete: "Couldn’t Delete Item"
            }
        }
    }

    private struct PersistenceFailure: Equatable {
        let operation: PersistenceOperation
        let message: String
    }

    /// Pending debounced apply for title/body keystrokes.
    @State private var applyTask: Task<Void, Never>?
    private enum PendingTextField: Hashable { case title, body }
    /// Baselines exist only for net local text edits, never live metadata.
    @State private var pendingTextBaselines: [PendingTextField: String] = [:]

    init(item: Item,
         store: ItemStore,
         path: Binding<NavigationPath>? = nil,
         trail: DocumentTrail = DocumentTrail(),
         initialHeading: String? = nil,
         initialEditorFocus: DocumentEditorFocusTarget? = nil,
         onBeginMove: ((Item) -> Void)? = nil,
         onBeginDocumentLink: ((DocumentLinkSource) -> Void)? = nil) {
        self.store = store
        self.initialHeading = initialHeading
        self.initialEditorFocus = initialEditorFocus
        self.onBeginMove = onBeginMove
        self.onBeginDocumentLink = onBeginDocumentLink
        self.path = path
        self.trail = trail
        // Navigation can hold a snapshot from before a shortcut or another
        // window edited this item. TextKit reads the draft before onAppear,
        // so even the very first keystroke must start from the live version.
        let live = store.item(item.id).flatMap { $0.deletedAt == nil ? $0 : nil }
        _draft = State(initialValue: live ?? item)
        _showTagField = State(initialValue: false)
        _propertyVisibility = State(initialValue: DocumentPropertyVisibility.load(for: item.id))
    }

    private func editingBegan(_ event: Notification) {
        guard let editor = event.object as? UIView, focusBridge.owns(editor) else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) {
            isEditing = true
        }
    }

    private func editingEnded(_ event: Notification) {
        guard let editor = event.object as? UIView, focusBridge.owns(editor) else { return }
        let leavingCell = focusBridge.bodyView.map { editor !== $0 && editor.isDescendant(of: $0) } == true
        // A second field may already have accepted input when this runs.
        // Keep title and body edits together across focus transfers. Leaving
        // a nested table cell can keep the surrounding text view focused.
        DispatchQueue.main.async {
            let stillEditing = focusBridge.isEditingDocument
            if !stillEditing || leavingCell { promotePendingTextDraft() }
            if !stillEditing { isEditing = false }
        }
    }

    private var documentContent: some View {
        ScrollViewReader { _ in
            ScrollView {
                DocumentPageContent(
                    title: titleBinding,
                    bodyText: bodyBinding,
                    tags: tagsBinding,
                    item: draft,
                    attachmentStore: store,
                    editorMode: editorMode,
                    showsLeadingControl: showsLeadingControl,
                    showTagField: showTagField,
                    tagFocusToken: tagFocusToken,
                    focusBridge: focusBridge,
                    onToggleDone: toggleDone,
                    onTitleBeginEditing: titleWillBeginEditing,
                    onRequestDocumentLink: requestDocumentLink,
                    onRequestAttachment: requestAttachment,
                    onOpenAttachment: openAttachment,
                    onOpenLink: openInlineLink,
                    onFormatRequested: showFormatPanel,
                    onTableSelectionChanged: { isActive in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            isTableSelectionActive = isActive
                        }
                    },
                    onCopySelectionChanged: { hasCopySelection = $0 },
                    showsProperties: showsProperties,
                    properties: inlineProperties,
                    previewContext: previewContext,
                    onPreviewLink: promoteLink,
                    onEditTags: revealTagField,
                    onEndEditingTags: { showTagField = false }
                )
                .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .phone ? .infinity : 784)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { documentWidth = $0 }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 46
            } action: { _, shouldShow in
                updateCollapsedTitleVisibility(shouldShow)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PendingSaveBanner(store: store)
                if propertyUpdateRejected {
                    HStack(alignment: .top, spacing: 12) {
                        Text("That property change wasn’t applied. Please try again.")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("document.property.error.message")
                        Button("Dismiss") { propertyUpdateRejected = false }
                            .accessibilityIdentifier("document.property.error.dismiss")
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground))
                    .accessibilityIdentifier("document.property.error.banner")
                }
            }
        }
        .background(ListsTokens.Background.base)
        #if !os(visionOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar { toolbarContent }
        .toolbarBackground(.visible, for: .navigationBar)
        // A keyboard can belong to another page, the inspector's search
        // field, or a sheet. Only this page's inputs own its Done button.
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification),
                   perform: editingBegan)
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification),
                   perform: editingBegan)
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification),
                   perform: editingEnded)
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidEndEditingNotification),
                   perform: editingEnded)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            refreshRestoredKeyboardIfNeeded()
            // Restoring focus can precede keyboard avoidance's final layout.
            // Recheck the current selection without changing it after that settles.
            DispatchQueue.main.async { focusBridge.revealFocusedSelection() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
            // Switching from the URL field to a table cell can resize an
            // already-visible keyboard instead of posting another did-show.
            refreshRestoredKeyboardIfNeeded()
            DispatchQueue.main.async { focusBridge.revealFocusedSelection() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            // Promote the local debounced draft before the app's inactive
            // store flush; that flush cannot see a draft still in this view.
            // Idle pages must not replay an older copy over external changes.
            promotePendingTextDraft()
        }
        .onAppear {
            refreshDocument(from: store.item(draft.id))
            normalizeEventDates()
            scrollToInitialHeadingIfNeeded()
        }
        .onChange(of: store.item(draft.id)) { _, current in
            refreshDocument(from: current)
        }
        .task(id: draft.body) {
            if draft.body.utf8.count > 640 { showsOutlineShortcut = true; return }
            if isEditing {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            showsOutlineShortcut = DocumentMarkdownIndex.outline(title: draft.title, body: draft.body).count > 1
        }
        .task {
            if let position = returnPosition {
                // The previous page's TextKit views must rejoin the window first.
                for _ in 0..<30 {
                    guard !Task.isCancelled else { return }
                    if let view = focusBridge.bodyView, view.window != nil {
                        view.window?.layoutIfNeeded()
                        restorePosition(position)
                        returnPosition = nil
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            guard !didApplyInitialEditorFocus, let initialEditorFocus else { return }
            // The returned document must mount its TextKit body/table before
            // focus is restored; cancellation leaves the captured range intact.
            for _ in 0..<30 {
                guard !Task.isCancelled else { return }
                if focusBridge.bodyView?.window != nil {
                    didApplyInitialEditorFocus = true
                    needsRestoredKeyboardRefresh = true
                    focusBridge.focusEditor(initialEditorFocus)
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        .fullScreenCover(isPresented: $showingAttachmentBrowser, onDismiss: {
            if pendingTextBaselines[.body] == nil, let live = store.item(draft.id), live.body != draft.body {
                draft.body = live.body
                focusBridge.replaceBody(live.body)
            }
            if attachmentMoveSession?.movingFileID != nil { dismiss() }
        }) {
            ItemAttachmentsSheet(references: MarkdownMediaReference.distinctReferences(in: draft.body), itemID: draft.id, store: store)
        }
        .onDisappear { finalizeAndFlush(); MarkdownPlayback.shared.stop() }
        .onChange(of: MarkdownAudioRecording.shared.session?.fileName) { previous, current in
            guard let previous, current == nil else { return }
            if let item = store.items.first(where: { $0.id == draft.id }),
               !MarkdownMediaReference.references(in: item.body).contains(where: { $0.path.hasSuffix(previous) }) {
                var body = draft.body
                for ref in MarkdownMediaReference.references(in: body).reversed() where ref.path.hasSuffix(previous) {
                    body = (body as NSString).replacingCharacters(in: ref.range, with: "")
                }
                if body != draft.body { focusBridge.replaceBody(body) }
            }
        }
        .overlay(alignment: .bottom) {
            formatPanel
        }
        .alert("Delete this item?", isPresented: $showingDeleteConfirm) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("\"\(draft.title)\" will move to Recently Deleted.")
        }
        .alert(
            persistenceFailure?.operation.title ?? "Couldn’t Update Item",
            isPresented: Binding(
                get: { persistenceFailure != nil },
                set: { if !$0 { persistenceFailure = nil } }
            )
        ) {
            Button("Try Again") { retryPersistenceOperation() }
                .accessibilityIdentifier("document.persistence.error.retry")
            Button("Keep Open", role: .cancel) {}
                .accessibilityIdentifier("document.persistence.error.dismiss")
        } message: {
            if let persistenceFailure { Text(persistenceFailure.message) }
        }
        .alert(
            "Couldn’t Add Attachment",
            isPresented: Binding(
                get: { attachmentFailureMessage != nil },
                set: { if !$0 { attachmentFailureMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(attachmentFailureMessage ?? "The file could not be imported.")
        }
        .alert(
            "Linked Item Unavailable",
            isPresented: Binding(
                get: { unavailableLinkMessage != nil },
                set: { if !$0 { unavailableLinkMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
                .accessibilityIdentifier("document.link.unavailable.dismiss")
        } message: {
            Text(unavailableLinkMessage ?? "This linked item is no longer available.")
        }
        .sheet(item: $activeSheet, onDismiss: sheetDidDismiss) { sheet in
            switch sheet {
            case .properties:
                DocumentAddPropertyPicker(fields: availablePropertyFields,
                    visible: Set(toolbarPropertyFields.map(\.rawValue)), hidden: propertyVisibility.hidden,
                    unavailable: unavailablePropertyFields, onAdd: addProperty)
            case .breadcrumb: breadcrumbSheet
            case .navigator:  navigatorSheet
            case .linkPicker: linkPickerSheet
            case .help: EditorHelpView()
            case .find: DocumentFindReplaceView(source: draft.body, onReplace: { source in
                focusBridge.replaceBody(source)
            }, onFind: { range in
                activeSheet = nil
                DispatchQueue.main.async { focusBridge.focusBody(range: range) }
            })
            }
        }
        .sheet(isPresented: $showingNoteIcon) {
            NoteIconPicker(current: draft.noteEmoji) { icon in
                applyNow(.noteEmoji(icon))
                showingNoteIcon = false
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSectionPicker) {
            SectionPickerSheet(store: store, listId: draft.listId, section: sectionBinding)
                .tint(ListsTokens.neutralControlTint)
        }
        .sheet(item: $scheduleStart, onDismiss: {
            refreshDocument(from: store.item(draft.id))
        }) { start in
            InlineDateTimePopover(item: store.item(draft.id) ?? draft, store: store, start: start)
        }
        .fullScreenCover(isPresented: $showingListPicker) {
            DocumentListHierarchyPicker(store: store, selectedListID: draft.listId) { list in
                guard list.deletedAt == nil, store.lists.contains(where: { $0.id == list.id && $0.deletedAt == nil }) else { return }
                if draft.listId != list.id {
                    applyNow(.list(list.id))
                }
                showingListPicker = false
            }
        }
    }

    // The inspector installs its own presentation and navigation scope.
    // Keep the phone stack untouched, even while an inspector is collapsed.
    @ViewBuilder private var adaptiveDocument: some View {
        #if os(visionOS)
        HStack(spacing: 0) {
            documentContent
            if showsContentsInspector {
                Divider()
                navigatorSheet.frame(width: 324)
            }
        }
        // Measure the whole workspace. Measuring the shrunken writing column
        // here would immediately close Contents as soon as it appeared.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 720 } action: { fits in
            if !fits { showsContentsInspector = false }
        }
        #else
        if UIDevice.current.userInterfaceIdiom == .phone {
            documentContent
        } else {
            documentContent
                .inspector(isPresented: $showsContentsInspector) {
                    if showsContentsInspector {
                        navigatorSheet.inspectorColumnWidth(min: 296, ideal: 324, max: 420)
                    }
                }
                .onChange(of: documentSizeClass) { _, size in
                    if size == .compact { showsContentsInspector = false }
                }
        }
        #endif
    }

    private var attachmentContent: some View {
        adaptiveDocument
        .disabled(isImportingAttachment)
        .confirmationDialog(
            "Add Attachment",
            isPresented: $showingAttachmentSources,
            titleVisibility: .visible
        ) {
            Button("Photos and Videos", systemImage: "photo.on.rectangle") { showingPhotoPicker = true }.accessibilityIdentifier("document.attachment.photos")
            #if !os(visionOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo", systemImage: "camera") { showingCamera = true }.accessibilityIdentifier("document.attachment.camera")
                Button("Record Video", systemImage: "video") {
                    if MarkdownAudioRecording.shared.session == nil { showingVideoCamera = true }
                    else { attachmentFailureMessage = "Stop and save the current recording before recording video."; restoreAttachmentSelection() }
                }.accessibilityIdentifier("document.attachment.video")
            }
            #endif
            if VNDocumentCameraViewController.isSupported {
                Button("Scan Document", systemImage: "doc.viewfinder") { showingScanner = true }.accessibilityIdentifier("document.attachment.scan")
            }
            Button("Record Audio", systemImage: "mic") {
                guard let selection = pendingAttachmentSelection else { return }
                Task {
                    do {
                        let path = try await MarkdownAudioRecording.shared.start(itemID: draft.id, title: draft.title)
                        let destination = DocumentMarkdownIndex.attachmentDestination(path, from: draft, lists: store.lists)
                        insertAttachmentMarkdown("[Audio recording](\(destination))", selection: selection)
                        finalizeAndFlush()
                    } catch { attachmentImportFailed(error) }
                }
            }.accessibilityIdentifier("document.record.audio")
            Button("Attach Files", systemImage: "folder") { showingFileImporter = true }.accessibilityIdentifier("document.attachment.files")
            Button("Cancel", role: .cancel) { restoreAttachmentSelection() }.accessibilityIdentifier("document.attachment.cancel")
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhotos, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            importTask = Task { await importPhotos(items) }
        }
        .onChange(of: showingPhotoPicker) { _, visible in
            if !visible, selectedPhotos.isEmpty, !isImportingAttachment { restoreAttachmentSelection() }
        }
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            importSelectedFile(result)
        }
        .modifier(MarkdownFileExporter(choosing: $choosingMarkdownExport, hasText: !draft.body.isEmpty) {
            closeFormatPanel(refocusesBody: false)
            focusBridge.endEditing()
            applyNow()
            try await store.flushPendingWrites()
            guard let item = store.item(draft.id), item.deletedAt == nil,
                  item.title == draft.title, item.body == draft.body else { throw PortableMarkdown.Failure.unsaved }
            return item
        })
        .overlay(alignment: .bottom) { importOverlay }
    }

    private func followExternalDocument(_ id: UUID, heading: String?) {
        guard id != draft.id || heading != nil else { return }
        let origin = focusBridge.position()
        showsContentsInspector = false
        followDocument(BreadcrumbDestination(id: id, heading: heading), from: origin)
    }

    private func followLibraryPage(_ page: LibraryPage) {
        guard let path else { return }
        returnPosition = focusBridge.position()
        showsContentsInspector = false
        focusBridge.endEditing()
        finalizeAndFlush()
        path.wrappedValue.append(page)
    }

    private var phaseAllowsNavigation: Bool {
        scenePhase == .active && path != nil && activeSheet == nil && !isImportingAttachment &&
            MarkdownAudioRecording.shared.session == nil
    }

    var body: some View {
        attachmentContent
        #if os(visionOS)
        .modifier(SpatialEditingTools(bridge: focusBridge, showingFormat: formatPanelSession != nil))
        #endif
        #if targetEnvironment(macCatalyst)
        .modifier(MacEditorCommands(editor: focusBridge, capture: false))
        .onChange(of: focusBridge.menuFindRequest) { _, _ in findInDocument() }
        #endif
        .modifier(LibraryRequestReceiver(store: store, enabled: phaseAllowsNavigation,
                                          openDocument: followExternalDocument, openPage: followLibraryPage))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let change = previewUndo {
                    LinkedCompletionNotice(change: change, undo: { undoPreviewCompletion(change) },
                                           dismiss: { if previewUndo?.id == change.id { previewUndo = nil } })
                }
                MarkdownRecordingStrip(store: store)
            }
        }
        .onAppear {
            MarkdownAudioRecording.shared.visibleDocuments.insert(recordingPresentationID)
            focusBridge.attachmentMenu = keyboardAttachmentMenu
        }
        .onDisappear { MarkdownAudioRecording.shared.visibleDocuments.remove(recordingPresentationID); focusBridge.attachmentMenu = nil }
        #if !os(visionOS)
        .fullScreenCover(isPresented: $showingVideoCamera, onDismiss: restoreAttachmentSelectionIfNeeded) {
            MarkdownVideoCameraPicker { url in
                showingVideoCamera = false
                guard let url else { restoreAttachmentSelection(); return }
                importSelectedFile(.success([url]))
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showingCamera, onDismiss: restoreAttachmentSelectionIfNeeded) {
            MarkdownCameraPicker { image in
                showingCamera = false
                guard let image else {
                    restoreAttachmentSelection()
                    return
                }
                Task { await importImageData(image, fileName: "Photo.jpg") }
            }
            .ignoresSafeArea()
        }
        #endif
        .fullScreenCover(isPresented: $showingScanner, onDismiss: restoreAttachmentSelectionIfNeeded) {
            MarkdownDocumentScanner { images in
                showingScanner = false
                guard images.isEmpty == false else {
                    restoreAttachmentSelection()
                    return
                }
                Task { await importScannedDocument(images) }
            } onFailure: { error in
                showingScanner = false
                attachmentImportFailed(error)
            }
            .ignoresSafeArea()
        }
        .quickLookPreview($quickLookURL)
    }

    @ViewBuilder private var importOverlay: some View {
        if isImportingAttachment {
            HStack {
                ProgressView()
                Text(importProgress.isEmpty ? "Adding attachment…" : importProgress).font(.callout)
                if importTask != nil { Button("Cancel") { importTask?.cancel() }.accessibilityIdentifier("document.import.cancel") }
            }.padding().background(.regularMaterial, in: Capsule()).padding()
        }
    }

    @ViewBuilder
    private var formatPanel: some View {
        if let formatPanelSession {
            MarkdownFormatPanelOverlay(session: formatPanelSession) {
                withAnimation(.smooth(duration: 0.18)) {
                    self.formatPanelSession = nil
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(10)
        }
    }

    private func showFormatPanel(_ session: MarkdownFormatPanelSession) {
        withAnimation(.smooth(duration: 0.18)) {
            formatPanelSession = session
        }
    }

    private func closeFormatPanel(refocusesBody: Bool) {
        guard let session = formatPanelSession else { return }
        withAnimation(.smooth(duration: 0.18)) {
            formatPanelSession = nil
        }
        session.restoreKeyboard(refocusesTextView: refocusesBody)
    }

    private func titleWillBeginEditing() {
        closeFormatPanel(refocusesBody: false)
    }

    // MARK: - Toolbar

    private var showsDetailsButton: Bool {
        !showsCollapsedTitle && (!showsKeyboardAction || documentWidth >= 390)
    }

    private var offersFirstReminder: Bool {
        QuickCaptureDraft.offersFirstReminder(for: draft)
    }

    private var showsProperties: Bool {
        showsPropertyTools || isPropertyActive(.date) || offersFirstReminder
            || draft.flagged || draft.priority != .none || !draft.customProperties.isEmpty
            || draft.hasCustomPropertyStorageConflict || !touchedFields.isEmpty
    }

    private var showsKeyboardAction: Bool { isEditing || isTableSelectionActive || formatPanelSession != nil }

    private func toggleDetails() {
        let opening = !showsPropertyTools
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
            showsPropertyTools = opening
            touchedFields.removeAll()
        }
        if showsCollapsedTitle, opening {
            focusBridge.endEditing()
            focusBridge.jump(to: .title, editing: false)
        }
    }

    private var hasRoomForContents: Bool {
        UIDevice.current.userInterfaceIdiom != .phone && documentSizeClass == .regular && documentWidth >= 720
    }

    @ToolbarContentBuilder
    private var documentToolbarActions: some ToolbarContent {
        if hasRoomForContents || showsContentsInspector || (offersContents && (!showsKeyboardAction || !showsCollapsedTitle && documentWidth >= 390)) {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Contents", systemImage: "list.bullet", action: openNavigator)
                    .labelStyle(.iconOnly)
                    .tint(showsContentsInspector ? ListsTokens.accent : ListsTokens.neutralControlTint)
                    .accessibilityAddTraits(showsContentsInspector ? .isSelected : [])
                    .keyboardShortcut("o", modifiers: [.command, .option])
                    .accessibilityIdentifier("document.outline")
            }
        }
        if showsDetailsButton {
            ToolbarItem(placement: .topBarTrailing) {
                Button(showsPropertyTools ? "Hide Details" : "Show Details",
                       systemImage: "slider.horizontal.3", action: toggleDetails)
                    .labelStyle(.iconOnly)
                    .tint(showsPropertyTools ? ListsTokens.accent : ListsTokens.neutralControlTint)
                    .accessibilityIdentifier("document.details")
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                leavePage()
            } label: {
                Image(systemName: "chevron.backward")
                    .accessibilityLabel("Back")
            }
            .tint(ListsTokens.neutralControlTint)
            .accessibilityIdentifier("document.back")
        }
        ToolbarItem(placement: .topBarLeading) {
            if showsCollapsedTitle { collapsedToolbarTitle }
        }
        #if !os(visionOS)
        .sharedBackgroundVisibility(.hidden)
        #endif
        documentToolbarActions
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                finalizeAndFlush()
                focusBridge.endEditing()
                showingAttachmentBrowser = true
            } label: {
                Image(systemName: "paperclip")
                    .accessibilityLabel("Attachments")
            }
            .tint(ListsTokens.neutralControlTint)
            .accessibilityIdentifier("document.attachments.open")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if !showsDetailsButton {
                    Button(showsPropertyTools ? "Hide Details" : "Show Details",
                           systemImage: "slider.horizontal.3", action: toggleDetails)
                        .accessibilityIdentifier("document.menu.details")
                }
                let actions = documentItemActions
                actions.primary
                actions.secondary
                if draft.type == .note && UIDevice.current.userInterfaceIdiom == .phone {
                    noteIconButton
                }
                organizationMenu(actions)
                if hasHierarchyContext {
                    Button("Related Items", systemImage: "point.3.connected.trianglepath.dotted") {
                        presentNavigator(.breadcrumb)
                    }.accessibilityIdentifier("document.related")
                }
                Divider()
                Button("Find and Replace", systemImage: "magnifyingglass") { activeSheet = .find }
                    .accessibilityIdentifier("document.find")
                Menu("Edit", systemImage: "pencil") {
                    ControlGroup {
                        Button("Undo", systemImage: "arrow.uturn.backward") { focusBridge.undo() }
                            .disabled(!focusBridge.canUndo)
                            .accessibilityIdentifier("document.undo")
                        Button("Redo", systemImage: "arrow.uturn.forward") { focusBridge.redo() }
                            .disabled(!focusBridge.canRedo)
                            .accessibilityIdentifier("document.redo")
                    }
                    Button("Add Attachment", systemImage: "paperclip") { focusBridge.requestAttachment?() }
                        .accessibilityIdentifier("document.attachments.add")
                    Button {
                        editorMode = editorMode == .live ? .raw : .live
                    } label: {
                        if editorMode == .raw {
                            Label("Live Formatting", systemImage: "textformat")
                        } else {
                            Label("Raw Markdown", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    .accessibilityIdentifier("document.markdown.mode")
                    Divider()
                    actions.clipboard
                    Divider()
                    Button("Editor Help", systemImage: "questionmark.circle") { activeSheet = .help }
                        .accessibilityIdentifier("document.help")
                }
                .accessibilityIdentifier("document.edit.menu")
                Menu {
                    if hasCopySelection {
                        Section("Selection") { copyActions(scope: .selection) }
                        Section("Document") { documentCopyActions }
                    } else {
                        documentCopyActions
                    }
                } label: {
                    Label("Copy As", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("document.copy.menu")
                Button("Export Markdown", systemImage: "square.and.arrow.up") {
                    choosingMarkdownExport = true
                }
                .disabled(isImportingAttachment)
                .accessibilityIdentifier("document.export.markdown")
            } label: {
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .tint(ListsTokens.neutralControlTint)
            .accessibilityIdentifier("document.menu")
            .itemMutationErrorAlert($itemActionError)
        }
        if showsKeyboardAction {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    closeFormatPanel(refocusesBody: false)
                    focusBridge.endEditing()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        isEditing = false
                        isTableSelectionActive = false
                    }
                } label: {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .accessibilityLabel("Hide Keyboard")
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .tint(ListsTokens.accent)
                .accessibilityIdentifier("document.done")
            }
        }
    }

    @ViewBuilder private var documentCopyActions: some View {
        Button("Copy Link to Item", systemImage: "link") {
            MarkdownClipboard.copyAppLink(to: draft.id)
        }
        .accessibilityIdentifier("document.copy.link")
        copyActions(scope: .document)
    }

    @ViewBuilder
    private func copyActions(scope: CopyScope) -> some View {
        ForEach(MarkdownCopyFormat.allCases, id: \.self) { format in
            Button {
                let source = scope == .selection
                    ? focusBridge.currentCopySelection()
                    : draft.body
                guard let source else { return }
                MarkdownClipboard.copy(source, as: format)
            } label: {
                Label(format.title, systemImage: format.systemImage)
            }
            .accessibilityIdentifier(
                "document.copy.\(scope.rawValue).\(copyFormatIdentifier(format))"
            )
        }
    }

    private func copyFormatIdentifier(_ format: MarkdownCopyFormat) -> String {
        switch format {
        case .markdown: "markdown"
        case .richText: "rich"
        case .plainText: "plain"
        }
    }

    private func updateCollapsedTitleVisibility(_ shouldShow: Bool) {
        guard shouldShow != showsCollapsedTitle else { return }
        withAnimation(.smooth(duration: 0.16)) {
            showsCollapsedTitle = shouldShow
        }
    }

    private var collapsedToolbarTitle: some View {
        Text(collapsedTitleText)
            .font(ListsTypography.headline)
            .foregroundStyle(ListsTokens.Foreground.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: max(40, min(170, documentWidth - (showsKeyboardAction ? 310 : offersContents ? 298 : 250))), alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("document.collapsedTitle")
    }

    private var collapsedTitleText: String {
        let trimmed = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? draft.type.titlePlaceholder : trimmed
    }

    /// Leave the page (the leading back button). Flush edits, then dismiss.
    private func leavePage() {
        finalizeAndFlush()
        dismiss()
    }

    private func openDetails() {
        openSchedule(.edit)
    }

    private func prepareForScheduling() -> Item? {
        closeFormatPanel(refocusesBody: false)
        focusBridge.endEditing()
        editingProperty = nil
        finalizeAndFlush()
        guard pendingTextBaselines.isEmpty, let live = store.item(draft.id), live.deletedAt == nil else {
            propertyUpdateRejected = true
            return nil
        }
        draft = live
        return live
    }

    private func openSchedule(_ start: InlineDateTimePopover.Start) {
        guard prepareForScheduling() != nil else { return }
        scheduleStart = start
    }

    private func setFirstReminder(_ date: Date) {
        guard let live = prepareForScheduling() else { return }
        guard let item = store.applyEditorChangeSync(live.id, change: {
            QuickCaptureDraft.addingFirstReminder(to: $0, at: date)
        }) else {
            propertyUpdateRejected = true
            return
        }
        draft = item
    }

    /// The quick bar's tags button: reveal the tag field (if hidden) and focus
    /// it so the user can type a tag straight away.
    private func revealTagField() {
        withAnimation(.easeInOut(duration: 0.2)) {
            propertyVisibility.add(.tags)
            propertyVisibility.save(for: draft.id)
            showTagField = true
            editingProperty = nil
        }
        tagFocusToken += 1
    }

    private var previewContext: DocumentPreviewContext {
        guard editorMode == .live, draft.body.contains(DocumentPreviewTarget.marker) else { return .init() }
        let targets = Set(DocumentPreviewBlock.blocks(in: draft.body).map(\.target))
        guard !targets.isEmpty else { return .init() }
        let cards = DocumentPreview.resolve(targets, sourceID: draft.id, items: store.items,
                                             lists: store.lists, retaining: Set(previewLingering.keys))
        return DocumentPreviewContext(cards: cards, onAction: performPreviewAction)
    }

    private func performPreviewAction(_ block: DocumentPreviewBlock, _ action: DocumentPreviewAction) {
        guard block.matches(draft.body) else { return }
        switch action {
        case .open(.item(let id)):
            followDocument(BreadcrumbDestination(id: id), from: focusBridge.position())
        case .open(.list(let destination)):
            followList(destination, from: focusBridge.position())
        case .toggle(let id):
            togglePreviewCompletion(id)
        case .replace:
            let selection = DocumentLinkEditorSelection(range: block.range, selectedText: block.source)
            previewOrigin = focusBridge.position()
            requestDocumentLink(selection)
            replacingPreview = block
            linkSelectionToRestore = nil
        case .showLink:
            guard let path = block.target.destination(from: draft, items: store.items, lists: store.lists,
                                                       fileNames: store.documentFileNamesById) else { return }
            let link = DocumentMarkdownLinkBuilder.markdownLink(label: block.label, destination: path)
            replacePreviewSource((draft.body as NSString).replacingCharacters(in: block.range, with: link))
        case .remove:
            let text = draft.body as NSString
            let line = text.lineRange(for: block.range)
            replacePreviewSource(text.replacingCharacters(in: line, with: ""))
        }
    }

    private func togglePreviewCompletion(_ id: UUID) {
        guard id != draft.id, previewUpdating.insert(id).inserted else { return }
        let token = UUID()
        previewLingering[id] = token
        Task { @MainActor in
            do {
                previewUndo = try await store.toggleLinkedItem(id)
                previewUpdating.remove(id)
                try? await Task.sleep(for: .seconds(1.5))
            } catch {
                previewUpdating.remove(id)
                itemActionError = error.localizedDescription
            }
            if previewLingering[id] == token { previewLingering[id] = nil }
        }
    }

    private func undoPreviewCompletion(_ change: ItemCompletionChange) {
        guard previewUndo?.id == change.id, previewUpdating.insert(change.itemID).inserted else { return }
        previewUndo = nil
        Task { @MainActor in
            defer { previewUpdating.remove(change.itemID) }
            do {
                try await store.undoLinkedCompletion(change)
                previewLingering[change.itemID] = nil
            } catch { itemActionError = error.localizedDescription }
        }
    }

    private func replacePreviewSource(_ text: String) {
        focusBridge.replaceBody(text)
        editText(text, field: .body)
        applyNow()
    }

    private func promoteLink(_ link: MarkdownInlineLink) {
        guard MarkdownInlineLink.links(in: draft.body).contains(link) else { return }
        let destination = DocumentMarkdownIndex.resolveListDestination(link.destination, from: draft, lists: store.lists)
        let item = DocumentMarkdownIndex.resolveInternalDestination(
            link.destination, from: draft, items: store.items, lists: store.lists,
            documentFileNames: store.documentFileNamesById)
        guard let target = destination.map(DocumentPreviewTarget.list) ?? item.map({ .item($0.itemId) }),
              let path = target.destination(from: draft, items: store.items, lists: store.lists,
                                            fileNames: store.documentFileNamesById),
              target != .item(draft.id) else {
            unavailableLinkMessage = "Choose a link to another item or list in this library."
            return
        }
        let markdown = DocumentMarkdownLinkBuilder.markdownLink(label: link.label, destination: path + target.titleSuffix)
        let selection = DocumentLinkEditorSelection(range: link.markdownRange, selectedText: "")
        let replacement = DocumentMarkdownLinkBuilder.blockReplacement(selection, in: draft.body, markdown: markdown)
        replacePreviewSource(replacement.body)
        if focusBridge.position().editing != nil { focusBridge.focusEditor(replacement.focusTarget) }
    }

    private func insertPreview(_ target: DocumentPreviewTarget, selection: DocumentLinkEditorSelection) {
        guard let markdown = target.markdown(from: draft, items: store.items, lists: store.lists,
                                              fileNames: store.documentFileNamesById),
              replacingPreview?.matches(draft.body) != false else {
            activeSheet = nil
            unavailableLinkMessage = "This preview changed or is no longer available."
            return
        }
        let replacement = DocumentMarkdownLinkBuilder.blockReplacement(selection, in: draft.body, markdown: markdown)
        replacePreviewSource(replacement.body)
        if linkSelectionToRestore != nil { linkSelectionToRestore = replacement.focusTarget }
        pendingLinkSelection = nil
        activeSheet = nil
    }

    private func requestDocumentLink(_ selection: DocumentLinkEditorSelection) {
        replacingPreview = nil
        focusBridge.endEditing()
        finalizeAndFlush()
        pendingLinkSelection = selection
        linkSelectionToRestore = selection.focusTarget
        activeSheet = .linkPicker
    }

    private func keyboardAttachmentMenu() -> UIMenu {
        func action(_ title: String, _ symbol: String, _ id: String, perform: @escaping () -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), identifier: UIAction.Identifier(id)) { _ in
                guard let body = focusBridge.bodyView else { return }
                let range = DocumentMarkdownLinkBuilder.validSelection(body.selectedRange, in: draft.body)
                pendingAttachmentSelection = DocumentLinkEditorSelection(range: range, selectedText: (draft.body as NSString).substring(with: range))
                finalizeAndFlush()
                perform()
            }
        }
        var actions: [UIMenuElement] = [action("Photos and Videos", "photo.on.rectangle", "document.attachment.photos") { showingPhotoPicker = true }]
        #if !os(visionOS)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            actions.append(action("Take Photo", "camera", "document.attachment.camera") { showingCamera = true })
            actions.append(action("Record Video", "video", "document.attachment.video") {
                if MarkdownAudioRecording.shared.session == nil { showingVideoCamera = true }
                else { attachmentFailureMessage = "Stop and save the current recording before recording video."; restoreAttachmentSelection() }
            })
        }
        #endif
        if VNDocumentCameraViewController.isSupported {
            actions.append(action("Scan Document", "doc.viewfinder", "document.attachment.scan") { showingScanner = true })
        }
        actions.append(action("Record Audio", "mic", "document.record.audio") {
            guard let selection = pendingAttachmentSelection else { return }
            Task {
                do {
                    let path = try await MarkdownAudioRecording.shared.start(itemID: draft.id, title: draft.title)
                    let destination = DocumentMarkdownIndex.attachmentDestination(path, from: draft, lists: store.lists)
                    insertAttachmentMarkdown("[Audio recording](\(destination))", selection: selection)
                    finalizeAndFlush()
                } catch { attachmentImportFailed(error) }
            }
        })
        actions.append(action("Attach Files", "folder", "document.attachment.files") { showingFileImporter = true })
        return UIMenu(children: actions)
    }

    private func requestAttachment(_ selection: DocumentLinkEditorSelection, pastedImageData: Data?) {
        finalizeAndFlush()
        restoresAttachmentEditorFocus = true
        pendingAttachmentSelection = selection
        if let pastedImageData {
            isImportingAttachment = true
            Task {
                defer { isImportingAttachment = false }
                if let source = CGImageSourceCreateWithData(pastedImageData as CFData, nil),
                   let type = CGImageSourceGetType(source) {
                    let ext = UTType(type as String)?.preferredFilenameExtension ?? "png"
                    await importAttachmentData(pastedImageData, fileName: "Pasted Image.\(ext)", isImage: true)
                } else {
                    attachmentImportFailed(AttachmentStorageError.emptyData)
                }
            }
        } else {
            showingAttachmentSources = true
        }
    }

    private func attachmentMarkdown(_ attachment: StoredAttachment, label: String, isImage: Bool) -> String {
        let destination = DocumentMarkdownIndex.attachmentDestination(attachment.relativePath, from: draft, lists: store.lists)
        return "\(isImage ? "!" : "")[\(DocumentMarkdownLinkBuilder.escapedLabel(label))](\(destination))"
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard let selection = pendingAttachmentSelection else { return }
        isImportingAttachment = true
        defer { isImportingAttachment = false; selectedPhotos = []; importTask = nil }
        var inserted: [String] = []
        var failures: [String] = []
        for (index, item) in items.enumerated() {
            if Task.isCancelled { break }
            importProgress = "Adding \(index + 1) of \(items.count)…"
            do {
                guard let file = try await item.loadTransferable(type: MarkdownPickedFile.self) else { throw AttachmentStorageError.emptyData }
                defer { try? FileManager.default.removeItem(at: file.url) }
                try Task.checkCancellation()
                let attachment = try await store.importAttachment(fileURL: file.url)
                let image = item.supportedContentTypes.contains { $0.conforms(to: .image) }
                inserted.append(attachmentMarkdown(attachment, label: image ? "Photo" : "Video", isImage: image))
            } catch is CancellationError { break }
            catch { failures.append(error.localizedDescription) }
        }
        if !inserted.isEmpty { insertAttachmentMarkdown(inserted.joined(separator: "\n\n"), selection: selection) }
        else { restoreAttachmentSelection() }
        if !failures.isEmpty { attachmentFailureMessage = failures.joined(separator: "\n") }
    }

    private func importImageData(_ image: UIImage, fileName: String) async {
        isImportingAttachment = true
        defer { isImportingAttachment = false }
        guard let data = image.jpegData(compressionQuality: 0.9) ?? image.pngData() else {
            attachmentImportFailed(AttachmentStorageError.emptyData)
            return
        }
        await importAttachmentData(data, fileName: fileName, isImage: true)
    }

    private func importSelectedFile(_ result: Result<[URL], any Error>) {
        guard let selection = pendingAttachmentSelection else { return }
        switch result {
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { restoreAttachmentSelection() }
            else { attachmentImportFailed(error) }
        case .success(let urls):
            isImportingAttachment = true
            importTask = Task {
                defer { isImportingAttachment = false; importTask = nil }
                var inserted: [String] = []
                var failures: [String] = []
                for (index, url) in urls.enumerated() {
                    if Task.isCancelled { break }
                    importProgress = "Adding \(index + 1) of \(urls.count)…"
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let attachment = try await store.importAttachment(fileURL: url)
                        inserted.append(attachmentMarkdown(attachment, label: url.deletingPathExtension().lastPathComponent, isImage: false))
                    } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                }
                if !inserted.isEmpty { insertAttachmentMarkdown(inserted.joined(separator: "\n\n"), selection: selection) }
                else { restoreAttachmentSelection() }
                if !failures.isEmpty { attachmentFailureMessage = failures.joined(separator: "\n") }
            }
        }
    }

    private func importScannedDocument(_ images: [UIImage]) async {
        isImportingAttachment = true
        defer { isImportingAttachment = false }
        let data = Self.pdfData(from: images)
        await importAttachmentData(data, fileName: "Scanned Document.pdf", isImage: false)
    }

    private func importAttachmentData(_ data: Data, fileName: String, isImage: Bool) async {
        guard let selection = pendingAttachmentSelection else { return }
        do {
            let attachment = try await store.importAttachment(
                data: data,
                originalFileName: fileName
            )
            let rawLabel = selection.selectedText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty ?? URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
            let label = DocumentMarkdownLinkBuilder.escapedLabel(rawLabel)
            let destination = DocumentMarkdownIndex.attachmentDestination(attachment.markdownDestination, from: draft, lists: store.lists)
            let markdown = isImage
                ? "![\(label)](\(destination))"
                : "[\(label)](\(destination))"
            insertAttachmentMarkdown(markdown, selection: selection)
        } catch {
            attachmentImportFailed(error)
        }
    }

    private func insertAttachmentMarkdown(
        _ markdown: String,
        selection: DocumentLinkEditorSelection
    ) {
        let replacement = DocumentMarkdownLinkBuilder.blockReplacement(selection, in: draft.body, markdown: markdown)
        focusBridge.replaceBody(replacement.body)
        editText(replacement.body, field: .body)
        applyNow()
        pendingAttachmentSelection = nil
        if restoresAttachmentEditorFocus {
            DispatchQueue.main.async { focusBridge.focusEditor(replacement.focusTarget) }
        }
    }

    private func attachmentImportFailed(_ error: Error) {
        attachmentFailureMessage = error.localizedDescription
        restoreAttachmentSelection()
    }

    private func restoreAttachmentSelectionIfNeeded() {
        if isImportingAttachment == false { restoreAttachmentSelection() }
    }

    private func restoreAttachmentSelection() {
        guard let selection = pendingAttachmentSelection else { return }
        pendingAttachmentSelection = nil
        if restoresAttachmentEditorFocus {
            DispatchQueue.main.async { focusBridge.focusBody(range: selection.range) }
        }
    }

    private func openAttachment(_ relativePath: String) {
        Task {
            do {
                quickLookURL = try await store.attachmentURL(for: relativePath)
            } catch {
                attachmentFailureMessage = error.localizedDescription
            }
        }
    }

    private func openInlineLink(_ url: URL) {
        if MarkdownAttachmentIndex.isSafeRelativePath(url.relativeString) {
            openAttachment(url.relativeString)
            return
        }
        if let list = DocumentMarkdownIndex.resolveListDestination(url.relativeString, from: draft, lists: store.lists) {
            followList(list, from: focusBridge.position())
            return
        }
        let resolved = DocumentMarkdownIndex.resolveInternalDestination(
            url.relativeString,
            from: draft,
            items: store.items,
            lists: store.lists,
            documentFileNames: store.documentFileNamesById
        )
        guard let targetID = resolved?.itemId else {
            if url.scheme == "lists" || DocumentMarkdownIndex.isPotentialInternalDestination(url.relativeString) {
                unavailableLinkMessage = "This Lists link does not point to an available item."
                return
            }
            UIApplication.shared.open(url)
            return
        }
        followDocument(BreadcrumbDestination(id: targetID, heading: resolved?.heading), from: focusBridge.position())
    }

    private static func pdfData(from images: [UIImage]) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return renderer.pdfData { context in
            for image in images {
                context.beginPage()
                let page = context.pdfContextBounds.insetBy(dx: 24, dy: 24)
                let scale = min(page.width / image.size.width, page.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(
                    x: page.midX - size.width / 2,
                    y: page.midY - size.height / 2,
                    width: size.width,
                    height: size.height
                ))
            }
        }
    }

    private func insertDocumentLink(target: Item,
                                    heading: DocumentOutlineEntry?,
                                    selection: DocumentLinkEditorSelection) {
        let selectedLabel = selection.selectedText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let targetTitle = target.title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "Untitled"
        let label = selectedLabel.nilIfEmpty ?? heading?.title ?? targetTitle
        let destination = DocumentMarkdownIndex.portableDestination(
            from: draft,
            to: target,
            heading: heading?.anchor,
            lists: store.lists,
            documentFileNames: store.documentFileNamesById
        )
        let inserted = DocumentMarkdownLinkBuilder.markdownLink(label: label, destination: destination)
        let replacement = DocumentMarkdownLinkBuilder.replacement(
            selection,
            in: draft.body,
            insertedMarkdown: inserted
        )
        editText(replacement.body, field: .body)
        applyNow()
        linkSelectionToRestore = replacement.focusTarget
        pendingLinkSelection = nil
        activeSheet = nil
    }

    private func insertURLLink(label: String, url: URL, selection: DocumentLinkEditorSelection) {
        let replacement = DocumentMarkdownLinkBuilder.replacement(
            selection,
            in: draft.body,
            label: label,
            url: url
        )
        editText(replacement.body, field: .body)
        applyNow()
        linkSelectionToRestore = replacement.focusTarget
        pendingLinkSelection = nil
        activeSheet = nil
    }

    private func restoreLinkSelectionAfterDismiss() {
        replacingPreview = nil
        pendingLinkSelection = nil
        if let origin = previewOrigin {
            previewOrigin = nil
            restorePosition(origin)
            return
        }
        guard let target = linkSelectionToRestore else { return }
        linkSelectionToRestore = nil
        needsRestoredKeyboardRefresh = true
        focusBridge.focusEditor(target)
        // Recheck visibility now; refresh the input views once the keyboard's
        // did-show/did-change notification confirms its responder transition.
        DispatchQueue.main.async {
            focusBridge.revealFocusedSelection()
        }
    }

    private func refreshRestoredKeyboardIfNeeded() {
        guard needsRestoredKeyboardRefresh else { return }
        // UIKit can initially omit the restored editor's accessory height.
        // Reload once after attachment so native avoidance includes the bar.
        needsRestoredKeyboardRefresh = false
        focusBridge.reloadFocusedInputViews()
    }

    private func scrollToInitialHeadingIfNeeded() {
        guard didApplyInitialHeading == false,
              let initialHeading else { return }
        didApplyInitialHeading = true
        guard let entry = DocumentMarkdownIndex.heading(initialHeading, title: draft.title, body: draft.body),
              case .body(let range) = entry.target else {
            unavailableLinkMessage = "The linked heading could not be found. It may have been renamed or removed."
            return
        }
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                focusBridge.scrollBody(range: range)
            }
        }
    }

    // MARK: - Breadcrumb

    private var hasHierarchyContext: Bool {
        guard path != nil else { return false }
        if let id = draft.parentId, let parent = store.item(id), parent.deletedAt == nil { return true }
        return store.items.contains { $0.parentId == draft.id && $0.deletedAt == nil }
    }

    private var offersContents: Bool { showsOutlineShortcut || hasHierarchyContext }

    /// The item's ancestor chain (root → … → immediate parent), oldest first.
    /// Empty for a top-level item.
    private var ancestors: [Item] {
        ItemHierarchy.ancestors(of: draft, in: store.items)
    }

    /// Direct children of this item, for jumping down the hierarchy from the
    /// breadcrumb sheet.
    private var children: [Item] {
        store.items
            .filter { $0.id != draft.id && $0.parentId == draft.id && $0.deletedAt == nil }
            .sorted { $0.sortIndex < $1.sortIndex }
    }

    /// The breadcrumb as a bottom sheet: the ancestor chain, this item (marked
    /// "Current"), then its direct children — tapping any other row jumps to
    /// that item's own document page, so you can move up or down the hierarchy.
    private var breadcrumbSheet: some View {
        DocumentBreadcrumbSheet(
            current: draft,
            ancestors: ancestors,
            children: children,
            onSelect: openBreadcrumb,
            onDone: { activeSheet = nil }
        )
    }

    /// Reuse the existing page if the requested relative is already open.
    private func openBreadcrumb(_ id: UUID) {
        completeNavigation(.relative(id))
    }

    /// Only a *functional* control gets a leading slot on the page: the
    /// checkbox of a task or a completable event. A note or a plain event has
    /// only a decorative glyph, which is redundant here (the type already shows
    /// in the nav bar), so it's hidden and the title sits flush at the margin.
    private var showsLeadingControl: Bool {
        draft.type == .task || (draft.type == .event && draft.completable)
    }

    private var availablePropertyFields: [DocumentPropertyKind] {
        DocumentPropertyKind.allCases.filter { field in
            switch field {
            case .allDay, .completable: draft.type == .event
            case .date, .time: draft.type != .event
            case .history: showsRecurrenceHistory
            case .source: draft.calendarImport != nil
        case .section: draft.section != nil
        case .list: true
            default: true
            }
        }
    }

    private var unavailablePropertyFields: Set<String> {
        var fields = Set<String>()
        if draft.due == nil { fields.formUnion([DocumentPropertyKind.time.rawValue, DocumentPropertyKind.repeatRule.rawValue]) }
        if !hasTime { fields.insert(DocumentPropertyKind.timeZone.rawValue) }
        if draft.reminder?.enabled != true { fields.insert(DocumentPropertyKind.earlyReminder.rawValue) }
        return fields
    }

    private func isPropertyActive(_ field: DocumentPropertyKind) -> Bool {
        switch field {
        case .flag: draft.flagged
        case .priority: draft.priority != .none
        case .tags: !draft.tags.isEmpty
        case .date: draft.due != nil || draft.end != nil || draft.reminder?.enabled == true
            || draft.triggers?.alarm?.enabled == true || draft.recurrence != nil
        case .time: hasTime
        case .reminder: draft.reminder?.enabled == true
        case .alarm: draft.triggers?.alarm?.enabled == true
        case .repeatRule: draft.recurrence != nil
        case .earlyReminder: draft.reminder?.early != nil
        case .allDay: draft.dueAllDay
        case .completable: draft.completable
        case .timeZone: draft.dueTimeZone != nil
        case .history: showsRecurrenceHistory
        case .source: draft.calendarImport != nil
        case .section: draft.section != nil
        case .list: true
        }
    }

    private func addProperty(_ field: DocumentPropertyKind) {
        propertyVisibility.add(field)
        propertyVisibility.save(for: draft.id)
        if field == .tags { revealTagField() }
    }

    private var toolbarPropertyFields: [DocumentPropertyKind] {
        // When a date or a Remind Me menu is on the page, that row is
        // already the way into Date & Time. Don't offer the same action twice.
        draft.due != nil || offersFirstReminder
            ? [.flag, .priority, .tags] : [.date, .flag, .priority, .tags]
    }

    private var firstReminderMenu: some View {
        Menu {
            ReminderMenuChoices(idPrefix: "document", onRemind: setFirstReminder) { reminder in
                openSchedule(reminder ? .reminder : .dueOnly)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "bell")
                    .frame(width: 24)
                    .foregroundStyle(ListsTokens.accent)
                    .accessibilityHidden(true)
                Text("Remind Me")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.primary)
            .frame(minHeight: ListsDensity.actionSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose a reminder or just a due date")
        .accessibilityIdentifier("document.remind")
    }

    @ViewBuilder private var activeControls: some View {
        if draft.flagged { propertyToolbarButton(.flag) }
        if draft.priority != .none { propertyToolbarButton(.priority) }
    }

    @ViewBuilder private func scheduleAndStatus(now: Date) -> some View {
        let schedule = ScheduleSummary(draft, now: now)
        let hasIndicators = !showsPropertyTools && (draft.flagged || draft.priority != .none)
        let stack = documentDynamicTypeSize.isAccessibilitySize || documentWidth < 350
        if schedule != nil || offersFirstReminder || hasIndicators {
            HStack(alignment: .top, spacing: 8) {
                if let schedule {
                    ScheduleSummaryButton(summary: schedule, identifier: "document.schedule", onEdit: openDetails)
                } else if offersFirstReminder {
                    firstReminderMenu
                }
                if hasIndicators && !stack { activeControls }
            }
            if hasIndicators && stack {
                HStack(spacing: 8) { activeControls }
            }
            if let schedule, schedule.reminder != nil && !schedule.isPastReminder {
                ReminderDeliveryNotice(store: store)
            }
        }
    }

    private var inlineProperties: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fire = NotificationScheduler.singleReminderFireDate(for: draft) {
                ReminderTimeline(fire: fire) { now in
                    VStack(alignment: .leading, spacing: 8) { scheduleAndStatus(now: now) }
                }
            } else {
                scheduleAndStatus(now: .now)
            }
            if showsPropertyTools { propertyToolbar }

            if draft.hasCustomPropertyStorageConflict {
                Text("Existing custom-property metadata is preserved, but cannot be edited here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(documentDatabaseFields) { field in
                // At accessibility text sizes a fixed-width name column breaks
                // the name one letter per line; stack the name above its value.
                let stacked = documentDynamicTypeSize.isAccessibilitySize
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    Label(field.name, systemImage: field.kind?.symbol ?? "questionmark.square")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(width: stacked ? nil : min(140, max(80, documentWidth * 0.30)), alignment: .leading)
                        .frame(minHeight: stacked ? nil : 44, alignment: .leading)
                    DatabasePropertyValue(field: field, value: DatabaseSchema.property(field, in: draft)?.value ?? "",
                        identifier: "document.field.value." + field.key,
                        onSave: { raw in
                            try await store.updateDatabaseValue(raw, field: field, itemID: draft.id)
                            if let live = store.item(draft.id) { draft.customProperties = live.customProperties }
                        }, onEdit: { raw in
                            guard store.applyDatabaseValueSync(raw, field: field, itemID: draft.id) else { return false }
                            if let live = store.item(draft.id) { draft.customProperties = live.customProperties }
                            return true
                        }, onSaveDefinition: { updated in
                            guard let selectedList else { throw DatabaseValueError.invalidValue }
                            var definitions = store.databaseFields(in: selectedList)
                            if let index = definitions.firstIndex(where: { $0.id == updated.id }) { definitions[index] = updated }
                            try await store.saveDatabaseFields(definitions, in: selectedList.id)
                        }, onBeginEditing: {
                            if !showsPropertyTools { touchedFields.insert(field.id) }
                            applyNow()
                        })
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .disabled(draft.hasCustomPropertyStorageConflict)
                }
                .accessibilityIdentifier("document.field.row." + field.key)
            }
        }.id("document.properties")
        .sheet(isPresented: $showingDatabaseProperties, onDismiss: {
            refreshDocument(from: store.item(draft.id))
        }) {
            DocumentDatabasePropertiesView(store: store, itemID: draft.id)
        }
    }

    private var propertyToolbar: some View {
        DocumentPropertyToolbar {
            ForEach(toolbarPropertyFields) { field in
                propertyToolbarButton(field)
            }
            propertyMoveButton
            propertyTypeMenu
        } compactControls: {
            ForEach(toolbarPropertyFields) { field in propertyToolbarButton(field) }
            Menu {
                Button("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") {
                    focusBridge.endEditing(); applyNow(); beginMoveFromDetails(currentDraftItem)
                }
                .disabled(onBeginMove == nil)
                .accessibilityIdentifier("document.property.overflow.move")
                propertyTypeMenu
            } label: { propertyRailLabel("", symbol: "ellipsis", active: false) }
            .buttonStyle(.plain)
            .accessibilityLabel("More item actions")
            .accessibilityIdentifier("document.property.more")
        } addControl: {
            Button {
                focusBridge.endEditing()
                applyNow(); showingDatabaseProperties = true
            } label: {
                Image(systemName: "plus").font(.body.weight(.medium))
                    .frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(draft.hasCustomPropertyStorageConflict)
            .accessibilityLabel("New custom property")
            .accessibilityIdentifier("document.custom.add")
        }
    }

    private var documentDatabaseFields: [DatabaseField] {
        guard let selectedList, showsPropertyTools || !draft.customProperties.isEmpty || !touchedFields.isEmpty else { return [] }
        var items = store.items.filter { $0.id != draft.id }; items.append(draft)
        let fields = DatabaseSchema.fields(for: selectedList, items: items, knownFields: store.lists.flatMap(\.databaseFields))
        if showsPropertyTools { return fields }
        return fields.filter { field in
            touchedFields.contains(field.id) || DatabaseSchema.property(field, in: draft)?.value.isEmpty == false
        }
    }

    @ViewBuilder
    private func propertyToolbarButton(_ field: DocumentPropertyKind) -> some View {
        let icon = propertyToolbarIcon(field)
        if field == .priority {
            Menu {
                ForEach(Item.Priority.allCases, id: \.self) { priority in
                    Button {
                        priorityBinding.wrappedValue = priority
                    } label: {
                        if draft.priority == priority { Label(priority.displayName, systemImage: "checkmark") }
                        else { Text(priority.displayName) }
                    }
                    .accessibilityIdentifier("document.priority.option.\(priority.rawValue)")
                }
            } label: { icon }
            .buttonStyle(.plain)
            .accessibilityLabel("Priority")
            .accessibilityValue(propertyToolbarValue(field))
            .accessibilityIdentifier("document.property.control.priority")
        } else if field == .section {
            Menu {
                Button {
                    sectionBinding.wrappedValue = nil
                } label: {
                    if draft.section == nil { Label("No section", systemImage: "checkmark") }
                    else { Text("No section") }
                }
                .accessibilityIdentifier("document.section.none")
                if let selectedList {
                    ForEach(selectedList.sections.sorted(by: { $0.position < $1.position })) { section in
                        Button {
                            sectionBinding.wrappedValue = section.id.uuidString
                        } label: {
                            if draft.section == section.id.uuidString { Label(section.name, systemImage: "checkmark") }
                            else { Text(section.name) }
                        }
                        .accessibilityIdentifier("document.section.\(section.id.uuidString.lowercased())")
                    }
                }
            } label: { icon }
            .accessibilityLabel("Section")
            .accessibilityValue(propertyToolbarValue(field))
            .accessibilityIdentifier("document.property.control.section")
        } else {
            Button {
                focusBridge.endEditing()
                switch field {
                case .flag:
                    applyNow(.flag(!draft.flagged))
                case .date:
                    openDetails()
                case .list:
                    applyNow()
                    showingListPicker = true
                case .tags:
                    revealTagField()
                default: editingProperty = field
                }
            } label: { icon }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(field.title))
            .accessibilityValue(propertyToolbarValue(field))
            .accessibilityIdentifier("document.property.control.\(field.rawValue.lowercased())")
            .popover(isPresented: Binding(get: { editingProperty == field }, set: { if !$0 { editingProperty = nil } })) {
                propertyEditor(field).presentationCompactAdaptation(.popover)
            }
        }
    }

    private var propertyMoveButton: some View {
        Button {
            focusBridge.endEditing(); applyNow(); beginMoveFromDetails(currentDraftItem)
        } label: { propertyRailLabel("", symbol: "arrow.up.and.down.and.arrow.left.and.right", active: false) }
        .buttonStyle(.plain).disabled(onBeginMove == nil)
        .accessibilityLabel("Move item").accessibilityIdentifier("document.property.move")
    }

    private var noteIconButton: some View {
        Button(draft.noteEmoji == nil ? "Add Icon" : "Change Icon", systemImage: "face.smiling") {
            focusBridge.endEditing()
            showingNoteIcon = true
        }
        .accessibilityIdentifier("document.icon.choose")
    }

    private var propertyTypeMenu: some View {
        Menu {
            if draft.type == .note && UIDevice.current.userInterfaceIdiom == .phone {
                noteIconButton
                Divider()
            }
            ForEach(Item.ItemType.compactMenuOrder, id: \.self) { type in
                Button { setType(type) } label: {
                    if type == draft.type { Label(type.documentDisplayName, systemImage: "checkmark") }
                    else { Text(type.documentDisplayName) }
                }.accessibilityIdentifier("document.property.type.\(type.rawValue)")
            }
        } label: {
            if let emoji = draft.noteEmoji {
                Text(emoji)
                    .frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize)
                    .background(Color(.tertiarySystemFill), in: Circle())
            } else {
                propertyRailLabel("", symbol: draft.type.documentGlyph, active: false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Item type").accessibilityValue(draft.type.documentDisplayName)
        .accessibilityIdentifier("document.property.type")
    }

    private func propertyToolbarIcon(_ field: DocumentPropertyKind) -> some View {
        let active = isPropertyActive(field)
        let color: Color = field == .flag && active ? .orange
            : field == .priority ? priorityControlColor
            : active ? .blue : .secondary
        return Group {
            if field == .priority && draft.priority != .none {
                Text(draft.priority == .high ? "!!!" : draft.priority == .medium ? "!!" : "!")
                    .font(.body.weight(.semibold))
            } else {
                Image(systemName: field == .flag && draft.flagged ? "flag.fill" : field.icon)
                    .symbolVariant(field == .date && active ? .fill : .none)
                    .font(.body)
            }
        }
        .foregroundStyle(color)
        .frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize)
        .background(Color(.tertiarySystemFill), in: Circle())
        .contentShape(Circle())
    }

    private var priorityControlColor: Color {
        switch draft.priority {
        case .none: .secondary
        case .low: .yellow
        case .medium: .orange
        case .high: .red
        }
    }

    private func propertyRailLabel(_ title: String, symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.body)
            .foregroundStyle(active ? Color.blue : Color.primary)
            .frame(width: ListsDensity.actionSize, height: ListsDensity.actionSize)
            .background(Color(.tertiarySystemFill), in: Circle())
            .contentShape(Circle())
    }

    private func propertyToolbarValue(_ field: DocumentPropertyKind) -> String {
        switch field {
        case .tags: draft.tags.isEmpty ? "No tags" : draft.tags.joined(separator: ", ")
        case .priority: draft.priority.displayName
        case .section: selectedList?.sections.first(where: { $0.id.uuidString == draft.section })?.name ?? "No section"
        case .list: selectedList?.name ?? "No list"
        case .date: draft.due?.formatted(date: .abbreviated, time: .omitted) ?? "No date"
        default: isPropertyActive(field) ? "On" : "Off"
        }
    }

    @ViewBuilder
    private func propertyEditor(_ field: DocumentPropertyKind) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            propertyControl(field)
            if field == .tags {
                DocumentTagsRow(tags: tagsBinding, focusToken: tagFocusToken,
                                isVisible: true, alignsToLeadingControl: false)
            }
        }
        .buttonStyle(.plain)
        .padding(16)
        .frame(idealWidth: 320, maxWidth: 360)
    }

    @ViewBuilder
    private func propertyControl(_ field: DocumentPropertyKind) -> some View {
        switch field {
        case .section:
            DocumentPropertyRow(title: "Section", systemImage: field.icon) {
                Button("Choose section") { editingProperty = nil; showSectionPicker = true }
                    .accessibilityIdentifier("document.section")
            }
        case .list:
            DocumentPropertyRow(title: "List", systemImage: field.icon) {
                Menu {
                    ForEach(activeLists) { list in
                        Button(list.name) {
                            if draft.listId != list.id { applyNow(.list(list.id)) }
                        }.accessibilityIdentifier("document.list.\(list.id.lowercased())")
                    }
                } label: { Text(selectedList?.name ?? "Choose list") }
                .accessibilityIdentifier("document.list")
            }
        case .flag:
            DocumentPropertyToggle(title: "Flag", systemImage: "flag", isOn: flaggedBinding, identifier: "document.flag")
        case .priority:
            DocumentPropertyRow(title: "Priority", systemImage: field.icon) {
                Menu {
                    ForEach(Item.Priority.allCases, id: \.self) { priority in
                        Button(priority.displayName) { priorityBinding.wrappedValue = priority }
                            .accessibilityIdentifier("document.priority.option.\(priority.rawValue)")
                    }
                } label: { Text(draft.priority == .none ? "Set priority" : draft.priority.displayName) }
                .accessibilityIdentifier("document.priority")
            }
        case .tags:
            DocumentPropertyRow(title: "Tags", systemImage: field.icon) {
                Button(draft.tags.isEmpty ? "Add tags" : draft.tags.joined(separator: ", ")) { revealTagField() }
                    .accessibilityIdentifier("document.tags.edit")
            }
        case .date, .time, .reminder, .alarm, .repeatRule, .earlyReminder, .allDay, .completable, .timeZone:
            Button("Edit Date & Time", systemImage: "calendar", action: openDetails)
                .accessibilityIdentifier("document.schedule.edit")
        case .history:
            DocumentPropertyRow(title: "History", systemImage: field.icon) {
                NavigationLink("Completion history") { RecurrenceHistoryView(itemId: draft.id, store: store) }
                    .accessibilityIdentifier("document.recurrence.history")
            }
        case .source:
            DocumentPropertyRow(title: "Source", systemImage: field.icon) {
                NavigationLink("Apple Calendar") { CalendarSourceView(store: store, itemID: draft.id) }
                    .accessibilityIdentifier("item.calendar.source")
            }
        }
    }

    private var documentItemActions: ItemActionsMenu {
        ItemActionsMenu(actions: ItemActions(item: draft, store: store,
            onOpen: openNavigator, onDelete: { showingDeleteConfirm = true },
            onError: { itemActionError = $0 }, onSchedule: openDetails,
            undoManager: itemUndoManager, onCut: {
                applyNow()
                Task {
                    do {
                        try await ItemClipboard.shared.cut(draft, store: store, undoManager: itemUndoManager)
                        dismiss()
                    } catch { itemActionError = error.localizedDescription }
                }
            }, onToggle: toggleDone,
            onFlag: { applyNow(.flag(!draft.flagged)) },
            onPriority: { applyNow(.priority($0)) }, isDocumentOpen: true))
    }

    private func organizationMenu(_ actions: ItemActionsMenu) -> some View {
        Menu {
            Menu("Type", systemImage: "square.stack") {
                ForEach(Item.ItemType.compactMenuOrder, id: \.self) { type in
                    Button(type.documentDisplayName) { setType(type) }
                        .accessibilityIdentifier("document.type.\(type.rawValue)")
                }
            }.accessibilityIdentifier("document.type")
            actions.priority
            if onBeginMove != nil {
                Button("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") {
                    applyNow(); beginMoveFromDetails(currentDraftItem)
                }.accessibilityIdentifier("document.parent")
            }
            if showsRecurrenceHistory {
                NavigationLink("Completion history") { RecurrenceHistoryView(itemId: draft.id, store: store) }
                    .accessibilityIdentifier("document.recurrence.history")
            }
            if draft.calendarImport != nil {
                NavigationLink("Calendar source") { CalendarSourceView(store: store, itemID: draft.id) }
                    .accessibilityIdentifier("item.calendar.source")
            }
        } label: {
            Label("Organization", systemImage: "tray")
        }
        .accessibilityIdentifier("document.organization")
    }

    private func presentNavigator(_ sheet: ActiveSheet) {
        navigatorOrigin = focusBridge.position()
        closeFormatPanel(refocusesBody: false)
        focusBridge.endEditing()
        finalizeAndFlush()
        activeSheet = sheet
    }

    private func findInDocument() {
        guard activeSheet == nil, !isImportingAttachment else { return }
        findRequest = UUID()
        if hasRoomForContents || showsContentsInspector {
            showsContentsInspector = true
        } else {
            presentNavigator(.navigator)
        }
    }

    private func openNavigator() {
        findRequest = nil
        if showsContentsInspector || hasRoomForContents {
            withAnimation(reduceMotion ? nil : .smooth) {
                showsContentsInspector.toggle()
            }
        } else {
            presentNavigator(.navigator)
        }
    }

    private func closeNavigator() {
        if showsContentsInspector {
            showsContentsInspector = false
        } else {
            activeSheet = nil
        }
    }

    private func completeNavigation(_ action: NavigatorAction) {
        guard activeSheet == nil, showsContentsInspector else {
            pendingNavigation = action
            activeSheet = nil
            return
        }
        let origin = focusBridge.position()
        switch action {
        case .jump, .find:
            // The adjacent outline stays available while the writer works
            // through headings and results in the same document.
            break
        case .document, .link, .relative:
            closeFormatPanel(refocusesBody: false)
            focusBridge.endEditing()
            finalizeAndFlush()
            showsContentsInspector = false
        }
        navigate(action, from: origin)
    }

    /// Sheet dismissal finishes before scrolling, changing first responder or
    /// pushing a document. Swiping the navigator closed restores the old caret.
    private func sheetDidDismiss() {
        if let origin = navigatorOrigin {
            let action = pendingNavigation
            navigatorOrigin = nil
            pendingNavigation = nil
            if let action { navigate(action, from: origin) }
            else { restorePosition(origin) }
        }
        restoreLinkSelectionAfterDismiss()
    }

    private func navigate(_ action: NavigatorAction, from origin: DocumentFocusBridge.ReadingPosition) {
        switch action {
        case .jump(let target):
            focusBridge.jump(to: target, editing: origin.editing != nil)
        case .document(let destination):
            followDocument(destination, from: origin)
        case .relative(let id):
            guard let path, let relative = store.item(id), relative.deletedAt == nil,
                  relative.parentId == draft.id || ancestors.contains(where: { $0.id == id }) else {
                unavailableLinkMessage = "This item is no longer in the same hierarchy."
                restorePosition(origin)
                return
            }
            if let steps = trail.stepsBack(to: id, pathCount: path.wrappedValue.count) {
                focusBridge.endEditing()
                finalizeAndFlush()
                path.wrappedValue.removeLast(steps)
            } else {
                followDocument(BreadcrumbDestination(id: id), from: origin)
            }
        case .link(let link):
            switch link.destination {
            case .internalItem(let id, let heading):
                followDocument(BreadcrumbDestination(id: id, heading: heading), from: origin)
            case .list(let destination):
                followList(destination, from: origin)
            case .external(let url):
                restorePosition(origin)
                UIApplication.shared.open(url)
            case .unresolved:
                focusBridge.focusBody(range: link.range)
                unavailableLinkMessage = "This link could not be found. Check the destination in the selected text."
            }
        case .find(let target):
            switch target {
            case .title(let range): focusBridge.focusTitle(range: range)
            case .body(let range): focusBridge.focusBody(range: range)
            }
        }
    }

    private func restorePosition(_ position: DocumentFocusBridge.ReadingPosition) {
        needsRestoredKeyboardRefresh = position.editing != nil
        focusBridge.restore(position)
    }

    private func followList(_ destination: DocumentListDestination, from origin: DocumentFocusBridge.ReadingPosition) {
        guard let path, destination.resolve(in: store.lists) != nil else {
            unavailableLinkMessage = "This list or saved view is no longer available."
            return
        }
        returnPosition = origin
        focusBridge.endEditing()
        finalizeAndFlush()
        path.wrappedValue.append(destination)
    }

    private func followDocument(_ destination: BreadcrumbDestination, from origin: DocumentFocusBridge.ReadingPosition) {
        let id = destination.id
        guard let item = id == draft.id ? draft : store.item(id), item.deletedAt == nil else {
            unavailableLinkMessage = "The linked item may have been deleted or moved out of this library."
            return
        }
        var target: DocumentOutlineTarget = .title
        if let heading = destination.heading {
            guard let match = DocumentMarkdownIndex.heading(heading, title: item.title, body: item.body) else {
                unavailableLinkMessage = "The linked heading could not be found. It may have been renamed or removed."
                return
            }
            target = match.target
        }
        if id == draft.id {
            focusBridge.jump(to: target, editing: origin.editing != nil)
            return
        }
        guard let path else { return }
        returnPosition = origin
        focusBridge.endEditing()
        finalizeAndFlush()
        var next = destination
        next.trail = trail.appending(draft.id)
        path.wrappedValue.append(next)
    }

    private var navigatorSheet: some View {
        DocumentNavigatorSheet(
            currentItemId: draft.id,
            title: draft.title.isEmpty ? "Untitled" : draft.title,
            bodyText: draft.body,
            items: store.items,
            lists: store.lists,
            documentFileNames: store.documentFileNamesById,
            onClose: closeNavigator,
            onSelectOutline: { completeNavigation(.jump($0.target)) },
            onOpenLink: { completeNavigation(.link($0)) },
            onOpenBacklink: { completeNavigation(.document(BreadcrumbDestination(id: $0.sourceItemId))) },
            onSelectFindResult: { completeNavigation(.find($0.target)) },
            parentItem: path == nil ? nil : ancestors.last,
            childItems: path == nil ? [] : children,
            onOpenRelative: openBreadcrumb,
            isInspector: showsContentsInspector,
            findRequest: findRequest
        )
    }

    private var linkPickerSheet: some View {
        DocumentLinkPickerSheet(
            selection: pendingLinkSelection ?? DocumentLinkEditorSelection(
                range: NSRange(location: (draft.body as NSString).length, length: 0),
                selectedText: ""
            ),
            currentItemId: draft.id,
            items: store.items,
            lists: store.lists, replacingPreview: replacingPreview != nil,
            onPreview: insertPreview,
            onBrowseDocuments: onBeginDocumentLink == nil ? nil : {
                guard let selection = pendingLinkSelection else { return }
                activeSheet = nil
                linkSelectionToRestore = nil
                pendingLinkSelection = nil
                DispatchQueue.main.async {
                    onBeginDocumentLink?(DocumentLinkSource(itemId: draft.id, title: draft.title, selection: selection))
                }
            },
            onCancel: {
                pendingLinkSelection = nil
                activeSheet = nil
            },
            onDocument: { target, heading, selection in
                insertDocumentLink(target: target, heading: heading, selection: selection)
            },
            onURL: { label, url, selection in
                insertURLLink(label: label, url: url, selection: selection)
            }
        )
    }

    private var currentDraftItem: Item {
        store.item(draft.id) ?? draft
    }

    private var showsHierarchyMoveControl: Bool {
        onBeginMove != nil
            && (draft.parentId != nil || store.items.contains { $0.parentId == draft.id && $0.deletedAt == nil })
    }

    private var parentMoveLabel: String {
        if let parentId = draft.parentId,
           let parent = store.item(parentId) {
            return parent.title.isEmpty ? "Untitled" : parent.title
        }
        return "Move"
    }

    private func beginMoveFromDetails(_ item: Item, begin: ((Item) -> Void)? = nil) {
        activeSheet = nil
        if let begin {
            begin(item)
        } else if let onBeginMove {
            onBeginMove(item)
        }
    }

    // MARK: - Live-apply plumbing

    /// Keep a focused edit when another surface changes the same item.
    /// Fields without a pending local edit always reflect the stored value.
    private func refreshDocument(from live: Item?) {
        guard let live, live.deletedAt == nil else { return }
        var refreshed = live
        if pendingTextBaselines[.title] != nil { refreshed.title = draft.title }
        if pendingTextBaselines[.body] != nil { refreshed.body = draft.body }
        if refreshed != draft { draft = refreshed }
    }

    /// Commit local text and, optionally, a single property. Opening a picker
    /// or exporting a page is never a request to rewrite its other properties.
    private func applyNow(_ property: ItemStore.DocumentPropertyEdit? = nil) {
        applyTask?.cancel()
        applyTask = nil
        guard let live = store.item(draft.id), live.deletedAt == nil else {
            pendingTextBaselines.removeAll()
            return
        }
        guard property != nil || !pendingTextBaselines.isEmpty else {
            refreshDocument(from: live)
            return
        }
        let title: String? = pendingTextBaselines[.title] != nil ? draft.title : nil
        let body: String? = pendingTextBaselines[.body] != nil ? draft.body : nil
        guard let updated = store.applyDocumentEditSync(draft.id, title: title, body: body, changing: property) else {
            // A failed delete can be retried. Keep unsaved text in the editor.
            refreshDocument(from: live)
            if property != nil { propertyUpdateRejected = true }
            return
        }
        pendingTextBaselines.removeAll()
        draft = updated
    }

    private func editText(_ value: String, field: PendingTextField) {
        let previous = field == .title ? draft.title : draft.body
        guard value != previous else { return }
        if pendingTextBaselines[field] == nil { pendingTextBaselines[field] = previous }
        if field == .title { draft.title = value } else { draft.body = value }
        if value == pendingTextBaselines[field] { pendingTextBaselines.removeValue(forKey: field) }
        scheduleApply()
    }

    /// Debounce only local text intent. Other fields are read live at commit.
    private func scheduleApply() {
        applyTask?.cancel()
        applyTask = nil
        guard !pendingTextBaselines.isEmpty else { return }
        applyTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            applyTask = nil
            promotePendingTextDraft()
        }
    }

    private func promotePendingTextDraft() {
        if !pendingTextBaselines.isEmpty { applyNow() }
    }

    private func finalizeAndFlush() {
        promotePendingTextDraft()
    }

    /// Done goes through `toggleDone` (not a raw field write) so recurrence
    /// spawning and completion stamps behave exactly like the row checkbox.
    private func toggleDone() {
        guard persistenceOperation == nil else { return }
        finalizeAndFlush()
        persistenceOperation = .toggleDone
        persistenceFailure = nil
        Task {
            do {
                try await store.toggleDone(draft.id)
                persistenceOperation = nil
                refreshDocument(from: store.item(draft.id))
            } catch {
                persistenceOperation = nil
                persistenceFailure = PersistenceFailure(
                    operation: .toggleDone,
                    message: error.localizedDescription
                )
            }
        }
    }

    private func delete() {
        guard persistenceOperation == nil else { return }
        applyTask?.cancel()
        applyTask = nil
        persistenceOperation = .delete
        persistenceFailure = nil
        Task {
            do {
                try await store.softDelete(draft.id)
                persistenceOperation = nil
                dismiss()
            } catch {
                persistenceOperation = nil
                persistenceFailure = PersistenceFailure(
                    operation: .delete,
                    message: error.localizedDescription
                )
            }
        }
    }

    private func retryPersistenceOperation() {
        guard let operation = persistenceFailure?.operation else { return }
        persistenceFailure = nil
        switch operation {
        case .toggleDone: toggleDone()
        case .delete: delete()
        }
    }

    // MARK: - Bindings

    private var titleBinding: Binding<String> {
        Binding(
            get: { draft.title },
            set: { editText($0, field: .title) }
        )
    }

    private var bodyBinding: Binding<String> {
        Binding(
            get: { draft.body },
            set: { editText($0, field: .body) }
        )
    }

    private var tagsBinding: Binding<[String]> {
        Binding(
            get: { draft.tags },
            set: { applyNow(.tags($0)) }
        )
    }

    private var sectionBinding: Binding<String?> {
        Binding(
            get: { draft.section },
            set: { applyNow(.section($0)) }
        )
    }

    private var flaggedBinding: Binding<Bool> {
        Binding(
            get: { draft.flagged },
            set: { applyNow(.flag($0)) }
        )
    }

    private var priorityBinding: Binding<Item.Priority> {
        Binding(
            get: { draft.priority },
            set: { applyNow(.priority($0)) }
        )
    }

    private var hasTime: Bool { draft.due != nil && !draft.dueAllDay }

    private var showsRecurrenceHistory: Bool {
        guard draft.recurrence != nil, draft.due != nil else { return false }
        return draft.type == .task || (draft.type == .event && draft.completable)
    }

    private func setType(_ newType: Item.ItemType) {
        guard newType != draft.type else { return }
        applyNow(.type(newType))
    }

    private func normalizeEventDates() {
        guard draft.type == .event else { return }
        applyNow(.normalizeEvent)
    }

    // MARK: - Computed display helpers

    private var typeDisplayName: String { Self.displayName(for: draft.type) }

    private var activeLists: [ItemList] {
        store.lists.filter { $0.deletedAt == nil }.sorted { $0.position < $1.position }
    }

    private var selectedList: ItemList? {
        store.lists.first { $0.id == draft.listId }
    }

    private var dateSubtitle: String {
        guard let due = draft.due else { return "" }
        return ScheduleFormatting.relativeDateSubtitle(for: due)
    }

    private var timeSubtitle: String {
        guard let due = draft.due else { return "" }
        return ScheduleFormatting.timeSubtitle(for: due)
    }

    private static func displayName(for type: Item.ItemType) -> String {
        switch type {
        case .task:  return "Task"
        case .note:  return "Note"
        case .event: return "Event"
        }
    }


}

struct DocumentLinkPickerSheet: View {
    let selection: DocumentLinkEditorSelection
    let currentItemId: UUID
    let items: [Item]
    let lists: [ItemList]
    let onPreview: ((DocumentPreviewTarget, DocumentLinkEditorSelection) -> Void)?
    let onBrowseDocuments: (() -> Void)?
    let onCancel: () -> Void
    let onDocument: (Item, DocumentOutlineEntry?, DocumentLinkEditorSelection) -> Void
    let onURL: (String, URL, DocumentLinkEditorSelection) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showsPreviews = false
    @State private var showsURLFields = false
    @State private var showsDocuments = false
    @State private var selectedDocument: Item?
    @State private var searchText = ""
    @State private var label: String
    @State private var urlText = ""
    @FocusState private var focusedField: Field?

    private enum Field {
        case label
        case url
    }

    init(selection: DocumentLinkEditorSelection,
         currentItemId: UUID,
         items: [Item],
         lists: [ItemList] = [],
         replacingPreview: Bool = false,
         onPreview: ((DocumentPreviewTarget, DocumentLinkEditorSelection) -> Void)? = nil,
         onBrowseDocuments: (() -> Void)? = nil,
         onCancel: @escaping () -> Void,
         onDocument: @escaping (Item, DocumentOutlineEntry?, DocumentLinkEditorSelection) -> Void,
         onURL: @escaping (String, URL, DocumentLinkEditorSelection) -> Void) {
        self.selection = selection
        self.currentItemId = currentItemId
        self.items = items
        self.lists = lists
        if case .body = selection.target { self.onPreview = onPreview } else { self.onPreview = nil }
        _showsPreviews = State(initialValue: replacingPreview)
        self.onBrowseDocuments = onBrowseDocuments
        self.onCancel = onCancel
        self.onDocument = onDocument
        self.onURL = onURL
        let selected = selection.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        _label = State(initialValue: selected.nilIfEmpty ?? "")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if showsPreviews, let onPreview {
                    DocumentPreviewPicker(currentID: currentItemId, items: items, lists: lists) { target in
                        dismiss()
                        onPreview(target, selection)
                    }
                } else if showsURLFields {
                    urlForm
                } else if let selectedDocument {
                    headingRows(for: selectedDocument)
                } else if showsDocuments {
                    documentRows
                } else {
                    choiceRows
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 22)
            .background(ListsTokens.Background.base)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                        onCancel()
                    } label: {
                        Text("Cancel")
                    }
                        .accessibilityIdentifier("document.linkPicker.cancel")
                }
                if showsURLFields {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Insert") {
                            guard let normalizedURL else { return }
                            dismiss()
                            onURL(labelText, normalizedURL, selection)
                        }
                        .fontWeight(.semibold)
                        .disabled(normalizedURL == nil)
                        .accessibilityIdentifier("document.linkPicker.url.insert")
                    }
                }
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .onChange(of: showsURLFields) { _, visible in
            if visible {
                focusedField = labelText.isEmpty ? .label : .url
            }
        }
        .accessibilityIdentifier("document.linkPicker")
    }

    @Environment(\.dynamicTypeSize) private var size
    private var detents: Set<PresentationDetent> {
        if size.isAccessibilitySize || showsPreviews || showsDocuments || selectedDocument != nil { return [.large] }
        if showsURLFields { return [.medium, .large] }
        return [.height(onPreview == nil ? 260 : 340), .large]
    }

    private var choiceRows: some View {
        VStack(spacing: 12) {
            Button {
                if let onBrowseDocuments { dismiss(); onBrowseDocuments() }
                else { withAnimation(.smooth(duration: 0.18)) { showsDocuments = true } }
            } label: {
                linkChoiceRow(title: "Internal Link",
                              subtitle: "Link to another item in Lists",
                              systemImage: "doc.text")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("document.linkPicker.document")

            Button {
                withAnimation(.smooth(duration: 0.18)) {
                    showsURLFields = true
                }
            } label: {
                linkChoiceRow(title: "External Link",
                              subtitle: "Insert a web or email link",
                              systemImage: "link")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("document.linkPicker.url")

            if onPreview != nil {
                Button { showsPreviews = true } label: {
                    linkChoiceRow(title: "Live Preview",
                                  subtitle: "Show an item, list or saved view",
                                  systemImage: "rectangle.inset.filled")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("document.linkpicker.preview")
            }
        }
    }

    private var navigationTitle: String {
        if showsPreviews { return "Live Preview" }
        if showsURLFields { return "Add URL" }
        if selectedDocument != nil { return "Choose Heading" }
        if showsDocuments { return "Choose Document" }
        return "Add Link"
    }

    private var availableDocuments: [Item] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return items
            .filter { item in
                item.deletedAt == nil
                    && (query.isEmpty || item.title.localizedCaseInsensitiveContains(query))
            }
            .sorted {
                let lhs = $0.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
                let rhs = $1.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
    }

    private var documentRows: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(ListsTokens.Foreground.secondary)
                TextField("Search documents", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("document.linkPicker.document.search")
            }
            .padding(.horizontal, 14)
            .frame(height: ListsDensity.actionSize)
            .background(Color(.secondarySystemFill), in: Capsule())

            if availableDocuments.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(availableDocuments) { item in
                            Button {
                                withAnimation(.smooth(duration: 0.18)) {
                                    selectedDocument = item
                                }
                            } label: {
                                linkChoiceRow(
                                    title: item.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled",
                                    subtitle: item.type.documentDisplayName,
                                    systemImage: "doc.text"
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("document.linkPicker.document.\(item.id.uuidString)")
                        }
                    }
                }
            }
        }
    }

    private func headingRows(for item: Item) -> some View {
        let headings = DocumentMarkdownIndex.outline(title: item.title, body: item.body)
            .filter { if case .body = $0.target { return true }; return false }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.smooth(duration: 0.18)) { selectedDocument = nil }
                } label: {
                    Label("Back to documents", systemImage: "chevron.backward")
                        .font(ListsTypography.caption1.weight(.semibold))
                        .foregroundStyle(ListsTokens.Foreground.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("document.linkpicker.heading.back")

                Button {
                    dismiss()
                    onDocument(item, nil, selection)
                } label: {
                    linkChoiceRow(
                        title: "Whole Document",
                        subtitle: item.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled",
                        systemImage: "doc.text"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("document.linkPicker.heading.wholeDocument")

                if headings.isEmpty == false {
                    Text("HEADINGS")
                        .font(ListsTypography.caption1.weight(.semibold))
                        .foregroundStyle(ListsTokens.Foreground.secondary)
                        .padding(.top, 8)

                    ForEach(headings) { heading in
                        Button {
                            dismiss()
                            onDocument(item, heading, selection)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "number")
                                    .foregroundStyle(ListsTokens.accent)
                                    .frame(width: 24)
                                Text(heading.title)
                                    .font(ListsTypography.body)
                                    .foregroundStyle(ListsTokens.Foreground.primary)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.turn.down.right")
                                    .font(.footnote)
                                    .foregroundStyle(ListsTokens.Foreground.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .padding(.leading, CGFloat(max(0, heading.level - 1)) * 10)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("document.linkPicker.heading.\(heading.id)")
                    }
                }
            }
        }
    }

    private func linkChoiceRow(title: String, subtitle: String, systemImage: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ListsTokens.accent)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(ListsTypography.body.weight(.semibold))
                    .foregroundStyle(ListsTokens.Foreground.primary)
                Text(subtitle)
                    .font(ListsTypography.caption1)
                    .foregroundStyle(ListsTokens.Foreground.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ListsTokens.Foreground.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemFill))
        }
    }

    private var urlForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Label (optional)", text: $label)
                .textInputAutocapitalization(.sentences)
                .focused($focusedField, equals: .label)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                }
                .accessibilityIdentifier("document.linkPicker.url.label")

            TextField("Web or Email Address", text: $urlText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .url)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                }
                .accessibilityIdentifier("document.linkPicker.url.url")

            if let normalizedURL {
                Label(normalizedURL.absoluteString, systemImage: "checkmark.circle.fill")
                    .font(ListsTypography.caption1)
                    .foregroundStyle(ListsTokens.accent)
                    .lineLimit(1)
            } else if !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label("Enter a valid link", systemImage: "exclamationmark.circle")
                    .font(ListsTypography.caption1)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var labelText: String {
        label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedURL: URL? {
        DocumentMarkdownLinkBuilder.normalizedURL(from: urlText)
    }
}

private struct NoteIconPicker: View {
    let current: String?
    let select: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var keyboard = false
    private let icons = "📄📝📚📌💡⭐️❤️🔥🏠🚗✈️🛒🎯💼💰📷🎵🎨☕️🍎🌱🌊🐾🧠".map(String.init)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                    ForEach(icons, id: \.self) { icon in
                        Button { select(icon) } label: {
                            Text(icon).font(.title2).frame(width: 44, height: 44)
                                .background(current == icon ? Color.accentColor.opacity(0.16) : .clear, in: Circle())
                        }
                        .accessibilityIdentifier("document.icon.emoji.\(icon.unicodeScalars.first?.value ?? 0)")
                        .accessibilityAddTraits(current == icon ? .isSelected : [])
                    }
                }
                Button("More Emoji", systemImage: "face.smiling") { keyboard = true }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("document.icon.keyboard")
                if current != nil {
                    Button("Remove Icon", role: .destructive) { select(nil) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("document.icon.remove")
                }
            }
            .padding(.horizontal)
            .background {
                EmojiInputField(text: $input, isFocused: $keyboard)
                    .frame(width: 1, height: 1).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .onChange(of: input) { _, value in
                if Item.isNoteEmoji(value) { select(value) }
                input = ""
            }
            .navigationTitle("Note Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("document.icon.cancel")
                }
            }
        }
    }
}
