import SwiftUI

@MainActor @Observable final class MarkdownSourceDraft {
    var document: MarkdownFolder.Document
    var text: String
    var undoText: String?
    var working = false
    var closing = false
    var comparing: MarkdownFolder.Document?
    var error: String?

    var focusOnOpen: Bool

    init(_ document: MarkdownFolder.Document, focusOnOpen: Bool = false) {
        self.focusOnOpen = focusOnOpen
        self.document = document
        text = document.source.text
    }

    var changed: Bool { document.source.hasChanges(text) }
    var protected: Bool { working || changed }
}

/// A text view task can run before the navigation push finishes. At that
/// point the naming alert may still own focus, or the preview may have no
/// laid-out text. Apply the request once when its destination is visible.
struct MarkdownSourceActivation: UIViewControllerRepresentable {
    enum Request {
        case newFile(MarkdownSourceDraft)
        case preview(NSRange?)
    }

    let request: Request
    let focus: MarkdownSourceTextView.Focus

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.activate = { [request, weak focus] window in
            guard let focus, let text = focus.view, text.window === window else { return }
            switch request {
            case .newFile(let draft):
                guard draft.focusOnOpen, text.isEditable else { return }
                if text.isFirstResponder || text.becomeFirstResponder() { draft.focusOnOpen = false }
            case .preview(let heading):
                guard !text.isEditable else { return }
                #if targetEnvironment(macCatalyst)
                // A second modal window disables the app menu. The native
                // read-only responder still handles Find and Copy.
                text.becomeFirstResponder()
                #endif
                if let heading { await focus.reveal(heading) }
            }
        }
    }

    final class Controller: UIViewController {
        var activate: ((UIWindow) async -> Void)?
        private var activated = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            Task { @MainActor [weak self] in
                guard let self, !activated, let window = viewIfLoaded?.window, let activate else { return }
                activated = true
                await activate(window)
            }
        }
    }
}

struct MarkdownSourceEditor: View {
    let folder: MarkdownFolder
    @Bindable var draft: MarkdownSourceDraft
    let store: ItemStore
    let onClose: () -> Void
    let onImport: (UUID) -> Void
    @State private var focus = MarkdownSourceTextView.Focus()
    @State private var showingContents = false
    @State private var restoreSelectionFocus = false
    @State private var pendingHeading: NSRange?
    @State private var review: MarkdownImportReview.Request?
    @State private var imported: UUID?
    @State private var export: MarkdownExportDocument?
    @State private var exporting = false

    private var copyName: String { (draft.document.name as NSString).deletingPathExtension + " copy" }

    var body: some View {
        MarkdownSourceTextView(text: $draft.text, focus: focus)
            .navigationTitle(draft.document.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(draft.protected)
            .background {
                SheetDismissInterceptor(
                    preventDismiss: draft.protected,
                    onAttempt: requestClose
                )
            }
            .accessibilityAction(.escape, requestClose)
            .toolbar { controls }
            #if targetEnvironment(macCatalyst)
            .focusedSceneValue(\.markdownFileCommands, MacMarkdownFileCommands(focus: focus, showContents: showContents))
            #endif
            .background {
                if draft.focusOnOpen {
                    MarkdownSourceActivation(request: .newFile(draft), focus: focus).allowsHitTesting(false)
                }
            }
            .overlay { if draft.working { ProgressView().padding().floatingSurface(in: .rect(cornerRadius: 18)) } }
            .confirmationDialog("Save changes to \(draft.document.name)?", isPresented: $draft.closing, titleVisibility: .visible) {
                Button("Save") { save(close: true) }.accessibilityIdentifier("markdown.source.close.save")
                Button("Discard Changes", role: .destructive) { onClose() }
                    .accessibilityIdentifier("markdown.source.close.discard")
                Button("Keep Editing", role: .cancel) {}
                    .accessibilityIdentifier("markdown.source.close.cancel")
            }
            .sheet(isPresented: $showingContents, onDismiss: finishContents) {
                MarkdownSourceContents(folder: folder, file: draft.document, text: draft.text) { range in
                    pendingHeading = range
                }
            }
            .sheet(item: $draft.comparing) { current in
                MarkdownVersionReview(file: current, draft: draft.text) { choice in
                    draft.comparing = nil
                    switch choice {
                    case .reload: load(current)
                    case .copy: prepareCopy()
                    }
                }
            }
            .fileExporter(isPresented: $exporting, document: export,
                          contentType: MarkdownExportDocument.contentType, defaultFilename: copyName) { result in
                if case .failure(let failure) = result { draft.error = failure.localizedDescription }
                export = nil
            }
            .sheet(item: $review, onDismiss: {
                if let imported { onImport(imported) }
            }) { request in
                MarkdownImportReview(request: request, store: store) { imported = $0 }
            }
            .itemMutationErrorAlert($draft.error, title: "Couldn’t Update File")
    }

    @ToolbarContentBuilder private var controls: some ToolbarContent {
        if draft.protected {
            ToolbarItem(placement: .cancellationAction) {
                Button("Back", systemImage: "chevron.backward", action: requestClose)
                    .keyboardShortcut(.cancelAction)
                    .labelStyle(.iconOnly)
                    .disabled(draft.working)
                    .accessibilityIdentifier("markdown.source.back")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Contents", systemImage: "list.bullet", action: showContents)
                    #if !targetEnvironment(macCatalyst)
                    .keyboardShortcut("o", modifiers: [.command, .option])
                    #endif
                    .accessibilityIdentifier("markdown.source.contents")
                Button("Find", systemImage: "magnifyingglass") { focus.find() }
                    #if !targetEnvironment(macCatalyst)
                    .keyboardShortcut("f")
                    #endif
                    .accessibilityIdentifier("markdown.source.find")
                Button("Reload from Folder", systemImage: "arrow.clockwise") { reload() }
                    .accessibilityIdentifier("markdown.source.reload")
                if let undoText = draft.undoText {
                    Button("Restore Previous Text", systemImage: "arrow.uturn.backward") {
                        let current = draft.text
                        draft.text = undoText
                        draft.undoText = current
                    }
                    .accessibilityIdentifier("markdown.source.previous")
                }
                Section {
                    Button("Save a Copy…", systemImage: "square.and.arrow.up") { prepareCopy() }
                        .accessibilityIdentifier("markdown.source.copy")
                    Button("Import into Lists", systemImage: "square.and.arrow.down") { prepareReview() }
                        .disabled(draft.changed)
                        .accessibilityIdentifier("markdown.source.import")
                }
            } label: { Label("File Actions", systemImage: "ellipsis") }
            .disabled(draft.working)
            .accessibilityIdentifier("markdown.source.more")
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") { save(close: false) }
                .keyboardShortcut("s")
                .disabled(!draft.protected)
                .accessibilityIdentifier("markdown.source.save")
        }
    }

    private func showContents() {
        guard !draft.working, !showingContents, focus.view?.window != nil else { return }
        focus.finishComposition()
        restoreSelectionFocus = focus.view?.isFirstResponder == true
        showingContents = true
    }

    private func finishContents() {
        let range = pendingHeading
        pendingHeading = nil
        if restoreSelectionFocus { focus.view?.becomeFirstResponder() }
        restoreSelectionFocus = false
        if let range { Task { await focus.reveal(range) } }
    }

    private func requestClose() {
        guard !draft.working else { return }
        if draft.changed { draft.closing = true }
        else { onClose() }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !draft.working else { return }
        draft.working = true
        focus.finishComposition()
        Task {
            defer { draft.working = false }
            do { try await action() }
            catch { draft.error = error.localizedDescription }
        }
    }

    private func save(close: Bool) {
        perform {
            let snapshot = draft.text
            do {
                let saved = try await folder.save(snapshot, over: draft.document)
                draft.undoText = draft.document.source.text
                draft.document = saved
                if draft.text.utf8.elementsEqual(snapshot.utf8) {
                    if !draft.text.utf8.elementsEqual(saved.source.text.utf8) { draft.text = saved.source.text }
                    if close { onClose() }
                }
            } catch MarkdownFolder.Failure.changed {
                draft.comparing = try await folder.read(in: draft.document.directory, name: draft.document.name)
            }
        }
    }

    private func load(_ latest: MarkdownFolder.Document) {
        draft.undoText = draft.text
        draft.document = latest
        draft.text = latest.source.text
    }

    private func reload() {
        perform {
            let latest = try await folder.read(in: draft.document.directory, name: draft.document.name)
            if draft.changed { draft.comparing = latest }
            else if latest.source.bytes != draft.document.source.bytes { load(latest) }
        }
    }

    private func prepareCopy() {
        perform {
            let bytes = try await draft.document.source.bytesForCopy(draft.text)
            export = MarkdownExportDocument(data: bytes)
            exporting = true
        }
    }

    private func prepareReview() {
        perform {
            let latest = try await folder.read(in: draft.document.directory, name: draft.document.name)
            guard !draft.changed, latest.source.bytes == draft.document.source.bytes else {
                draft.comparing = latest
                return
            }
            let file = try await latest.portableFile()
            review = try await MarkdownImportReview.Request.prepare(file, in: store)
        }
    }
}

struct MarkdownVersionReview: View {
    enum Choice { case reload, copy }
    let file: MarkdownFolder.Document
    let draft: String
    let choose: (Choice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showingFile = true
    @State private var focus = MarkdownSourceTextView.Focus()
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Version", selection: $showingFile) {
                    Text("In Folder").tag(true)
                    Text("Your Edits").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .accessibilityIdentifier("markdown.compare.version")
                MarkdownSourceTextView(text: .constant(showingFile ? file.source.text : draft),
                                       focus: focus, readOnly: true)
                Divider()
                VStack(spacing: 12) {
                    Text("Your edits are still open. Save a copy to keep both versions.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Save a Copy…") { choose(.copy) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("markdown.compare.copy")
                    Button("Load Folder Version") { confirming = true }
                        .accessibilityIdentifier("markdown.compare.load")
                }
                .padding()
            }
            .navigationTitle("Compare Versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("markdown.compare.cancel")
                }
            }
            .confirmationDialog("Replace your edits with the file in the folder?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Load Folder Version", role: .destructive) { choose(.reload) }
                    .accessibilityIdentifier("markdown.compare.confirm")
                Button("Cancel", role: .cancel) {}
                    .accessibilityIdentifier("markdown.compare.keep")
            }
        }
    }
}

private extension MarkdownSource {
    @concurrent func bytesForCopy(_ text: String) async throws -> Data { try encoding(text) }
}

private extension MarkdownFolder.Document {
    @concurrent func portableFile() async throws -> PortableMarkdown.File {
        try PortableMarkdown.read(source.bytes, named: name)
    }
}
