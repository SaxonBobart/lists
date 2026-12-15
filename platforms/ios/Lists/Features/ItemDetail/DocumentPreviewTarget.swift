import Foundation

/// An ordinary relative Markdown link can opt into a single live row or a
/// short list. The optional link title protects identity across renames and
/// when a different file reuses an old name. Rendering never follows a child.
enum DocumentPreviewTarget: Hashable, Sendable {
    case item(UUID)
    case list(DocumentListDestination)

    static let marker = " \"lists:"

    var titleSuffix: String {
        switch self {
        case .item(let id):
            return Self.marker + "item:\(id.uuidString.lowercased())\""
        case .list(let destination):
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let key = destination.id.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return Self.marker + "list:\(key)\""
        }
    }

    static func split(_ raw: String) -> (destination: String, target: Self?) {
        guard raw.last == "\"", let start = raw.range(of: marker, options: .backwards) else { return (raw, nil) }
        let path = String(raw[..<start.lowerBound])
        guard !path.isEmpty, !path.contains(where: \.isWhitespace), !path.hasPrefix("/"),
              URL(string: path)?.scheme == nil else { return (raw, nil) }
        let tag = raw[start.upperBound...].dropLast()
        if tag.hasPrefix("item:"), path.lowercased().hasSuffix(".md"),
           let id = UUID(uuidString: String(tag.dropFirst(5))) {
            return (path, .item(id))
        }
        if tag.hasPrefix("list:"), DocumentListDestination.isListPath(path) {
            let pair = tag.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(pair.count), let key = String(pair[0]).removingPercentEncoding,
                  !key.isEmpty, !key.contains(where: \.isNewline) else { return (raw, nil) }
            guard let reference = DocumentListDestination.reference(for: path, id: key) else { return (raw, nil) }
            // Accept a redundant view ID only if it agrees with the path.
            if pair.count == 2 {
                guard let id = UUID(uuidString: String(pair[1])), id == reference.viewID else { return (raw, nil) }
            }
            return (path, .list(reference))
        }
        return (raw, nil)
    }

    func destination(from source: Item, items: [Item], lists: [ItemList],
                     fileNames: [UUID: String]) -> String? {
        switch self {
        case .item(let id):
            guard let target = items.first(where: { $0.id == id && $0.deletedAt == nil }),
                  lists.contains(where: { $0.id == target.listId && $0.deletedAt == nil }) else { return nil }
            return DocumentMarkdownIndex.portableDestination(
                from: source, to: target, lists: lists, documentFileNames: fileNames)
        case .list(let destination):
            guard let list = destination.resolve(in: lists) else { return nil }
            return DocumentMarkdownIndex.portableListDestination(from: source, list: list,
                                                                 viewID: destination.viewID, lists: lists)
        }
    }

    func markdown(from source: Item, items: [Item], lists: [ItemList],
                  fileNames: [UUID: String] = [:], asPreview: Bool = true) -> String? {
        guard let path = destination(from: source, items: items, lists: lists, fileNames: fileNames) else { return nil }
        let label: String
        switch self {
        case .item(let id):
            guard id != source.id, let item = items.first(where: { $0.id == id }) else { return nil }
            label = item.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        case .list(let target):
            guard let list = target.resolve(in: lists) else { return nil }
            let view = list.databaseViews.first { $0.id == target.viewID }
            label = list.name + (view.map { " · \($0.name)" } ?? "")
        }
        return DocumentMarkdownLinkBuilder.markdownLink(
            label: label.components(separatedBy: .newlines).joined(separator: " "),
            destination: path + (asPreview ? titleSuffix : ""))
    }
}

struct DocumentListDestination: Hashable, Sendable {
    let id: String
    let viewID: UUID?

    static func isListPath(_ path: String) -> Bool {
        let file = path.split(separator: "#", maxSplits: 1).first?.split(separator: "/").last
        return file == ".list.yml"
    }

    static func reference(for path: String, id: String) -> Self? {
        let parts = path.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard isListPath(path) else { return nil }
        if parts.count == 1 { return Self(id: id, viewID: nil) }
        guard parts[1].hasPrefix("view-"), let viewID = UUID(uuidString: String(parts[1].dropFirst(5))) else { return nil }
        return Self(id: id, viewID: viewID)
    }

    func resolve(in lists: [ItemList]) -> ItemList? {
        lists.first { list in
            list.id == id && list.deletedAt == nil
                && (viewID == nil || list.databaseViews.contains { $0.id == viewID })
        }
    }
}

/// Only whole, unindented lines outside code can replace text in Live mode.
/// Range includes the link but never the newline or neighbouring paragraphs.
struct DocumentPreviewBlock: Equatable, Sendable {
    let target: DocumentPreviewTarget
    let range: NSRange
    let source: String
    let label: String

    static func blocks(in source: String) -> [Self] {
        guard source.contains(DocumentPreviewTarget.marker) else { return [] }
        let ns = source as NSString
        return MarkdownInlineLink.links(in: source).compactMap { link in
            guard let target = link.previewTarget else { return nil }
            let range = link.markdownRange
            let line = ns.lineRange(for: range)
            guard line.location == range.location else { return nil }
            let suffix = NSRange(location: NSMaxRange(range), length: NSMaxRange(line) - NSMaxRange(range))
            guard ns.substring(with: suffix).allSatisfy(\.isNewline) else { return nil }
            return Self(target: target, range: range, source: ns.substring(with: range), label: link.label)
        }
    }

    func matches(_ body: String) -> Bool {
        let text = body as NSString
        guard NSMaxRange(range) <= text.length, text.substring(with: range) == source else { return false }
        let line = text.lineRange(for: range)
        guard line.location == range.location else { return false }
        let suffix = NSRange(location: NSMaxRange(range), length: NSMaxRange(line) - NSMaxRange(range))
        return text.substring(with: suffix).allSatisfy(\.isNewline)
    }
}
