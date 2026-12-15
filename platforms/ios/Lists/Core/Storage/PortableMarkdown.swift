import CryptoKit
import Foundation
import Yams

/// A single file is always a snapshot. Files never get write access to the
/// library, and a matching item ID by itself cannot authorize replacement.
enum PortableMarkdown {
    enum Format: Equatable, Sendable { case document, body }
    enum Failure: LocalizedError, Equatable {
        case tooLarge, unreadable, notText, changed, unavailable, unsaved

        var errorDescription: String? {
            switch self {
            case .tooLarge: "Choose a Markdown or text file up to 4 MB."
            case .unreadable: "Lists couldn’t read this file. Check that it’s downloaded and try again."
            case .notText: "Choose a UTF-8 Markdown or plain text file."
            case .changed: "This document has changed since review. Reopen the file to compare it or add a copy."
            case .unsaved: "Lists couldn’t verify the saved text. Finish editing and try exporting again."
            case .unavailable: "The original document is no longer available. You can still add a copy."
            }
        }
    }

    static let byteLimit = 4 * 1_024 * 1_024
    private static let revisionPrefix = "# Lists revision "

    static func export(_ item: Item, as format: Format) throws -> Data {
        guard format == .document else { return Data(item.body.utf8) }
        let document = try FrontmatterCodec.encode(item)
        // This is an ordinary YAML comment. Editors can remove the hint
        // without affecting the file or granting access to the original.
        let comment = revisionPrefix + revision(document) + "\n"
        return Data(("---\n" + comment + document.dropFirst(4)).utf8)
    }

    private static func revision(_ document: String) -> String {
        Data(SHA256.hash(data: Data(document.utf8))).base64EncodedString()
    }

    enum Content: Equatable, Sendable {
        case note
        case preservedHeader
        case document(revision: String?)
    }

    struct File: Sendable, Identifiable {
        let id = UUID()
        let name: String
        let content: Content
        let item: Item

        var originalID: UUID? {
            if case .document = content { return item.id }
            return nil
        }

        /// Review displays dates without evaluating any settings in the
        /// external file that could schedule alerts or expand a series.
        var preview: Item {
            var result = item
            result.calendarImport = nil
            result.reminder = nil
            result.triggers = nil
            result.recurrence = nil
            result.recurrenceOccurrences = []
            return result
        }

        /// Copies are independent documents. External files can provide
        /// text, dates and values, never an active alert, account or parent.
        func copy(into listID: String, now: Date = .now) -> Item {
            var result = preview
            result.id = UUID()
            result.createdAt = now
            result.modifiedAt = now
            result.createdBy = "human"
            result.listId = listID
            result.section = nil
            result.sortIndex = 0
            result.parentId = nil
            result.deletedAt = nil
            result.done = false
            result.completedAt = nil
            return result
        }
    }

    static func read(_ data: Data, named name: String) throws -> File {
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        guard var text = String(data: data, encoding: .utf8), !data.contains(0) else { throw Failure.notText }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let file = URL(fileURLWithPath: name).lastPathComponent
        let stem = (file as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        func note(_ content: Content) -> File {
            File(name: file, content: content, item: Item(type: .note, title: stem.isEmpty ? "Untitled" : stem,
                                                         body: text, listId: ItemList.inboxId))
        }
        guard text.hasPrefix("---\n") else { return note(.note) }
        // Foreign frontmatter is ordinary document text. Never discard it
        // or guess a task from an unknown future document type.
        guard let header = try? FrontmatterCodec.splitFrontmatter(text).frontmatter,
              acceptsHeader(header),
              let node = try? compose(yaml: header),
              let type = node["type"]?.string, Item.ItemType(rawValue: type) != nil,
              let item = try? FrontmatterCodec.decode(text),
              valid(item),
              let encoded = try? FrontmatterCodec.encode(item),
              let normalized = try? FrontmatterCodec.splitFrontmatter(encoded).frontmatter,
              let decoded = try? compose(yaml: normalized), isComplete(node, decoded: decoded) else {
            return note(.preservedHeader)
        }
        let hints = header.split(separator: "\n").filter { $0.hasPrefix(revisionPrefix) }
        let revision = hints.count == 1 ? String(hints[0].dropFirst(revisionPrefix.count)) : nil
        return File(name: file, content: .document(revision: revision), item: item)
    }

    /// Accept the shallow block-style YAML Lists writes. Bound nesting and
    /// reject reference expansion before passing an external file to Yams.
    /// Unusual headers are preserved as text rather than partially imported.
    private static func acceptsHeader(_ header: String) -> Bool {
        guard header.utf8.count <= 512 * 1_024, header.contains("id:"), header.contains("type:") else { return false }
        if header.contains("*"), header.range(of: #"(?:^|[\s\[{:,\-?])&[\w\-]+"#,
                                              options: .regularExpression) != nil { return false }
        var openings = 0
        for line in header.split(separator: "\n") {
            guard line.utf8.prefix(while: { $0 == 32 || $0 == 9 || $0 == 45 || $0 == 63 }).count <= 64 else {
                return false
            }
            // Lists emits block collections. A small number of flow
            // delimiters is useful for hand-written tags and literal text.
            for byte in line.utf8 where byte == 91 || byte == 123 {
                openings += 1
                if openings > 64 { return false }
            }
        }
        return true
    }

    /// Some historical codecs intentionally recover usable parts of a record.
    /// At an import boundary, keep the complete source if decoding would drop
    /// a nested key or an entry from an array, or a key was repeated.
    private static func isComplete(_ input: Node, decoded: Node, root: Bool = true) -> Bool {
        if let mapping = input.mapping {
            guard decoded.mapping != nil else { return false }
            var keys = Set<String>()
            for (key, value) in mapping {
                guard let name = key.string, keys.insert(name).inserted else { return false }
                if let output = decoded[name] {
                    guard isComplete(value, decoded: output, root: false) else { return false }
                } else if !root || value.mapping != nil || (value.sequence?.isEmpty == false) {
                    return false
                }
            }
        } else if let sequence = input.sequence {
            guard let output = decoded.sequence, output.count == sequence.count else { return false }
            for (a, b) in zip(sequence, output) where !isComplete(a, decoded: b, root: false) { return false }
        }
        return true
    }

    private static func valid(_ item: Item) -> Bool {
        guard !item.hasCustomPropertyStorageConflict,
              item.title.utf8.count <= 8_192, item.customProperties.count <= 512,
              !item.title.contains(where: \.isNewline),
              Set(item.tags.map { $0.lowercased() }).count == item.tags.count,
              item.customProperties.allSatisfy({ property in
                  guard let options = property.fieldOptions else { return true }
                  return Set(options.map(\.id)).count == options.count
              }) else { return false }
        if let name = item.dueTimeZone, TimeZone(identifier: name) == nil { return false }
        if item.due == nil && (item.dueAllDay || item.dueTimeZone != nil) { return false }
        if item.type == .event {
            guard let start = item.due, let end = item.end, end > start else { return false }
        } else if item.end != nil { return false }
        return true
    }
}

extension PortableMarkdown {
    struct Update: Equatable, Sendable {
        let original: Item
        let proposed: Item
        let changes: [String]

        fileprivate init(original: Item, proposed: Item, changes: [String]) {
            self.original = original
            self.proposed = proposed
            self.changes = changes
        }
    }

    enum Match: Equatable, Sendable {
        case new
        case unchanged
        case copyOnly(String)
        case update(Update)
    }

    static func compare(_ file: File, to local: Item?, fields: [DatabaseField]) throws -> Match {
        guard case .document(let revision) = file.content, let local, file.item.id == local.id else { return .new }
        guard local.deletedAt == nil else { return .copyOnly("The original is in Recently Deleted.") }
        guard local.calendarImport == nil else { return .copyOnly("The original belongs to a connected calendar.") }
        guard let revision else { return .copyOnly("This file has no export revision to compare with the original.") }
        let source = try FrontmatterCodec.encode(local)
        guard revision == self.revision(source) else {
            return .copyOnly("Lists has a different version. Adding a copy keeps both.")
        }

        // Compare at the file's date precision and final newline convention,
        // then apply only changed values to the exact in-memory original.
        let before = try FrontmatterCodec.decode(source)
        let after = file.item
        var next = local
        var changes: [String] = []
        if !before.title.utf8.elementsEqual(after.title.utf8) {
            guard !after.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .copyOnly("The document title was removed.")
            }
            next.title = after.title
            changes.append("Title")
        }
        if !before.body.utf8.elementsEqual(after.body.utf8) { next.body = after.body; changes.append("Text") }
        if before.tags != after.tags { next.tags = after.tags; changes.append("Tags") }
        if before.priority != after.priority { next.priority = after.priority; changes.append("Priority") }
        if before.flagged != after.flagged { next.flagged = after.flagged; changes.append("Flag") }

        if before.due != after.due || before.end != after.end ||
            before.dueTimeZone != after.dueTimeZone || before.dueAllDay != after.dueAllDay {
            guard before.recurrence == nil, before.reminder?.enabled != true, before.triggers == nil else {
                return .copyOnly("Change dates for repeating items and alerts inside Lists.")
            }
            if before.due != after.due || before.dueAllDay != after.dueAllDay { next.due = after.due }
            if before.end != after.end || before.dueAllDay != after.dueAllDay { next.end = after.end }
            next.dueTimeZone = after.dueTimeZone
            next.dueAllDay = after.dueAllDay
            changes.append("Date and time")
        }
        if before.customProperties != after.customProperties {
            guard local.customProperties.count == before.customProperties.count,
                  before.customProperties.map(\.id) == after.customProperties.map(\.id) else {
                return .copyOnly("The file adds, removes or reorders properties.")
            }
            for (index, incoming) in after.customProperties.enumerated() {
                let existing = before.customProperties[index]
                guard incoming.value != existing.value else { continue }
                let field = fields.first { DatabaseSchema.property($0, in: before)?.id == existing.id }
                guard let field, field.kind != nil,
                      incoming.value.isEmpty || DatabaseSchema.decode(incoming.value, field: field) != nil else {
                    return .copyOnly("A property has a value Lists can’t verify.")
                }
                next.customProperties[index].value = incoming.value
                changes.append(field.name)
            }
        }
        // Compare encoded documents to include future keys and custom property
        // extensions. An unsupported edit must never be silently dropped.
        guard try FrontmatterCodec.encode(next) == FrontmatterCodec.encode(after) else {
            return .copyOnly("The file also changes details that need to be edited in Lists.")
        }
        guard !changes.isEmpty else { return .unchanged }
        return .update(Update(original: local, proposed: next, changes: changes))
    }
}
