import Foundation
import UniformTypeIdentifiers
import ImageIO
import Observation

/// Temporary copies live only as long as this capture. Generated names stay
/// stable at save so the Markdown never needs to contain a temporary URL.
@MainActor @Observable
final class CaptureAttachmentDraft {
    let root: URL
    private let files: FileStore
    private(set) var previews: [String: URL] = [:]
    @ObservationIgnored private var imported: Set<String> = []

    init() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Lists-capture-\(UUID().uuidString)", isDirectory: true)
        self.root = root
        files = FileStore(root: root)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func stage(file: URL, label: String? = nil, item: Item, lists: [ItemList]) async throws -> String {
        let scopedAccess = file.startAccessingSecurityScopedResource()
        defer { if scopedAccess { file.stopAccessingSecurityScopedResource() } }
        let attachment = try await files.importAttachment(fileURL: file)
        return try await preview(attachment, label: label ?? file.lastPathComponent, item: item, lists: lists)
    }

    func stage(image: Data, label: String? = nil, item: Item, lists: [ItemList]) async throws -> String {
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let ext = UTType(identifier as String)?.preferredFilenameExtension else {
            throw AttachmentStorageError.unsupportedFile("Image")
        }
        let attachment = try await files.importAttachment(data: image, originalFileName: "Image.\(ext)")
        return try await preview(attachment, label: label ?? "Image", item: item, lists: lists)
    }

    private func preview(_ attachment: StoredAttachment, label: String,
                         item: Item, lists: [ItemList]) async throws -> String {
        let url = try await files.attachmentURL(for: attachment.relativePath)
        previews[attachment.relativePath] = url
        let image = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        let destination = DocumentMarkdownIndex.attachmentDestination(attachment.relativePath, from: item, lists: lists)
        let link = DocumentMarkdownLinkBuilder.markdownLink(label: label, destination: destination)
        return (image ? "!" : "") + link
    }

    /// Stage the referenced subset only. A failed item write may retry with
    /// the same names without duplicating or replacing an existing file.
    func importReferenced(in item: Item, store: ItemStore) async throws {
        guard !previews.isEmpty else { return }
        for reference in MarkdownMediaReference.distinctReferences(in: item.body) {
            guard let path = MarkdownAttachmentIndex.canonicalPath(reference.path),
                  let url = previews[path] else { continue }
            if imported.contains(path), (try? await store.attachmentURL(for: path)) != nil { continue }
            _ = try await store.importAttachment(fileURL: url, preferredFileName: url.lastPathComponent)
            imported.insert(path)
        }
    }
}
