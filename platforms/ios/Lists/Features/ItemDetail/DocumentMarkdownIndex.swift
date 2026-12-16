import Foundation
import MarkdownUI
import cmark_gfm
import cmark_gfm_extensions

enum DocumentMarkdownIndex {
    struct ResolvedInternalLink: Equatable, Sendable {
        let itemId: UUID
        let heading: String?
    }

    static func internalLinkURL(for id: UUID, heading: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "lists"
        components.host = "item"
        components.path = "/\(id.uuidString)"
        components.fragment = heading?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return components.url!
    }

    static func itemId(from url: URL) -> UUID? {
        guard url.scheme == "lists", url.host == "item" else { return nil }
        return UUID(uuidString: url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    static func heading(from url: URL) -> String? {
        guard itemId(from: url) != nil else { return nil }
        return url.fragment.map(fullyDecoded)?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    static func isPotentialInternalDestination(_ destination: String) -> Bool {
        let decoded = destination.removingPercentEncoding ?? destination
        if DocumentListDestination.isListPath(destination) { return true }
        if decoded.hasPrefix("#") { return true }
        let path = decoded.split(separator: "#", maxSplits: 1).first.map(String.init) ?? decoded
        return path.lowercased().hasSuffix(".md")
    }

    static func portableDestination(from source: Item,
                                    to target: Item,
                                    heading: String? = nil,
                                    lists: [ItemList],
                                    documentFileNames: [UUID: String] = [:]) -> String {
        if source.id == target.id, let heading, !heading.isEmpty { return "#" + percentEncodedFragment(heading) }
        let name = documentFileNames[target.id] ?? documentFileName(for: target)
        return relativePath(from: source.listId, to: target.listId, file: name, heading: heading, lists: lists)
    }

    static func portableListDestination(from source: Item, list: ItemList, viewID: UUID?, lists: [ItemList]) -> String {
        relativePath(from: source.listId, to: list.id, file: ".list.yml",
                     heading: viewID.map { "view-" + $0.uuidString.lowercased() }, lists: lists)
    }

    private static func relativePath(from source: String, to target: String, file: String,
                                     heading: String?, lists: [ItemList]) -> String {
        let sourceDirectory = listPathComponents(for: source, lists: lists)
        let targetPath = listPathComponents(for: target, lists: lists) + [file]

        let commonCount = zip(sourceDirectory, targetPath).prefix {
            $0.0.caseInsensitiveCompare($0.1) == .orderedSame
        }.count
        let parentSteps = Array(repeating: "..", count: sourceDirectory.count - commonCount)
        let descendant = Array(targetPath.dropFirst(commonCount))
        var path = (parentSteps + descendant)
            .map(percentEncodedPathComponent)
            .joined(separator: "/")
        if path.isEmpty { path = file }
        if let heading = heading?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            path += "#\(percentEncodedFragment(heading))"
        }
        return path
    }

    static func resolveInternalDestination(_ destination: String,
                                           from source: Item,
                                           items: [Item],
                                           lists: [ItemList],
                                           documentFileNames: [UUID: String] = [:]) -> ResolvedInternalLink? {
        if let url = URL(string: destination), let id = itemId(from: url) {
            return ResolvedInternalLink(itemId: id, heading: heading(from: url))
        }

        let pieces = destination.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = pieces.first.map(String.init) ?? ""
        let heading = pieces.count == 2
            ? fullyDecoded(String(pieces[1]))
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            : nil

        if rawPath.isEmpty {
            return ResolvedInternalLink(itemId: source.id, heading: heading)
        }
        guard isPotentialInternalDestination(destination) else { return nil }

        let components = normalizedPath(rawPath, from: source, lists: lists)
        let matches = items.filter { item in
            guard item.deletedAt == nil else { return false }
            let candidate = listPathComponents(for: item.listId, lists: lists)
                + [documentFileNames[item.id] ?? documentFileName(for: item)]
            return candidate.count == components.count
                && zip(candidate, components).allSatisfy {
                    $0.0.caseInsensitiveCompare($0.1) == .orderedSame
                }
        }
        guard matches.count == 1, let match = matches.first else { return nil }
        return ResolvedInternalLink(itemId: match.id, heading: heading)
    }

    private static func normalizedPath(_ path: String, from source: Item, lists: [ItemList]) -> [String] {
        let decoded = path.removingPercentEncoding ?? path
        var result = decoded.hasPrefix("/") ? [] : listPathComponents(for: source.listId, lists: lists)
        for component in decoded.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": if !result.isEmpty { result.removeLast() }
            default: result.append(String(component))
            }
        }
        return result
    }

    static func resolveListDestination(_ path: String, from source: Item, lists: [ItemList]) -> DocumentListDestination? {
        guard DocumentListDestination.isListPath(path), URL(string: path)?.scheme == nil else { return nil }
        let parts = path.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let components = normalizedPath(String(parts[0]), from: source, lists: lists)
        let matches = lists.filter { list in
            guard list.deletedAt == nil else { return false }
            let candidate = listPathComponents(for: list.id, lists: lists) + [".list.yml"]
            return candidate.count == components.count && zip(candidate, components).allSatisfy {
                $0.0.caseInsensitiveCompare($0.1) == .orderedSame
            }
        }
        guard matches.count == 1, let list = matches.first else { return nil }
        guard let reference = DocumentListDestination.reference(for: path, id: list.id),
              reference.resolve(in: lists) != nil else { return nil }
        return reference
    }

    static func resolveWikiTarget(_ rawTarget: String,
                                  from source: Item,
                                  items: [Item]) -> ResolvedInternalLink? {
        let targetAndAlias = rawTarget.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let target = String(targetAndAlias[0])
        let targetAndHeading = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let title = String(targetAndHeading[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = targetAndHeading.count == 2
            ? String(targetAndHeading[1]).trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            : nil
        if title.isEmpty {
            return ResolvedInternalLink(itemId: source.id, heading: heading)
        }
        let matches = items.filter {
            $0.deletedAt == nil
                && $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(title) == .orderedSame
        }
        let preferred = matches.filter { $0.listId == source.listId }
        let resolved = preferred.count == 1 ? preferred.first : (matches.count == 1 ? matches.first : nil)
        return resolved.map { ResolvedInternalLink(itemId: $0.id, heading: heading) }
    }

    static func rewritingPortableDestinations(in currentSource: Item,
                                               oldSource: Item,
                                               oldItems: [Item],
                                               oldLists: [ItemList],
                                               oldDocumentFileNames: [UUID: String] = [:],
                                               newItems: [Item],
                                               newLists: [ItemList],
                                               newDocumentFileNames: [UUID: String] = [:]) -> String {
        var body = currentSource.body
        let links = MarkdownInlineLink.links(in: body)
        for link in links.reversed() {
            // A fragment alone stays local to the page. When a copy has
            // a new ID, resolving against the old one would link back to it.
            if link.destination.hasPrefix("#") { continue }
            if let target = link.previewTarget ?? resolveListDestination(
                link.destination, from: oldSource, lists: oldLists).map(DocumentPreviewTarget.list) {
                if let path = target.destination(from: currentSource, items: newItems, lists: newLists,
                                                 fileNames: newDocumentFileNames), path != link.destination {
                    body = (body as NSString).replacingCharacters(in: link.destinationRange, with: path)
                }
                continue
            }
            guard let resolved = resolveInternalDestination(
                link.destination,
                from: oldSource,
                items: oldItems,
                lists: oldLists,
                documentFileNames: oldDocumentFileNames
            ), let target = newItems.first(where: {
                $0.id == resolved.itemId && $0.deletedAt == nil
            }) else { continue }
            let destination = portableDestination(
                from: currentSource,
                to: target,
                heading: resolved.heading,
                lists: newLists,
                documentFileNames: newDocumentFileNames
            )
            body = (body as NSString).replacingCharacters(
                in: link.destinationRange,
                with: destination
            )
        }
        if listPathComponents(for: oldSource.listId, lists: oldLists).count != listPathComponents(for: currentSource.listId, lists: newLists).count {
            for reference in MarkdownMediaReference.references(in: body).reversed() {
                let destination = attachmentDestination(reference.path, from: currentSource, lists: newLists)
                body = (body as NSString).replacingCharacters(in: reference.destinationRange, with: destination)
            }
        }
        return body
    }

    static func attachmentDestination(_ path: String, from item: Item, lists: [ItemList]) -> String {
        let canonical = MarkdownAttachmentIndex.canonicalPath(path) ?? path
        return String(repeating: "../", count: listPathComponents(for: item.listId, lists: lists).count) + canonical
    }

    static func documentFileName(for item: Item) -> String {
        FileStore.documentBaseFileName(for: item)
    }

    private static func listPathComponents(for listId: String, lists: [ItemList]) -> [String] {
        let byId = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        var result: [String] = []
        var current = byId[listId]
        var visited: Set<String> = []
        while let list = current, visited.insert(list.id).inserted {
            result.append(FileStore.listFolderName(list))
            current = list.parentId.flatMap { byId[$0] }
        }
        return result.reversed()
    }

    private static func percentEncodedPathComponent(_ component: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        // Parentheses are legal URL-path characters but delimit a Markdown
        // inline-link destination, so leaving them literal would truncate a
        // suffixed filename such as `Project (2).md` at the first `)`.
        allowed.remove(charactersIn: "/#?%()")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }

    private static func percentEncodedFragment(_ fragment: String) -> String {
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.remove(charactersIn: "#%")
        return fragment.addingPercentEncoding(withAllowedCharacters: allowed) ?? fragment
    }

    private static func fullyDecoded(_ value: String) -> String {
        var decoded = value
        for _ in 0..<4 {
            guard let next = decoded.removingPercentEncoding, next != decoded else { break }
            decoded = next
        }
        return decoded
    }

    static func headingAnchor(_ title: String) -> String {
        let plain = MarkdownContent(title).renderPlainText().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return anchorFromPlainText(plain)
    }

    private static func anchorFromPlainText(_ plain: String) -> String {
        var result = ""
        for scalar in plain.lowercased().unicodeScalars {
            if scalar == " " { result.append("-") }
            else if scalar == "-" || scalar == "_" || CharacterSet.alphanumerics.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar) {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    static func heading(_ fragment: String, title: String, body: String) -> DocumentOutlineEntry? {
        let entries = outline(title: title, body: body).filter { if case .body = $0.target { return true }; return false }
        let decoded = fullyDecoded(fragment)
        let legacyPlain = MarkdownContent(decoded.replacingOccurrences(of: #"[ \t]+#+[ \t]*$"#, with: "", options: .regularExpression)).renderPlainText().trimmingCharacters(in: .whitespacesAndNewlines)
        // Canonical anchors take precedence; exact old heading fragments remain readable.
        return entries.first { $0.anchor == decoded }
            ?? entries.first { $0.title.compare(decoded, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            ?? entries.first { $0.title.compare(legacyPlain, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    static func outline(title: String, body: String) -> [DocumentOutlineEntry] {
        scan(title: title, body: body, onLink: nil)
    }

    /// Collect an optional set of parsed links during the same GFM walk as
    /// the headings. Code examples and images are never file destinations.
    static func scan(title: String, body: String, onLink: ((String, String) -> Void)?) -> [DocumentOutlineEntry] {
        var entries = [DocumentOutlineEntry(id: "title", title: title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled", level: 1, target: .title)]
        let ns = body as NSString
        // Use the same GFM parser as the reader so code/HTML examples cannot
        // manufacture headings and nested or Setext headings retain source ranges.
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return entries }
        defer { cmark_parser_free(parser) }
        for name in ["strikethrough", "table", "tasklist", "autolink", "tagfilter"] {
            if let syntax = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, syntax) }
        }
        cmark_parser_feed(parser, body, body.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return entries }
        defer { cmark_node_free(document) }
        guard let iterator = cmark_iter_new(document) else { return entries }
        defer { cmark_iter_free(iterator) }
        // cmark counts CR, LF and CRLF. NSString also breaks on Unicode
        // separators inside a paragraph, shifting later heading positions.
        // Build the map only if the document actually contains a heading.
        lazy var lineStarts: [Int] = {
            var starts = [0]
            var wasCR = false
            for (offset, unit) in body.utf16.enumerated() {
                if unit == 10 && wasCR {
                    starts[starts.count - 1] = offset + 1
                } else if unit == 10 || unit == 13 {
                    starts.append(offset + 1)
                }
                wasCR = unit == 13
            }
            if starts.last != ns.length { starts.append(ns.length) }
            return starts
        }()
        func inlineText(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            guard let nested = cmark_iter_new(node) else { return "" }
            defer { cmark_iter_free(nested) }
            var text = ""
            while true {
                let event = cmark_iter_next(nested)
                if event == CMARK_EVENT_DONE { return text }
                guard event == CMARK_EVENT_ENTER, let part = cmark_iter_get_node(nested) else { continue }
                let type = cmark_node_get_type(part)
                if type == CMARK_NODE_TEXT || type == CMARK_NODE_CODE {
                    if let literal = cmark_node_get_literal(part) { text += String(cString: literal) }
                } else if type == CMARK_NODE_SOFTBREAK || type == CMARK_NODE_LINEBREAK {
                    text += " "
                }
            }
        }
        var imageDepth = 0
        var used: Set<String> = []
        var suffixes = [String: Int]()
        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE { break }
            guard let node = cmark_iter_get_node(iterator) else { continue }
            let type = cmark_node_get_type(node)
            if type == CMARK_NODE_IMAGE {
                imageDepth += event == CMARK_EVENT_ENTER ? 1 : -1
                continue
            }
            guard event == CMARK_EVENT_ENTER else { continue }
            if let onLink, imageDepth == 0, type == CMARK_NODE_LINK, let url = cmark_node_get_url(node) {
                onLink(inlineText(node), String(cString: url))
            }
            guard type == CMARK_NODE_HEADING else { continue }
            let start = Int(cmark_node_get_start_line(node)) - 1
            var end = Int(cmark_node_get_end_line(node)) - 1
            guard start >= 0, end >= start, end + 1 < lineStarts.count else { continue }
            // swift-cmark can finalize a Setext heading while processing
            // the next line. End its range at the underline, including
            // when cmark saw a quoted heading or the file ends there.
            if end > start + 1 {
                let previous = NSRange(location: lineStarts[end - 1], length: lineStarts[end] - lineStarts[end - 1])
                let line = ns.substring(with: previous).trimmingCharacters(in: CharacterSet(charactersIn: " >\t\r\n"))
                if !line.isEmpty && (line.allSatisfy({ $0 == "-" }) || line.allSatisfy({ $0 == "=" })) {
                    end -= 1
                }
            }
            let range = NSRange(location: lineStarts[start], length: lineStarts[end + 1] - lineStarts[start])
            let display = inlineText(node).trimmingCharacters(in: .whitespacesAndNewlines)
            let base = anchorFromPlainText(display)
            var anchor = base
            var suffix = suffixes[base, default: 0]
            while used.contains(anchor) { suffix += 1; anchor = base + "-\(suffix)" }
            suffixes[base] = suffix
            used.insert(anchor)
            entries.append(DocumentOutlineEntry(id: "body-\(range.location)", title: display, level: Int(cmark_node_get_heading_level(node)), target: .body(range), anchor: anchor))
        }
        return entries
    }

    static func links(in source: Item,
                      items: [Item],
                      lists: [ItemList],
                      documentFileNames: [UUID: String] = [:]) -> [DocumentLinkEntry] {
        let body = source.body
        func title(of id: UUID) -> String {
            items.first(where: { $0.id == id && $0.deletedAt == nil })?
                .title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Missing document"
        }
        let ns = body as NSString
        let full = NSRange(location: 0, length: ns.length)
        var entries: [DocumentLinkEntry] = []

        let markdown = MarkdownInlineLink.links(in: body)
        for link in markdown {
            let label = link.label
            let rawURL = link.destination
            let destination: DocumentLinkDestination
            let subtitle: String
            if let target = link.previewTarget ?? resolveListDestination(
                rawURL, from: source, lists: lists).map(DocumentPreviewTarget.list) {
                switch target {
                case .item(let id) where items.contains(where: { $0.id == id && $0.deletedAt == nil }):
                    destination = .internalItem(id, heading: nil)
                    subtitle = title(of: id)
                case .list(let link) where link.resolve(in: lists) != nil:
                    destination = .list(link)
                    subtitle = link.viewID == nil ? "List" : "Saved View"
                default:
                    destination = .unresolved(rawURL)
                    subtitle = "Unavailable"
                }
            } else if let resolved = resolveInternalDestination(
                rawURL,
                from: source,
                items: items,
                lists: lists,
                documentFileNames: documentFileNames
            ) {
                destination = .internalItem(resolved.itemId, heading: resolved.heading)
                let itemTitle = title(of: resolved.itemId)
                subtitle = resolved.heading.map { "\(itemTitle) › \($0)" } ?? itemTitle
            } else if let url = URL(string: rawURL), url.scheme != nil {
                destination = .external(url)
                subtitle = rawURL
            } else {
                destination = .unresolved(rawURL)
                subtitle = "Unresolved"
            }
            entries.append(DocumentLinkEntry(
                id: "md-\(link.markdownRange.location)",
                label: label,
                subtitle: subtitle,
                destination: destination,
                range: link.markdownRange
            ))
        }

        guard body.contains("[[") else { return entries }
        let excludedRanges = MarkdownSyntax.inlineSpans(in: body).filter { $0.kind == .code }.map(\.fullRange)
            + MarkdownFenceSyntax.blocks(in: body).map(\.fullRange) + markdown.map(\.markdownRange)
        let wikilink = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]+)\]\]"#)
        wikilink.enumerateMatches(in: body, range: full) { match, _, _ in
            guard let match, match.numberOfRanges >= 2,
                  !excludedRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
            let rawTarget = ns.substring(with: match.range(at: 1))
            let pieces = rawTarget.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let label = pieces.count == 2 ? String(pieces[1]) : String(pieces[0]).split(separator: "#").first.map(String.init) ?? rawTarget
            let resolved = resolveWikiTarget(rawTarget, from: source, items: items)
            let linkDestination: DocumentLinkDestination
            let subtitle: String
            if let resolved {
                linkDestination = .internalItem(resolved.itemId, heading: resolved.heading)
                let itemTitle = title(of: resolved.itemId)
                subtitle = resolved.heading.map { "\(itemTitle) › \($0)" } ?? itemTitle
            } else {
                linkDestination = .unresolved(rawTarget)
                subtitle = "Unresolved"
            }
            entries.append(DocumentLinkEntry(
                id: "wiki-\(match.range.location)",
                label: label,
                subtitle: subtitle,
                destination: linkDestination,
                range: match.range
            ))
        }

        return entries.sorted { $0.range.location < $1.range.location }
    }

    static func backlinks(to itemId: UUID,
                          items: [Item],
                          lists: [ItemList],
                          documentFileNames: [UUID: String] = [:]) -> [DocumentBacklinkEntry] {
        items
            .filter { $0.id != itemId && $0.deletedAt == nil && $0.body.contains("[") }
            .flatMap { source -> [DocumentBacklinkEntry] in
                guard !Task.isCancelled else { return [] }
                return links(
                    in: source,
                    items: items,
                    lists: lists,
                    documentFileNames: documentFileNames
                ).compactMap { link in
                    guard case .internalItem(let destinationId, let heading) = link.destination,
                          destinationId == itemId else { return nil }
                    let sourceTitle = source.title
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .nilIfEmpty ?? "Untitled"
                    return DocumentBacklinkEntry(
                        id: "\(source.id.uuidString)-\(link.range.location)",
                        sourceItemId: source.id,
                        sourceTitle: sourceTitle,
                        context: excerpt(around: link.range, in: source.body),
                        heading: heading,
                        range: link.range
                    )
                }
            }
            .sorted {
                if $0.sourceTitle.localizedCaseInsensitiveCompare($1.sourceTitle) == .orderedSame {
                    return $0.range.location < $1.range.location
                }
                return $0.sourceTitle.localizedCaseInsensitiveCompare($1.sourceTitle) == .orderedAscending
            }
    }

    private static func excerpt(around range: NSRange, in body: String) -> String {
        let ns = body as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= ns.length else { return "Linked document" }
        return ns.substring(with: ns.lineRange(for: range))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "Linked document"
    }

    /// Build only the requested rows. A single pasted paragraph can hold
    /// thousands of matches, so never copy that paragraph for every hit.
    static func find(_ query: String, title: String, body: String, limit: Int = .max) -> [DocumentFindResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let pattern = NSRegularExpression.escapedPattern(for: trimmed)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        var results: [DocumentFindResult] = []
        for (part, text) in [("title", title), ("body", body)] {
            guard !Task.isCancelled, results.count < limit else { break }
            let ns = text as NSString
            regex.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, stop in
                guard !Task.isCancelled, let match else { stop.pointee = true; return }
                let range = match.range
                let target: DocumentFindTarget = part == "title" ? .title(range) : .body(range)
                results.append(DocumentFindResult.matching(target, id: "\(part)-\(range.location)",
                                                           in: ns, range: range))
                if results.count == limit { stop.pointee = true }
            }
        }
        return results
    }
}

struct DocumentOutlineEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let level: Int
    let target: DocumentOutlineTarget
    var anchor: String = ""

    /// Edits before this section move offsets but keep its Markdown anchor.
    var navigationKey: String { target == .title ? "title" : "body." + anchor }
}

enum DocumentOutlineTarget: Hashable {
    case title
    case body(NSRange)
}

struct DocumentLinkEntry: Identifiable, Hashable {
    let id: String
    let label: String
    let subtitle: String
    let destination: DocumentLinkDestination
    let range: NSRange
}

enum DocumentLinkDestination: Hashable {
    case internalItem(UUID, heading: String?)
    case list(DocumentListDestination)
    case external(URL)
    case unresolved(String)
}

struct DocumentBacklinkEntry: Identifiable, Hashable {
    let id: String
    let sourceItemId: UUID
    let sourceTitle: String
    let context: String
    let heading: String?
    let range: NSRange
}

struct DocumentFindResult: Identifiable, Hashable {
    let id: String
    let excerpt: String
    let target: DocumentFindTarget
    var highlight: NSRange?

    static func matching(_ target: DocumentFindTarget, id: String, in text: NSString,
                         range: NSRange) -> DocumentFindResult {
        let start = max(0, range.location - 30)
        let end = min(text.length, min(NSMaxRange(range), range.location + 80) + 54)
        let slice = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        let leading = text.substring(with: NSRange(location: slice.location, length: range.location - slice.location))
        let visibleEnd = min(NSMaxRange(slice), NSMaxRange(range))
        let hit = text.substring(with: NSRange(location: range.location, length: visibleEnd - range.location))
        let trailing = text.substring(with: NSRange(location: visibleEnd, length: NSMaxRange(slice) - visibleEnd))
        var before = leading.components(separatedBy: .newlines).last ?? ""
        var after = trailing.components(separatedBy: .newlines).first ?? ""
        if slice.location > 0 && before == leading {
            before = "…" + before
        } else {
            // Remove a line's display markers only outside the matched text.
            before = before.replacingOccurrences(
                of: #"^\s*(?:#{1,6}\s+|>\s*|(?:[-+*]|\d+[.)])\s+(?:\[[ xX]\]\s+)?)"#,
                with: "", options: .regularExpression)
        }
        if NSMaxRange(slice) < text.length && after == trailing { after += "…" }
        return DocumentFindResult(id: id, excerpt: before + hit + after, target: target,
                                  highlight: NSRange(location: before.utf16.count, length: hit.utf16.count))
    }
}

enum DocumentFindTarget: Hashable {
    case title(NSRange)
    case body(NSRange)
}

/// A level jump (H2 straight to H5) has one parent, not three empty levels.
/// Folding changes only this outline, never the Markdown or heading anchors.
struct DocumentOutlineRow: Identifiable, Equatable {
    let entry: DocumentOutlineEntry
    let depth: Int
    let hasChildren: Bool
    var id: String { entry.id }

    static func visible(_ entries: [DocumentOutlineEntry], folded: Set<String>) -> [Self] {
        var rows: [Self] = []
        var parents: [DocumentOutlineEntry] = []
        for (index, entry) in entries.enumerated() {
            while let parent = parents.last, parent.level >= entry.level { parents.removeLast() }
            let hasChildren = entry.target != .title && index + 1 < entries.count
                && entries[index + 1].level > entry.level
            if !parents.contains(where: { folded.contains($0.navigationKey) }) {
                rows.append(Self(entry: entry, depth: parents.count, hasChildren: hasChildren))
            }
            if hasChildren { parents.append(entry) }
        }
        return rows
    }
}

struct DocumentConnections: Sendable {
    let links: [DocumentLinkEntry]
    let backlinks: [DocumentBacklinkEntry]

    /// Backlinks exclude the current document. While the inspector stays
    /// open, body-only edits need to refresh just this page's outgoing links.
    @concurrent
    static func load(itemID: UUID, title: String, body: String, items: [Item], lists: [ItemList],
                     fileNames: [UUID: String], existingBacklinks: [DocumentBacklinkEntry]? = nil) async -> Self {
        var library = items
        guard let index = library.firstIndex(where: { $0.id == itemID && $0.deletedAt == nil }) else {
            return Self(links: [], backlinks: [])
        }
        library[index].title = title
        library[index].body = body
        let links = DocumentMarkdownIndex.links(in: library[index], items: library, lists: lists,
                                                documentFileNames: fileNames)
        let backlinks = existingBacklinks ?? DocumentMarkdownIndex.backlinks(
            to: itemID, items: library, lists: lists, documentFileNames: fileNames)
        return Self(links: links, backlinks: backlinks)
    }
}
