import SwiftUI
import UniformTypeIdentifiers

struct MarkdownExportDocument: FileDocument {
    static var contentType: UTType {
        if #available(iOS 27.0, visionOS 27.0, *) { return .markdown }
        return UTType(MarkdownCopyPayload.markdownTypeIdentifier) ?? .plainText
    }

    static var readableContentTypes: [UTType] { [contentType] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw PortableMarkdown.Failure.unreadable }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct MarkdownFileExporter: ViewModifier {
    @Binding var choosing: Bool
    let hasText: Bool
    let savedItem: @MainActor () async throws -> Item
    @State private var document: MarkdownExportDocument?
    @State private var filename = ""
    @State private var exporting = false
    @State private var preparing = false
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Export Markdown", isPresented: $choosing, titleVisibility: .visible) {
                Button("Document with Details") { prepare(.document) }
                    .accessibilityIdentifier("markdown.export.document")
                Button("Text Only") { prepare(.body) }
                    .disabled(!hasText)
                    .accessibilityIdentifier("markdown.export.body")
                Button("Cancel", role: .cancel) {}
                    .accessibilityIdentifier("markdown.export.cancel")
            } message: {
                Text("Include dates, tags, IDs and other details to edit the original later. Text Only saves the Markdown body. Attachments stay as links. Use Library Transfer in Settings to include the files.")
            }
            .fileExporter(isPresented: $exporting, document: document,
                          contentType: MarkdownExportDocument.contentType, defaultFilename: filename) { result in
                if case .failure(let failure) = result { error = failure.localizedDescription }
                document = nil
            }
            .itemMutationErrorAlert($error, title: "Couldn’t Export Markdown")
            .overlay { if preparing { ProgressView("Preparing File…").padding().floatingSurface(in: .rect(cornerRadius: 20)) } }
    }

    private func prepare(_ format: PortableMarkdown.Format) {
        guard !preparing else { return }
        preparing = true
        Task {
            defer { preparing = false }
            do {
                let item = try await savedItem()
                let data = try await PortableMarkdown.exportInBackground(item, as: format)
                document = MarkdownExportDocument(data: data)
                filename = FileStore.sanitize(item.title)
                exporting = true
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct MarkdownFileImporter: ViewModifier {
    @Binding var selecting: Bool
    let store: ItemStore
    let onOpen: (Item) -> Void
    @State private var reading = false
    @State private var review: MarkdownImportReview.Request?
    @State private var imported: UUID?
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $selecting,
                          allowedContentTypes: [MarkdownExportDocument.contentType, .plainText],
                          allowsMultipleSelection: false) { result in
                do {
                    guard let url = try result.get().first else { return }
                    read(url)
                } catch { self.error = error.localizedDescription }
            }
            .sheet(item: $review, onDismiss: openImportedItem) { request in
                MarkdownImportReview(request: request, store: store) { id in imported = id }
            }
            .disabled(reading)
            .overlay { if reading { ProgressView("Reading Markdown…").padding().floatingSurface(in: .rect(cornerRadius: 20)) } }
            .itemMutationErrorAlert($error, title: "Couldn’t Read Markdown")
    }

    private func read(_ url: URL) {
        guard !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            do {
                let file = try await PortableMarkdown.readFile(at: url)
                review = try await MarkdownImportReview.Request.prepare(file, in: store)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func openImportedItem() {
        defer { imported = nil }
        guard let imported, let item = store.item(imported), item.deletedAt == nil else { return }
        onOpen(item)
    }
}

extension MarkdownImportReview.Request {
    @MainActor static func prepare(_ file: PortableMarkdown.File, in store: ItemStore) async throws -> Self {
        let match = file.originalID.flatMap(store.item)
        let list = store.lists.first { $0.id == match?.listId && $0.deletedAt == nil }
        let fields = list.map { store.databaseFields(in: $0) } ?? []
        let comparison = try await PortableMarkdown.compareInBackground(file, to: match, fields: fields)
        return Self(file: file, match: comparison)
    }
}
