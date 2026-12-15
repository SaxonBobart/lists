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

struct MarkdownSourceEditor: View {
    let folder: MarkdownFolder
    @Bindable var draft: MarkdownSourceDraft
    let store: ItemStore
    let onClose: () -> Void
    let onImport: (UUID) -> Void
    @State private var focus = MarkdownSourceTextView.Focus()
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
            .task {
                guard draft.focusOnOpen else { return }
                await Task.yield()
                guard !Task.isCancelled, let view = focus.view, view.window != nil else { return }
                draft.focusOnOpen = false
                view.becomeFirstResponder()
            }
            .overlay { if draft.working { ProgressView().padding().floatingSurface(in: .rect(cornerRadius: 18)) } }
            .confirmationDialog("Save changes to \(draft.document.name)?", isPresented: $draft.closing, titleVisibility: .visible) {
                Button("Save") { save(close: true) }.accessibilityIdentifier("markdown.source.close.save")
                Button("Discard Changes", role: .destructive) { onClose() }
                    .accessibilityIdentifier("markdown.source.close.discard")
                Button("Keep Editing", role: .cancel) {}
                    .accessibilityIdentifier("markdown.source.close.cancel")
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
                Button("Find", systemImage: "magnifyingglass") { focus.find() }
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
